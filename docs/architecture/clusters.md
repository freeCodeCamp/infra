# Clusters

This page describes the two k3s clusters: what they run, how traffic enters, what leaves, and how Argo CD builds `ops-o11y-vultr`.

Related pages: [architecture overview](./README.md), [public traffic](./public-traffic.md), [private network](./private-network.md), [DNS](./dns.md) and [data flows](./data-flows.md).

## Comparison

| Item                    | ops-o11y-vultr                                                                 | ops-backoffice-tools                                                                  |
| ----------------------- | ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------- |
| Provider                | Vultr                                                                          | DigitalOcean                                                                          |
| Purpose                 | Metrics, logs, alerts, Argo CD                                                 | Internal tools (legacy)                                                               |
| Nodes                   | 3 VMs: `ops-vm-o11y-1` to `ops-vm-o11y-3`                                      | 3 droplets: `ops-vm-tools-k3s-nyc3-01` to `-03` (4 vCPU, 8 GB)                        |
| k3s version             | v1.36.4+k3s1                                                                   | v1.32.11+k3s1                                                                         |
| Pod CIDR                | `10.42.0.0/16`, one /24 for each node                                          | `10.42.0.0/16`, one /24 for each node                                                 |
| Service CIDR            | `10.43.0.0/16`                                                                 | `10.43.0.0/16`                                                                        |
| Network plug-in         | flannel, backend `vxlan`                                                       | flannel, backend `vxlan`                                                              |
| Ingress                 | Tailscale Services for the UIs. A `vmauth` NodePort for log and metric intake. | Traefik NodePorts for HTTP and HTTPS behind the load balancer `ops-lb-tools-k3s-nyc3` |
| How operators reach UIs | Tailscale Services `grafana`, `argocd-o11y`, `alertmanager-o11y`               | Public hostnames of Appsmith and Outline. Longhorn UI by port-forward.                |
| GitOps                  | Yes. Argo CD app-of-apps.                                                      | No. Run `kubectl apply -k` by hand.                                                   |

Sources: [`k3s-general.md`](../infra-guides/k3s-general.md), [`ops-backoffice-tools.md`](../infra-guides/ops-backoffice-tools.md) and the Ansible group variables in [`ops_o11y_vultr.yml`](../../ansible/inventory/group_vars/ops_o11y_vultr.yml). The versions, the CIDRs and the flannel backend were read from the live clusters (probed 2026-12-18 with `kubectl get nodes -o jsonpath`).

The o11y cluster uses k3s with `servicelb` disabled. The `kube-proxy` setting `nodeport-addresses` limits NodePorts to the tailnet CIDR and the VPC CIDR. The VPC CIDR is `<vpc-cidr>`.

## ops-o11y-vultr

The o11y cluster runs the telemetry store, the alert path, Grafana and Argo CD. Argo CD syncs everything except k3s itself and the Tailscale Services.

```mermaid
flowchart LR
  subgraph Operators
    OP["Operator device"]
  end
  subgraph Vultr["Vultr VPC"]
    FB["Fluent Bit on Vultr hosts"]
    subgraph Cluster["ops-o11y-vultr"]
      N1["ops-vm-o11y-1"]
      N2["ops-vm-o11y-2"]
      N3["ops-vm-o11y-3"]
      subgraph O11y["namespace o11y"]
        VMAUTH["vmauth NodePort"]
        VM["VictoriaMetrics: vmagent, vminsert, vmstorage x3, vmselect"]
        VL["VictoriaLogs: vlagent, vlogs-a, vlogs-b, vlogs-c"]
        ALERT["vmalert, Alertmanager x3, calert"]
        GRAF["Grafana"]
        BB["blackbox exporter"]
        WD["watchdog-checkin CronJob"]
        BK["vmbackup and vlogs-backup CronJobs"]
      end
      ARGO["argocd: Argo CD, NodePorts for HTTP and HTTPS"]
      ESO["external-secrets: ESO"]
      KS["kube-system: CoreDNS, Traefik"]
    end
  end
  OP -- "Tailscale Services" --> GRAF
  OP -- "Tailscale Services" --> ARGO
  OP -- "Tailscale Services" --> ALERT
  FB -- "VPC, NodePort" --> VMAUTH
  VMAUTH --> VM
  VMAUTH --> VL
  ESO -- "HTTPS" --> OPW["1Password"]
  ARGO -- "HTTPS" --> GH["GitHub and Helm repositories"]
  ALERT -- "HTTPS" --> GC["Google Chat"]
  WD -- "HTTPS" --> SEN["Sentry cron monitor"]
  BK -- "HTTPS" --> R2["Cloudflare R2"]
  BB -- "HTTPS" --> PUB["Public sites"]
  N1 --- N2
  N2 --- N3
```

How traffic enters:

- Operators reach three UIs through Tailscale Services: `grafana`, `argocd-o11y` and `alertmanager-o11y`. The play [`play-vultr--o11y-tailnet-services.yml`](../../ansible/play-vultr--o11y-tailnet-services.yml) publishes them. The list is in `o11y_tailnet_services` in [`ops_o11y_vultr.yml`](../../ansible/inventory/group_vars/ops_o11y_vultr.yml).
- Argo CD also has NodePorts for HTTP and HTTPS.
- Fluent Bit on the Vultr hosts sends logs and metrics to the `vmauth-o11y` NodePort over the VPC.
- vmalert has no Tailscale Service. Use a port-forward. See [`o11y-alerting.md`](../infra-guides/o11y-alerting.md).

What leaves the cluster:

| Destination                        | Caller                           | Purpose                                         |
| ---------------------------------- | -------------------------------- | ----------------------------------------------- |
| 1Password                          | External Secrets Operator        | Read secrets                                    |
| GitHub and Helm chart repositories | Argo CD                          | Read manifests and charts                       |
| Google Chat                        | calert                           | Send alerts                                     |
| Sentry                             | `watchdog-checkin` CronJob       | Send the dead-man check-in                      |
| Cloudflare R2                      | vmbackup, vlogs-backup, k3s etcd | Store backups and snapshots                     |
| Public sites                       | blackbox exporter                | Probe `freecodecamp.org` and `freecodecamp.dev` |

The full dependency list is in [data flows](./data-flows.md#external-dependencies).

## ops-backoffice-tools

The backoffice cluster runs two apps and Longhorn storage. It has no GitOps.

```mermaid
flowchart LR
  USER["Staff browser"] --> CF["Cloudflare"]
  CF --> LB["DigitalOcean load balancer ops-lb-tools-k3s-nyc3, 80 and 443 to NodePorts"]
  subgraph Cluster["ops-backoffice-tools"]
    N1["ops-vm-tools-k3s-nyc3-01"]
    N2["ops-vm-tools-k3s-nyc3-02"]
    N3["ops-vm-tools-k3s-nyc3-03"]
    TR["Traefik in kube-system, HTTP and HTTPS NodePorts"]
    GW["Gateway API"]
    APPS["Appsmith and Outline"]
    LH["Longhorn, 2 replicas"]
  end
  LB --> TR
  TR --> GW
  GW --> APPS
  APPS --> LH
  APPS -- "HTTPS" --> MONGO["MongoDB Atlas"]
  LH -- "HTTPS, daily 02:00 UTC" --> SP["DigitalOcean Spaces"]
  OPR["Operator"] -. "kubectl apply -k" .-> Cluster
```

How traffic enters:

- The load balancer passes ports 80 and 443 to the Traefik HTTP and HTTPS NodePorts (passthrough).
- Traefik routes with Gateway API objects of class `traefik`. Each app has a `gateway.yaml` under [`k3s/ops-backoffice-tools/apps/`](../../k3s/ops-backoffice-tools/apps/).
- For the public records, see [DNS](./dns.md) and [public traffic](./public-traffic.md).
- Longhorn has no ingress. Reach its UI with a port-forward to `svc/longhorn-frontend`.

What leaves the cluster:

| Destination         | Caller   | Purpose                                                  |
| ------------------- | -------- | -------------------------------------------------------- |
| DigitalOcean Spaces | Longhorn | Backups to `s3://net.freecodecamp.ops-k3s-backups@nyc3/` |
| MongoDB Atlas       | Appsmith | Application data                                         |

Outline uses a PostgreSQL sidecar in its own pod. The outbound calls of the apps to other services are not recorded in this repository.

Appsmith (namespace `appsmith`) and Outline (namespace `outline`) each run 1 replica. The storage sizes are in [`k3s-general.md`](../infra-guides/k3s-general.md#architecture).

Deployment steps, secrets and restore procedures are in [`ops-backoffice-tools.md`](../infra-guides/ops-backoffice-tools.md).

The k3s install of this cluster has no playbook in this repository. Its server flags are not recorded in this repository.

## Argo CD app-of-apps

The Application `root` in [`root.yaml`](../../k3s/ops-o11y-vultr/argocd/root.yaml) syncs the path `k3s/ops-o11y-vultr/apps` of the `main` branch. It reads each `*/application.yaml` below that path. It has `prune` and `selfHeal` on.

```mermaid
flowchart TD
  ROOT["root: k3s/ops-o11y-vultr/apps, include */application.yaml"]
  ROOT --> A1["argocd: chart argo-cd 10.8.1"]
  ROOT --> A2["blackbox-exporter: chart 11.20.2"]
  ROOT --> A3["cluster-dns"]
  ROOT --> A4["descheduler: chart 0.36.0"]
  ROOT --> A5["external-secrets: chart 2.13.0"]
  ROOT --> A6["grafana: chart 14.4.0"]
  ROOT --> A7["victoria-logs"]
  ROOT --> A8["victoria-metrics: chart victoria-metrics-k8s-stack 0.96.0"]
  A3 --> C1["cluster/coredns: coredns-custom ConfigMap"]
  A5 --> C2["cluster/external-secrets: ClusterSecretStore"]
  A6 --> C3["cluster/grafana: ExternalSecrets, dashboards"]
  A7 --> C4["cluster/victoria-logs: VLAgent, vlsingle, vmauth, vmalert-vlogs, rules, backup"]
  A8 --> C5["cluster/victoria-metrics: calert, watchdog, scrapes, probes, rules, vmbackup"]
```

| Application       | Source                                                                      | Target namespace   |
| ----------------- | --------------------------------------------------------------------------- | ------------------ |
| argocd            | Helm chart `argo-cd` and values in the repository                           | `argocd`           |
| blackbox-exporter | Helm chart `prometheus-blackbox-exporter`                                   | `o11y`             |
| cluster-dns       | Path `k3s/ops-o11y-vultr/cluster/coredns`                                   | `kube-system`      |
| descheduler       | Helm chart `descheduler`                                                    | `descheduler`      |
| external-secrets  | Helm chart `external-secrets` and path `cluster/external-secrets`           | `external-secrets` |
| grafana           | Helm chart `grafana` and path `cluster/grafana`                             | `o11y`             |
| victoria-logs     | Path `cluster/victoria-logs`                                                | `o11y`             |
| victoria-metrics  | Helm chart `victoria-metrics-k8s-stack` and path `cluster/victoria-metrics` | `o11y`             |

Each `application.yaml` is at `k3s/ops-o11y-vultr/apps/<name>/application.yaml`. Each `cluster/` path is under `k3s/ops-o11y-vultr/cluster/`.

To change the cluster, merge a change to `main`. Argo CD applies it.
