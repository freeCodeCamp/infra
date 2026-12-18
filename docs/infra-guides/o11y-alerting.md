# Alerting on ops-o11y-vultr

This guide tells you how to add and change the alerts of the `ops-o11y-vultr` cluster. To respond to an alert, use [runbook 19](../runbooks/19-o11y-alerts.md).

## Where Each Part Lives

The repository holds each rule, route and receiver. Argo CD applies a change on `main` in a few minutes. Only silences live in a UI, because each silence ends by itself.

| Part                  | File                                                                                                   | UI (read-only, except silences)                        |
| --------------------- | ------------------------------------------------------------------------------------------------------ | ------------------------------------------------------ |
| Metric rules          | `k3s/ops-o11y-vultr/cluster/victoria-metrics/vmrule-*.yaml`                                            | vmalert UI of `vmalert-vm`                             |
| Log rules             | `k3s/ops-o11y-vultr/cluster/victoria-logs/vmrule-logs.yaml`                                            | vmalert UI of `vmalert-vlogs`                          |
| Routes and receivers  | `alertmanager.config` in `k3s/ops-o11y-vultr/apps/victoria-metrics/charts/victoria-metrics-k8s-stack/values.yaml` | Alertmanager **Status**                                |
| Inhibit rules         | `alertmanager.config.inhibit_rules` in the same file                                                   | Alertmanager **Status**                                |
| Chat message template | `k3s/ops-o11y-vultr/cluster/victoria-metrics/calert.yaml`                                              | —                                                      |
| Silences              | —                                                                                                      | Alertmanager **Silences**                              |

Grafana has no alerting (`unified_alerting.enabled: false`). Do not turn it on: Grafana keeps no data after a restart, and its alerts would make a second Alertmanager.

## Open the UIs

- Alertmanager: `https://alertmanager-o11y.<tailnet>.ts.net` (the Tailscale Service `svc:alertmanager-o11y`). The pages are **Alerts**, **Silences** and **Status**. The UI has no login. Each member and admin of the tailnet can open it, and can add or expire a silence. CI runners cannot reach it. If the Service does not answer, use the port-forward in [runbook 19](../runbooks/19-o11y-alerts.md).
- vmalert: there is no Tailscale Service. Use a port-forward:

  ```sh
  kubectl --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml -n o11y port-forward svc/vmalert-vm 8880:8080
  ```

  Then open `http://127.0.0.1:8880/vmalert/groups`. For the log rules, use `svc/vmalert-vlogs`.

- Grafana: the dashboard **Alert history** shows each alert over time.

## Add or Change a Metric Rule

1. In Grafana, open **Explore** with the datasource `VictoriaMetrics`. Write the expression with its threshold, for example:

   ```promql
   1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} > 0.8
   ```

1. Set the time range to the last 7 days. Each series in the result is one alert that the rule makes. A gap in a line is a time when the alert stops.
1. Change the threshold until the result shows the problems that you want to see, and no other series.
1. Add the rule to a `vmrule-*.yaml` file in `k3s/ops-o11y-vultr/cluster/victoria-metrics/`. Copy the shape of a rule in `vmrule-hosts.yaml`: `alert`, `expr`, `for`, `labels.severity`, `annotations.summary` and `annotations.runbook_url`. Add the label `drill: "true"` (a string, in quotes) to a new rule, so that its alerts go to the drill space only.
1. Add a test for the rule to `k3s/ops-o11y-vultr/tools/rule-tests/test-hosts.yaml`, or to a new `test-*.yaml` file in the same folder. Add the name of the rule file to `rule_files` of the test file: vmalert-tool reads only the files listed there. Give input series that make the alert fire, and input series that do not. The test file format is the [vmalert-tool format](https://docs.victoriametrics.com/victoriametrics/vmalert-tool/).
1. From the repository root, run the tests. The script needs Docker and `yq`:

   ```sh
   k3s/ops-o11y-vultr/tools/rule-test.sh
   ```

   Each test file prints `SUCCESS`. A failed test prints `FAILED` with the alerts that it expected and the alerts that it got.

1. Open a PR. After the merge, Argo CD applies the rule. Make sure that the vmalert UI shows the rule in its group.
1. Send a test alert for the rule through the drill space. See [Test the alert path](../runbooks/19-o11y-alerts.md#test-the-alert-path).
1. When the rule shows only real problems, remove the label `drill` in a PR. Its alerts then go to the alert space.

## Add or Change a Log Rule

1. In Grafana, open **Explore** with the datasource `VictoriaLogs`. Write the LogsQL query of the rule and set the time range to the last 7 days.
1. Add the rule to `k3s/ops-o11y-vultr/cluster/victoria-logs/vmrule-logs.yaml`, with the label `drill: "true"`.
1. To test a rule against saved logs, add the rule name to `names` and a time window to `windows` in `k3s/ops-o11y-vultr/tools/rule-replay.sh`, with a fixture file in `k3s/ops-o11y-vultr/tools/fixtures/`. Then run the script from the repository root. The script needs Docker.
1. Do steps 7 to 9 of [Add or Change a Metric Rule](#add-or-change-a-metric-rule).

## Change a Route or a Receiver

1. Change `alertmanager.config` in `k3s/ops-o11y-vultr/apps/victoria-metrics/charts/victoria-metrics-k8s-stack/values.yaml`. A route sends the alerts that match its `matchers` to its `receiver`. The first route that matches wins.
1. To send alerts to a new Google Chat space, do these steps in the same PR. calert finds the space by the receiver name.
   1. In 1Password (vault `Infra-IaC-ESO`), make an item with the webhook URL of the space in the field `credential`, for example `o11y-google-chat-<name>-webhook`.
   1. In `k3s/ops-o11y-vultr/cluster/victoria-metrics/externalsecret-google-chat.yaml`, add a `secretKey` for the item, for example `endpoint_<name>`.
   1. Add a receiver `google_chat_<name>` with the `webhook_configs` URL `http://calert.o11y.svc:6000/dispatch` and `send_resolved: true`, and a route to it.
   1. In `k3s/ops-o11y-vultr/cluster/victoria-metrics/calert.yaml`, copy the block `[providers.google_chat_drill]` as `[providers.google_chat_<name>]`, and add the env `CALERT_PROVIDERS__GOOGLE_CHAT_<NAME>__ENDPOINT` from the new `secretKey`.
1. Add a test row for each new route to `.github/scripts/alertmanager-routes-test.sh`. CI tests only the rows in that script.
1. Open a PR. After the merge, open **Status** in the Alertmanager UI and make sure that it shows the new configuration. If calert changed, restart it when Argo CD shows `calert-config` synced: see [runbook 19](../runbooks/19-o11y-alerts.md).
1. Send a test alert. See [Test the alert path](../runbooks/19-o11y-alerts.md#test-the-alert-path).

## Silence an Alert

1. Open **Silences** in the Alertmanager UI and select **New Silence**.
1. Add a matcher for each label of the alert, for example `alertname="HostDown"` and `instance="stg-vm-api-1"`.
1. Set an end time. Do not make a silence without an end time.
1. In **Creator** and **Comment**, write your name and the reason.
1. Select **Create**. No message goes to Google Chat. The **Alerts** page hides a silenced alert: to see it, select **Silenced** in the filter of the page.

To end a silence before its end time, open it in **Silences** and select **Expire**.
