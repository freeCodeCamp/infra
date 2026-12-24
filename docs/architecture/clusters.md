# Clusters

We run two k3s clusters. One watches everything, and one runs internal tools.

**[o11y](#ops-o11y-vultr)** · **[Backoffice](#ops-backoffice-tools)** · **[Argo CD](#how-a-change-reaches-the-o11y-cluster)** · **[Files](#where-the-files-are)**

## At a glance

| | `ops-o11y-vultr` | `ops-backoffice-tools` |
| --- | --- | --- |
| Purpose | Metrics, logs and alerts | Appsmith and Outline |
| Provider | Vultr | DigitalOcean |
| Nodes | 3 VMs: `ops-vm-o11y-1` to `-3` | 3 droplets: `ops-vm-tools-k3s-nyc3-01` to `-03`, each 4 vCPU, 8 GB, 160 GB |
| k3s | v1.36.4+k3s1 | v1.32.11+k3s1 |
| How to change it | Merge to `main`. Argo CD applies it. | Run `kubectl` by hand: [Backoffice tools](../runbooks/backoffice.md) |
| How people reach it | The tailnet | Public hostnames, through Cloudflare |
| Storage | The disk of each node | Longhorn, 2 copies of each volume |
| Backup | [Each night, to R2](../runbooks/restore-o11y.md#backups) | Each day at 02:00 UTC, to Spaces. The last 7 stay. |
| k3s install | `play-k3s--servers.yml` | Not in this repository |

The code for one app cluster in each environment is ready, but no server exists yet: [Build an app cluster](../runbooks/build-app-cluster.md).

Both use the k3s network defaults: pods in `10.42.0.0/16`, with one /24 for each node, Services in `10.43.0.0/16`, and flannel with `vxlan`.

## ops-o11y-vultr

```mermaid
flowchart LR
  hosts["Vultr hosts<br/>Fluent Bit"] -->|"private network"| vmauth
  you["You"] -->|"tailnet"| ui["Grafana, Argo CD,<br/>Alertmanager"]
  subgraph cluster["ops-o11y-vultr"]
    vmauth["vmauth"] --> vm["VictoriaMetrics<br/>metrics"]
    vmauth --> vl["VictoriaLogs<br/>logs"]
    vm --> ui
    vl --> ui
  end
  ui -->|"alerts"| chat["Google Chat"]
  vm -->|"backups"| r2["Cloudflare R2"]
  vl -->|"backups"| r2
```

- **Three of each store.** Each node has one `vmstorage` pod and one log store. Each metric is on two nodes, and each log is on all three. Metrics are kept for 6 months and logs for 14 days.
- **Ways in.** The UIs are Tailscale Services: `grafana`, `argocd-o11y` and `alertmanager-o11y`. [`play-vultr--o11y-tailnet-services.yml`](../../ansible/play-vultr--o11y-tailnet-services.yml) publishes them. Hosts send their data to the port of `vmauth` on a node.
- **No public UI.** Node ports answer only on the tailnet and the private network.

[Alerting](../guides/alerting.md#open-the-uis) has the address of each UI. [Data flows](data-flows.md) shows what goes in and out.

## ops-backoffice-tools

```mermaid
flowchart LR
  staff["Staff browser"] --> cf["Cloudflare"]
  cf --> lb["Load balancer<br/>ops-lb-tools-k3s-nyc3"]
  subgraph cluster["ops-backoffice-tools"]
    traefik["Traefik"] --> apps["Appsmith and Outline"]
    apps --> longhorn["Longhorn volumes"]
  end
  lb --> traefik
  apps -->|"Appsmith data"| mongo["MongoDB Atlas"]
  longhorn -->|"daily backup"| spaces["DigitalOcean Spaces"]
```

| App | Namespace | Copies | Volumes | Database |
| --- | --- | --- | --- | --- |
| Appsmith | `appsmith` | 1 | `appsmith-data`, 10 Gi | MongoDB Atlas |
| Outline | `outline` | 1 | `outline-data`, 10 Gi, and `outline-postgres`, 10 Gi | PostgreSQL in the same pod |

- The volume `appsmith-data` has the configuration and logs, not the application data. Its embedded Postgres has no tables.
- The load balancer sends port 80 to node port 30080, and port 443 to 30443. It finds the nodes by the tag `tools_k3s`. Traefik ends the TLS connection, not the load balancer.
- Each app has a `gateway.yaml` for Traefik. The DNS records are in Cloudflare, with the SSL mode Full (Strict).
- Longhorn has no public address. [Backoffice tools](../runbooks/backoffice.md) has the port-forward.

## How a change reaches the o11y cluster

Argo CD reads `main` and makes the cluster match it. It removes what is no longer in git, and undoes a change that you make by hand.

```mermaid
flowchart LR
  pr["PR merged to main"] --> root["root application"]
  root --> apps["apps/*/application.yaml<br/>8 applications"]
  apps --> charts["Helm charts,<br/>with our values"]
  apps --> manifests["Manifests in cluster/"]
```

| Application | Helm chart | Folder in `cluster/` | Namespace |
| --- | --- | --- | --- |
| `argocd` | `argo-cd` | | `argocd` |
| `blackbox-exporter` | `prometheus-blackbox-exporter` | | `o11y` |
| `cluster-dns` | | `coredns` | `kube-system` |
| `descheduler` | `descheduler` | | `descheduler` |
| `external-secrets` | `external-secrets` | `external-secrets` | `external-secrets` |
| `grafana` | `grafana` | `grafana` | `o11y` |
| `victoria-logs` | | `victoria-logs` | `o11y` |
| `victoria-metrics` | `victoria-metrics-k8s-stack` | `victoria-metrics` | `o11y` |

The chart version is `targetRevision` in each `application.yaml`. Argo CD does not manage k3s or the Tailscale Services: [Ansible](../guides/ansible.md) does.

The app clusters use Flux, not Argo CD: [Start Flux on an app cluster](../runbooks/start-flux.md).

## Where the files are

```text
k3s/
├── ops-o11y-vultr/
│   ├── argocd/root.yaml     the root application
│   ├── apps/                one folder for each application, with its chart values
│   ├── cluster/             manifests that the applications apply
│   └── tools/               restore, practice and test tools
├── ops-backoffice-tools/
│   ├── apps/                Appsmith and Outline
│   └── cluster/             Longhorn
├── <env>-apps-vultr/        what differs in the Flux setup of each app cluster
└── shared/                  Traefik settings, the app chart, and the Flux files of all app clusters
```
