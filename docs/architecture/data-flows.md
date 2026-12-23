# Data flows

This page shows how logs, metrics, alerts, secrets and backups move, and what stops when an outside service is down.

**[Logs and metrics](#logs-and-metrics)** · **[Alerts](#alerts)** · **[Secrets](#secrets)** · **[Backups](#backups)** · **[Outside services](#external-dependencies)**

## Logs and metrics

```mermaid
flowchart LR
  subgraph host["Each Vultr host"]
    ne["node_exporter"] --> fb["Fluent Bit"]
    files["Journal, NGINX and<br/>Docker logs"] --> fb
  end
  subgraph cluster["o11y cluster"]
    vmauth["vmauth"] -->|"logs"| vlagent["vlagent"]
    vmauth -->|"metrics"| vmagent["vmagent"]
    vlagent --> vlogs["vlogs-a, -b, -c"]
    vmagent --> vminsert["vminsert"] --> vmstorage["vmstorage x3"]
    vlogs --> grafana["Grafana"]
    vmstorage --> vmselect["vmselect"] --> grafana
    bb["blackbox exporter"] --> vmagent
  end
  fb -->|"private network,<br/>with a token"| vmauth
  bb -->|"each 60 s"| sites["Public sites"]
```

- **Hosts push.** Fluent Bit sends to one o11y node. The address is the field `vlagent_host` of the 1Password item `ops-vultr-private-network`.
- **o11y nodes do not push their metrics.** `vmagent` reads the node exporter of those three nodes directly.
- **Copies.** `vlagent` writes each log to all three stores. `vminsert` writes each metric to two of the three `vmstorage` pods.
- **Public sites.** The list is in [`vmprobe-public-hostnames.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-metrics/vmprobe-public-hostnames.yaml).

If the cluster is down, each host keeps its data on disk and sends it later. Each kind of data has its own limit, and the oldest goes first. The limits are in the [Fluent Bit role](../../ansible/roles/fluent_bit/defaults/main.yml).

## Alerts

```mermaid
flowchart LR
  vmalert["vmalert"] --> am["Alertmanager x3"]
  am --> calert["calert"] --> chat["Google Chat"]
  am -->|"is Watchdog active?"| job["watchdog-checkin<br/>each 5 minutes"]
  vmselect["vmselect"] -->|"did a send fail?"| job
  job -->|"check-in"| sentry["Sentry"]
```

The `Watchdog` alert always fires. A job sends a check-in to Sentry only when two things are true: Alertmanager has that alert, and no send failed in the last 15 minutes. When the check-ins stop, Sentry raises the alarm. Sentry is outside the cluster, so this works when the whole cluster is down.

Google Chat gets nothing when the DNS or the internet access of the cluster fails. Only Sentry shows that.

[Alerting](../guides/alerting.md) has the rules and routes. [Alerts](../runbooks/19-o11y-alerts.md) has the steps for each alert.

## Secrets

Two places hold secrets. The o11y cluster reads 1Password by itself. The other files are in the private repository `infra-secrets`, encrypted.

```mermaid
flowchart LR
  onepassword["1Password"] -->|"each hour"| eso["External Secrets"] --> o11y["o11y cluster"]
  onepassword --> ansible["Ansible"]
  files["infra-secrets<br/>encrypted files"] --> you["Your laptop"]
  you --> ansible
  ansible --> hosts["Hosts and o11y nodes"]
  you -->|"docker stack deploy"| swarm["Swarm"]
  you -->|"kubectl apply"| bo["Backoffice cluster"]
```

- **The o11y cluster** reads the vault `Infra-IaC-ESO`. Each `ExternalSecret` in [`cluster/`](../../k3s/ops-o11y-vultr/cluster/) names one item. The token for the vault is the Secret `onepassword-sa-token` in the namespace `external-secrets`. It is not in git.
- **Ansible** reads 1Password for the Fluent Bit token, the Tailscale join and the R2 key of the etcd snapshots. It reads `infra-secrets` for the TLS files and upstream maps of the proxies.
- **The Swarm and the backoffice cluster** do not read 1Password. You decrypt their files on your laptop and send them.

[Secrets](../guides/secrets.md) lists each file and shows how to read and edit it.

## Backups

```mermaid
flowchart LR
  o11y["Metrics and logs<br/>of the o11y cluster"] -->|"each night"| r2["R2 bucket<br/>ops-o11y-backups"]
  etcd["etcd of the<br/>o11y cluster"] -->|"each 6 hours"| r2e["R2 bucket<br/>ops-o11y-etcd"]
  longhorn["Volumes of the<br/>backoffice cluster"] -->|"each day, 02:00 UTC"| spaces["Spaces bucket<br/>net.freecodecamp.ops-k3s-backups"]
```

| Backup | Kept | Restore |
| --- | --- | --- |
| Metrics, logs and etcd | See [Backups](../runbooks/restore-o11y.md#backups) | [Restore monitoring](../runbooks/restore-o11y.md) |
| Backoffice volumes | The last 7 daily backups | [Backoffice tools](../runbooks/backoffice.md) |

The application data of Appsmith is in MongoDB Atlas. This repository does not say how it is backed up.

## External dependencies

| If this is down | Cluster | This stops |
| --- | --- | --- |
| 1Password | o11y | New and changed secrets do not arrive. The secrets in the cluster stay. |
| GitHub | o11y | Argo CD applies no changes. What runs continues. |
| Helm chart repositories | o11y | Argo CD applies no chart changes. |
| Google Chat | o11y | Alerts do not arrive. Sentry then reports a missed check-in. |
| Sentry | o11y | Nobody watches the alert path. |
| Cloudflare R2 | o11y | No new backups. `O11yBackupFailed` fires, then `O11yBackupStale`. |
| Container registries | Both | A pod that needs a new image does not start. |
| DigitalOcean Spaces | Backoffice | No new volume backups. |
| MongoDB Atlas | Backoffice | Appsmith cannot load its data. |

A DNS fault in a cluster looks like all of its rows at once. See [DNS](dns.md).
