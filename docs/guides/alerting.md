# Alerting

Rules in git make alerts, and Alertmanager sends them to Google Chat. To respond to an alert, use [Alerts](../runbooks/19-o11y-alerts.md).

```mermaid
flowchart LR
  rules["Rules in git"] --> vmalert["vmalert"]
  vmalert --> am["Alertmanager<br/>groups, mutes, silences"]
  am --> calert["calert"]
  calert --> chat["Google Chat"]
  am -.->|"Watchdog"| sentry["Sentry"]
```

**[UIs](#open-the-uis)** · **[Silence](#silence-an-alert)** · **[Add a rule](#add-or-change-a-metric-rule)** · **[Change a route](#change-a-route-or-a-chat-space)** · **[Test](#test-the-alert-path)** · **[Dashboards](#change-a-dashboard)**

## At a glance

Change each part in git, in a PR. Argo CD applies it a few minutes after the merge. Only a silence is made in a UI.

| Part | File in `k3s/ops-o11y-vultr/` |
| --- | --- |
| Metric rules | `cluster/victoria-metrics/vmrule-*.yaml` |
| Log rules | `cluster/victoria-logs/vmrule-logs.yaml` |
| Routes, receivers and mute rules | `alertmanager.config` in `apps/victoria-metrics/charts/victoria-metrics-k8s-stack/values.yaml` |
| Chat card | `cluster/victoria-metrics/calert.yaml` |
| Dashboards | `cluster/grafana/dashboards/` |

### Where an alert goes

The first line that matches wins.

| Alert | Goes to |
| --- | --- |
| `Watchdog` | Sentry only. A job reads it and sends the check-in. |
| Label `env="tst"` | Nowhere |
| Label `drill="true"` | The drill space |
| Each other alert | The alert space |

While `VultrMetricsPushDown` fires, these are muted, because missing data can make them fire: `HostDown`, `NginxVmDown`, `NginxHigh5xxRate`, `NginxUpstreamDown`, `NginxGatewayErrors`, `FluentBitDroppedRecords` and `FluentBitBufferBacklog`.

### Read a Chat card

One card is one alert name, with one line for each host or part that has the problem. Red is critical, yellow is a warning, and green means that all are resolved. A check mark is on a line that is resolved while others still fire. Later changes go in the same thread.

## Open the UIs

Your laptop must be on the tailnet. The exact names are in the Tailscale admin console, under **Services**.

| UI | Address | Sign in |
| --- | --- | --- |
| Alertmanager: alerts, silences, routes | `https://alertmanager-o11y.<tailnet>.ts.net` | None |
| Grafana: dashboards and logs | `https://grafana.<tailnet>.ts.net` | 1Password item `o11y-grafana-admin` |
| Argo CD: state of the cluster | `https://argocd-o11y.<tailnet>.ts.net`, or `http://ops-vm-o11y-1:30081` | `admin`, password in 1Password |
| Logs, without Grafana | `http://ops-vm-o11y-1:30427/select/vmui` | `ops`, 1Password item `o11y-vmauth-logs-reader` |
| vmalert: rules and their state | `http://127.0.0.1:8880/vmalert/groups`, after a port-forward | None |

The Alertmanager **Alerts** page hides silenced and muted alerts. To see them, select **Silenced** or **Inhibited** in its filter.

The commands on this page run from the root of `infra`. This line points your shell at the o11y cluster until you close it:

```bash
export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
```

**vmalert** needs a port-forward. For the log rules, use `svc/vmalert-vlogs`.

```bash
kubectl -n o11y port-forward svc/vmalert-vm 8880:8080
```

**Alertmanager does not answer?** Use a port-forward, and open <http://127.0.0.1:9093>.

```bash
kubectl -n o11y port-forward svc/vmalertmanager-vm 9093:9093
```

**First sign-in to Argo CD?** Until someone changes the first password, read it from the cluster:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

## Silence an alert

1. In Alertmanager, open **Silences** and select **New Silence**.
2. Add a matcher for each label, such as `alertname="HostDown"` and `instance="stg-vm-api-1"`.
3. Set an end time.
4. Write your name in **Creator** and the reason in **Comment**.
5. Select **Create**. Google Chat gets no message.

To end it early, open it in **Silences** and select **Expire**.

## Add or change a metric rule

1. In Grafana, open **Explore** with the datasource `VictoriaMetrics`. Write the expression with its limit, for example:

   ```promql
   1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"} > 0.8
   ```

2. Set the time range to 7 days. Each line is one alert. Change the limit until you see only real problems.
3. Add the rule to a `vmrule-*.yaml` file. Copy the form of a rule in `vmrule-hosts.yaml`, and add the label `drill: "true"`, with the quotes. The alert then goes only to the drill space.
4. Add a section for the alert to [Alerts](../runbooks/19-o11y-alerts.md). Its heading is the alert name, and `runbook_url` points to it.
5. Add a test to `k3s/ops-o11y-vultr/tools/rule-tests/test-hosts.yaml`: data that fires the alert, and data that does not. If the rule is in a new file, add that file to `rule_files`. See the [test format](https://docs.victoriametrics.com/victoriametrics/vmalert-tool/).
6. Run the tests. You need Docker and `yq`.

   ```bash
   k3s/ops-o11y-vultr/tools/rule-test.sh
   ```

   **You see:** `SUCCESS`.\
   **If not:** `FAILED` shows the alerts that it expected and the alerts that it got.

7. Open a PR. After the merge, check that vmalert shows the rule.
8. [Send a test alert](#test-the-alert-path).
9. When the rule shows only real problems, remove the `drill` label in a PR.

## Add or change a log rule

1. In Grafana, open **Explore** with the datasource `VictoriaLogs`. Write the query, and look at the last 7 days.
2. Add the rule to `vmrule-logs.yaml`, with the label `drill: "true"`, and add its section to [Alerts](../runbooks/19-o11y-alerts.md).
3. To test it against saved logs, add its name to `names` in `k3s/ops-o11y-vultr/tools/rule-replay.sh`. Add a time window to `windows`, and a log file to `tools/fixtures/`. Then run it. You need Docker, `yq` and `jq`.

   ```bash
   k3s/ops-o11y-vultr/tools/rule-replay.sh
   ```

   **You see:** `PASS` on each line.

4. Do steps 7 to 9 of [the metric rule](#add-or-change-a-metric-rule).

## Change a route or a Chat space

1. Change `alertmanager.config` in the values file.
2. Add a line for each new route to `.github/scripts/alertmanager-routes-test.sh`, then run it. You need Docker.

   ```bash
   .github/scripts/alertmanager-routes-test.sh
   ```

   **You see:** `ok:` on each line.

3. Open a PR. After the merge, check the new configuration on the **Status** page of Alertmanager.
4. [Send a test alert](#test-the-alert-path).

<details>
<summary>Add a new Google Chat space</summary>

Do these in the same PR. calert finds the space by the name of the receiver, so use the same `<name>` in each step.

1. In 1Password, in the vault `Infra-IaC-ESO`, make the item `o11y-google-chat-<name>-webhook`. Put the webhook URL in the field `credential`.
2. In `cluster/victoria-metrics/externalsecret-google-chat.yaml`, add a `secretKey` for the item, such as `endpoint_<name>`.
3. In `alertmanager.config`, copy the receiver `google_chat_drill` as `google_chat_<name>`, and add a route to it.
4. In `cluster/victoria-metrics/calert.yaml`, copy the block `[providers.google_chat_drill]` as `[providers.google_chat_<name>]`.
5. In the same file, add the variable `CALERT_PROVIDERS__GOOGLE_CHAT_<NAME>__ENDPOINT`, from the new `secretKey`.

</details>

<details>
<summary>Restart calert after a change to its card or its settings</summary>

calert reads its settings only when it starts. Wait until Argo CD shows `calert-config` as synced, then run:

```bash
kubectl -n o11y rollout restart deploy/calert
```

</details>

<details>
<summary>Change the Alertmanager version</summary>

Change `alertmanager.spec.image.tag` in the values file, and the image in `.github/scripts/alertmanager-routes-test.sh`, in one PR. Change its `@sha256:` digest too: Docker ignores the tag when there is a digest.

</details>

## Test the alert path

This proves that an alert gets from Alertmanager to Google Chat. It does not test the rule itself, or vmalert. The test alerts start with `DRILL-` and go only to the drill space.

1. See what the test sends. You need `yq` and `jq`. To send only some alerts, give a rule file at the end of both commands.

   ```bash
   k3s/ops-o11y-vultr/tools/alert-drill.sh --dry-run
   ```

2. Send the alerts.

   ```bash
   k3s/ops-o11y-vultr/tools/alert-drill.sh --send
   ```

   **You see:** one card for each alert in the drill space, in about 1 minute. Each turns green about 16 minutes after you send.

Do not send again before they are green: Alertmanager then posts nothing new.

**To test the Watchdog,** [silence](#silence-an-alert) `alertname="Watchdog"` for 1 hour. Sentry must report a missed check-in. Then expire the silence, and check that the [Sentry monitor](https://freecodecamp.sentry.io/crons/ops-o11y/o11y-watchdog/) is OK again.

## Change a dashboard

Grafana saves nothing. A restart deletes each dashboard that you make in the UI, so the file in git is the only copy.

1. In Grafana, save a copy of the dashboard in a folder named `Scratch`, and change the copy.
2. Put the JSON of the copy in the file of the original. Keep the `uid` and `editable` values of the original. Remove `id` and `version`.
3. For a new dashboard, use the `uid` `fcc-<name>`. Add the file to `grafana-dashboards-freecodecamp` in `k3s/ops-o11y-vultr/cluster/grafana/kustomization.yaml`.
4. Format the file, then open a PR. Grafana loads it a few minutes after the merge.

   ```bash
   npx prettier@3 --write k3s/ops-o11y-vultr/cluster/grafana/dashboards/<file>.json
   ```

5. Delete the copy in `Scratch`.

| Folder | Dashboards |
| --- | --- |
| **freeCodeCamp** | **Operator home** (start here), **Traffic and health**, **Fleet capacity and stability**, **Alert history**, **Pods**, **Argo CD apps** |
| **VictoriaMetrics**, **Hosts** | Copies of upstream dashboards, without the panels that have no data here |

<details>
<summary>Versions of the upstream dashboards</summary>

| Repository | Commit |
| --- | --- |
| `VictoriaMetrics/VictoriaMetrics` | `29c43cd2` |
| `VictoriaMetrics/VictoriaLogs` | `915d9190` |
| `rfmoz/grafana-dashboards` | `b07d8a90` |

</details>

## Limits

- Do not turn on the alerting of Grafana. It keeps no data, and its alerts would come from a second Alertmanager.
- Each member and admin of the tailnet can open Alertmanager and add a silence. CI cannot.
- Grafana does not start without the 1Password item `o11y-grafana-admin`.
- To read one log store directly, use the datasource `VictoriaLogs vlogs-a`, `-b` or `-c`. This also works when `vmauth` is down.
