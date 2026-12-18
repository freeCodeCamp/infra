# Data flows

This page shows the data that moves between systems: telemetry, alerts, secrets and backups. It ends with the external services that the clusters need.

Related pages: [architecture overview](./README.md), [clusters](./clusters.md), [private network](./private-network.md), [public traffic](./public-traffic.md) and [DNS](./dns.md).

## Telemetry

Telemetry is the logs and the metrics of the Vultr hosts and of the public sites. All of it ends in the o11y cluster.

```mermaid
flowchart LR
  subgraph Hosts["Vultr hosts"]
    FB["Fluent Bit: journal, nginx, docker logs"]
    NE["node_exporter port 9100"]
  end
  NEO["node_exporter on the 3 o11y nodes"]
  subgraph Cluster["ops-o11y-vultr, namespace o11y"]
    VMAUTH["vmauth-o11y NodePort"]
    VLAGENT["vlagent"]
    VLOGS["vlogs-a, vlogs-b, vlogs-c"]
    VMAGENT["vmagent"]
    VMINSERT["vminsert"]
    VMSTORAGE["vmstorage x3"]
    VMSELECT["vmselect"]
    BB["blackbox exporter"]
    GRAF["Grafana"]
  end
  PUB["Public sites, https"]
  OP["Operator"]
  FB -- "VPC: logs, /insert/jsonline" --> VMAUTH
  FB -- "VPC: metrics, /api/v1/write" --> VMAUTH
  NE -- "scraped by Fluent Bit on the host" --> FB
  VMAUTH --> VLAGENT
  VMAUTH --> VMAGENT
  VLAGENT -- "cluster network, 3 copies" --> VLOGS
  VMAGENT -- "cluster network" --> VMINSERT
  VMINSERT --> VMSTORAGE
  VMSTORAGE --> VMSELECT
  VMAGENT -. "scrapes: o11y nodes only" .-> NEO
  VMAGENT -. "scrapes: Argo CD" .-> ARGO["Argo CD"]
  VMAGENT -. "scrapes: blackbox" .-> BB
  BB -- "public internet, every 60 s" --> PUB
  OP -- "tailnet" --> GRAF
  GRAF --> VMSELECT
```

Each hop and its network:

| Hop                                      | Network                 | Notes                                                                                                             |
| ---------------------------------------- | ----------------------- | ----------------------------------------------------------------------------------------------------------------- |
| Fluent Bit to `vmauth-o11y`              | VPC (`<vpc-cidr>`)      | The `vmauth-o11y` NodePort on an o11y node. A bearer token authenticates the sender (VMUser `fluent-bit-sender`). |
| `vmauth-o11y` to `vlagent` and `vmagent` | Cluster network         | `vlagent` takes `/insert/jsonline`. `vmagent` takes `/api/v1/write`.                                              |
| `vlagent` to the log stores              | Cluster network         | `vlagent` writes each log to `vlogs-a`, `vlogs-b` and `vlogs-c`.                                                  |
| `vmagent` to `vminsert` to `vmstorage`   | Cluster network         | `vmagent` writes to `vminsert`. `vminsert` spreads data over the 3 `vmstorage` pods.                              |
| `vmagent` scrapes                        | VPC and cluster network | node_exporter on the 3 o11y nodes only, Argo CD and the blackbox exporter.                                        |
| blackbox exporter to the public sites    | Public internet         | The probes `public-hostnames-prd` and `public-hostnames-stg` use module `http_2xx` every 60 s.                    |
| Operator to Grafana                      | Tailnet                 | Tailscale Service `grafana`. Grafana reads `vmselect`.                                                            |

Notes:

- The Fluent Bit role is [`ansible/roles/fluent_bit`](../../ansible/roles/fluent_bit/). The play is [`play-vultr--fluent-bit.yml`](../../ansible/play-vultr--fluent-bit.yml). The o11y nodes do not push metrics (`fluent_bit_push_metrics: false`). `vmagent` scrapes their node_exporter. Every other host pushes its node_exporter metrics through Fluent Bit.
- The address of the receiver is in the 1Password item `ops-vultr-private-network`, field `vlagent_host`, in the vault `Infra-IaC-ESO`. See [`ansible.md`](../infra-guides/ansible.md).
- node_exporter binds to the VPC address on Vultr hosts. The role default is the tailnet.
- The blackbox probes cover the public hostnames of the `.org` and `.dev` sites. The list is in [`vmprobe-public-hostnames.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-metrics/vmprobe-public-hostnames.yaml).
- Operators read logs through the VMUser `logs-reader` in [`vmauth.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-logs/vmauth.yaml).

## Alerts

vmalert evaluates the rules. Alertmanager groups the alerts. calert posts them to Google Chat. The `Watchdog` alert always fires and proves that the path works.

```mermaid
sequenceDiagram
  participant VA as vmalert (metrics and logs)
  participant AM as Alertmanager x3
  participant CA as calert
  participant GC as Google Chat
  participant WC as watchdog-checkin CronJob
  participant VS as vmselect
  participant SE as Sentry cron monitor o11y-watchdog
  VA->>AM: Send firing alerts, including Watchdog
  AM->>CA: Webhook to /dispatch for route google_chat
  CA->>GC: Post the message over HTTPS
  Note over AM: Route for Watchdog goes to receiver blackhole
  loop Every 5 minutes
    WC->>AM: GET /api/v2/alerts, is Watchdog active?
    AM-->>WC: Active alerts
    WC->>VS: Query alertmanager_notifications_failed_total, 15 minutes
    VS-->>WC: Failed count
    alt Watchdog active and failed count is 0
      WC->>SE: Check-in with status ok, over HTTPS
    else
      WC-->>SE: No check-in
    end
  end
  Note over SE: A missed check-in raises an alert in Sentry
```

How the path works:

- vmalert for metrics and vmalert for logs both send to the 3 Alertmanager pods. The rules are in [`vmrule-hosts.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-metrics/vmrule-hosts.yaml), [`vmrule-watchdog.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-metrics/vmrule-watchdog.yaml) and [`vmrule-logs.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-logs/vmrule-logs.yaml).
- The Alertmanager routes are in the values file of `victoria-metrics-k8s-stack`. The default receiver is `google_chat`. Alerts with `drill="true"` go to `google_chat_drill`. Alerts with `env="tst"` and the `Watchdog` alert go to `blackhole`.
- calert reads its Google Chat endpoints from the Secret `calert-google-chat`. See [Secrets](#secrets).
- The CronJob `watchdog-checkin` runs every 5 minutes. It sends a check-in only when Alertmanager holds the `Watchdog` alert and `alertmanager_notifications_failed_total` shows no failure in 15 minutes.
- The check-in URL is in the Secret `sentry-watchdog-checkin`.
- Alert rules, routes and silences are in [`o11y-alerting.md`](../infra-guides/o11y-alerting.md). Operator steps are in [runbook 19](../runbooks/19-o11y-alerts.md).

What the alert path needs:

- Alert delivery depends on in-cluster DNS and on outbound HTTPS. calert must resolve and reach the Google Chat host. The CronJob must resolve and reach Sentry. For how CoreDNS resolves names, see [DNS](./dns.md).
- If DNS or outbound HTTPS fails, Google Chat gets no alert.
- The Sentry monitor does not depend on the cluster's own alert path. Sentry does not receive a check-in, so Sentry raises the alert. Sentry runs outside the cluster.
- The notify target of the Sentry monitor is not recorded in this repository.

## Secrets

Two systems hold secrets. 1Password feeds the o11y cluster. The sops and age envelopes in the private `infra-secrets` repository feed operators, Ansible and the Swarm.

```mermaid
flowchart LR
  subgraph OPW["1Password, vault Infra-IaC-ESO"]
    I1["o11y-google-chat-webhook"]
    I2["o11y-google-chat-drill-webhook"]
    I3["o11y-sentry-watchdog-checkin"]
    I4["o11y-r2-backups"]
    I5["o11y-vmauth-logs-reader"]
    I6["o11y-fluent-bit-sender"]
  end
  subgraph K8S["ops-o11y-vultr"]
    CSS["ClusterSecretStore onepassword, provider onepasswordSDK"]
    ESO["External Secrets Operator"]
    S1["Secret calert-google-chat"]
    S2["Secret sentry-watchdog-checkin"]
    S3["Secret o11y-r2-backups"]
    S4["Secrets vmauth-logs-reader and vmauth-fluent-bit-sender"]
  end
  subgraph SOPS["infra-secrets repo, sops and age"]
    E1["k3s/ops-backoffice-tools envelopes"]
    E2["docker/vultr envelopes"]
    E4["docker/oldeworld envelopes"]
    E3["vultr, do-primary, cloudflare, global, platform, r2-read, tfstate envelopes"]
  end
  AGE["age key on the operator device"]
  OPM["Operator device"]
  ANS["Ansible"]
  PXYV["Proxy VMs"]
  SWM["Swarm manager"]
  BO["ops-backoffice-tools"]
  OPW --> CSS
  CSS --> ESO
  ESO -- "refresh every 1 h" --> S1
  ESO --> S2
  ESO --> S3
  ESO --> S4
  I6 -. "also read by Ansible" .-> ANS
  AGE --> OPM
  E3 --> OPM
  OPM --> ANS
  ANS -- "pxy-origin-tls, pxy-upstreams" --> PXYV
  E2 --> OPM
  E4 -- "operator decrypts, docker context vultr" --> SWM
  E1 -- "decrypt, kubectl apply -k, delete plaintext" --> BO
```

1Password to the o11y cluster:

- The ClusterSecretStore `onepassword` uses the provider `onepasswordSDK` and the vault `Infra-IaC-ESO`. It reads its token from the Secret `onepassword-sa-token` in the namespace `external-secrets`. The manifest is [`clustersecretstore.yaml`](../../k3s/ops-o11y-vultr/cluster/external-secrets/clustersecretstore.yaml).
- Each ExternalSecret names one 1Password item and one Kubernetes Secret. The ExternalSecrets are in [`cluster/victoria-metrics/`](../../k3s/ops-o11y-vultr/cluster/victoria-metrics/), [`cluster/victoria-logs/vmauth.yaml`](../../k3s/ops-o11y-vultr/cluster/victoria-logs/vmauth.yaml) and [`cluster/grafana/`](../../k3s/ops-o11y-vultr/cluster/grafana/).
- The Grafana ExternalSecrets are `externalsecret-admin.yaml` and `externalsecret-root-url.yaml`. Their item names are not listed here.

sops and age to operators, Ansible and the Swarm:

- The envelopes are in `../infra-secrets`, a sibling of this repository. The top-level folders are `cloudflare`, `do-primary`, `docker`, `global`, `k3s`, `platform`, `r2-read`, `tfstate` and `vultr`.
- The operator decrypts with the age key at `$XDG_CONFIG_HOME/sops/age/keys.txt` or at `~/Library/Application Support/sops/age/keys.txt`. See [runbook 04](../runbooks/04-secrets-decrypt.md).
- The envelopes in `docker/vultr` are `pxy-origin-tls` and `pxy-upstreams-<tier>`. Ansible reads them on the operator device and writes the files to the proxy VMs. See [`ansible.md`](../infra-guides/ansible.md#configure-a-vultr-environment).
- The envelopes of the Swarm stacks and of the `oncall` stack are in `docker/oldeworld`. The operator decrypts them and sends them through the Docker context `vultr` with `docker stack deploy` or `docker secret create`. See [`docker-swarm-api.md`](../infra-guides/docker-swarm-api.md#change-a-secret-or-the-stack-file) and [`docker-swarm-oncall.md`](../infra-guides/docker-swarm-oncall.md#deployment).
- The manager play [`play-vultr--manager.yml`](../../ansible/play-vultr--manager.yml) installs `age`, clones the repository and serves the webhook Service. It places no envelope.
- The backoffice cluster does not use External Secrets. The operator decrypts `k3s/ops-backoffice-tools/<app>.secrets.env.enc` and the `.tls.{crt,key}.enc` files. The operator applies them with `kubectl apply -k` and removes the plaintext. See [`ops-backoffice-tools.md`](../infra-guides/ops-backoffice-tools.md).
- The k3s etcd snapshot credentials come from the 1Password item `R2-User-Token-Infra-O11y-etcd` in the vault `Service-Automation`. Ansible reads them with the `community.general.onepassword` lookup.

## Backups

Two clusters back up to two object stores: Cloudflare R2 and DigitalOcean Spaces.

```mermaid
flowchart LR
  subgraph O11Y["ops-o11y-vultr"]
    VB["vmbackup CronJobs x3"]
    VLB["vlogs-backup CronJob"]
    ETCD["k3s etcd snapshots on the nodes"]
  end
  subgraph BO["ops-backoffice-tools"]
    LH["Longhorn recurring job daily-backup"]
  end
  R2B["Cloudflare R2 bucket ops-o11y-backups"]
  R2E["Cloudflare R2 bucket ops-o11y-etcd"]
  SP["DigitalOcean Spaces bucket net.freecodecamp.ops-k3s-backups"]
  VB -- "07:00, 07:15, 07:30 UTC" --> R2B
  VLB -- "07:45 UTC" --> R2B
  ETCD -- "every 6 h" --> R2E
  LH -- "02:00 UTC" --> SP
```

- The o11y CronJobs `vmbackup-vmstorage-vm-0` to `-2` and `vlogs-backup` write to the Cloudflare R2 bucket `ops-o11y-backups`. The times, the paths and the retention are in [runbook 21](../runbooks/21-o11y-backup-restore.md#what-runs).
- k3s snapshots the etcd of o11y every 6 hours to the Cloudflare R2 bucket `ops-o11y-etcd`. Each node keeps 20 snapshots (`etcd-snapshot-retention` in [`ops_o11y_vultr.yml`](../../ansible/inventory/group_vars/ops_o11y_vultr.yml)).
- The Longhorn recurring job `daily-backup` runs at 02:00 UTC and keeps 7 backups (`retain: 7` in [`recurring-backup.yaml`](../../k3s/ops-backoffice-tools/cluster/longhorn/recurring-backup.yaml)). The destination is DigitalOcean Spaces, `s3://net.freecodecamp.ops-k3s-backups@nyc3/`.

Notes:

- `vlogs-a`, `vlogs-b` and `vlogs-c` each hold a full copy of the logs. The backup covers `vlogs-a` only.
- The Secret `o11y-r2-backups` holds the R2 credentials. It comes from the 1Password item `o11y-r2-backups`.
- Alerts `O11yBackupStale` and `O11yBackupFailed` fire when a backup is late or fails.
- The backoffice cluster keeps 2 Longhorn replicas of each volume. Appsmith data is in MongoDB Atlas. Its backup is not recorded in this repository.
- For restore steps, see [runbook 21](../runbooks/21-o11y-backup-restore.md) and [`ops-backoffice-tools.md`](../infra-guides/ops-backoffice-tools.md#restore-a-volume-from-a-backup).

## External dependencies

Each row is an outbound service that a cluster needs.

| Service                 | Cluster    | Component that calls it                    | What stops when it is unreachable                                                                                                                                                                                 |
| ----------------------- | ---------- | ------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1Password               | o11y       | External Secrets Operator                  | New and changed Secrets do not sync. Existing Secrets stay in place.                                                                                                                                              |
| GitHub                  | o11y       | Argo CD (repository `freeCodeCamp/infra`)  | Argo CD cannot read `main`. No new change is applied. Running workloads continue.                                                                                                                                 |
| Helm chart repositories | o11y       | Argo CD                                    | Argo CD cannot render a chart. No chart change is applied.                                                                                                                                                        |
| Google Chat             | o11y       | calert                                     | Alerts do not reach the chat.                                                                                                                                                                                     |
| Sentry                  | o11y       | `watchdog-checkin` CronJob                 | The check-in does not arrive. Sentry reports the missed check-in.                                                                                                                                                 |
| Cloudflare R2           | o11y       | vmbackup, vlogs-backup, k3s etcd snapshots | New backups do not upload. The alerts `O11yBackupStale` and `O11yBackupFailed` fire.                                                                                                                              |
| Public sites            | o11y       | blackbox exporter                          | The probes fail. This looks the same as a site outage.                                                                                                                                                            |
| Container registries    | both       | The kubelet on each node                   | A pod that needs a new image does not start. The registry hosts are in the manifests: for example `ghcr.io` for calert, and images without a host name, such as `victoriametrics/vmbackup` and `curlimages/curl`. |
| DigitalOcean Spaces     | backoffice | Longhorn                                   | New volume backups do not upload.                                                                                                                                                                                 |
| MongoDB Atlas           | backoffice | Appsmith                                   | Appsmith cannot load its data.                                                                                                                                                                                    |

Notes:

- The effect on a Secret that already exists is the standard External Secrets behavior. This repository does not test it.
- Both clusters resolve public names through CoreDNS, which uses the node resolvers. A DNS fault looks like an outage of every row above. See [DNS](./dns.md).
- Other outbound calls of Appsmith and Outline are not recorded in this repository.
