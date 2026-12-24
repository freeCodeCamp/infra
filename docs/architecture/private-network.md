# Private network

Which private networks exist, and who can reach what.

**[Networks](#networks)** · **[Inside Vultr](#inside-vultr)** · **[Tailnet](#tailnet)** · **[Tailscale Services](#tailscale-services)** · **[CI deploys](#ci-deploys)**

## Networks

| Network | Who is on it | Range |
| --- | --- | --- |
| Vultr VPC | Every Vultr VM | Not in this repository |
| DigitalOcean network | The 3 backoffice nodes and their load balancer | Not in this repository |
| Tailnet | Every VM, the laptops of the team, and the deploy jobs | `100.64.0.0/10` |
| Pods and Services | Each k3s cluster | `10.42.0.0/16` and `10.43.0.0/16` |
| Swarm overlay | The containers in the Swarm | `10.60.0.0/16` |

Ansible and OpenTofu read the VPC range from `TF_VAR_vpc_cidr`: [Secrets](../guides/secrets.md).

## Inside Vultr

```mermaid
flowchart LR
  pxy["pxy VMs"] -->|"HTTP"| workers["api, soc, nws, web VMs<br/>(Swarm workers)"]
  mgr["ops-vm-swarm-mgr-1<br/>(Swarm manager)"] <-->|"Swarm"| workers
  pxy -.->|"logs and metrics"| o11y["ops-vm-o11y-1 to 3<br/>(monitoring)"]
  workers -.-> o11y
  mgr -.-> o11y
```

- In the VPC, every VM reaches every port of the others.
- From the internet, a VM accepts only SSH. A proxy also accepts ports 80 and 443, from Cloudflare only. The rules are in [`terraform/vultr-base/main.tf`](../../terraform/vultr-base/main.tf).
- SSH takes keys only, for the user `freecodecamp`.
- A server of an [app cluster](../runbooks/build-app-cluster.md) accepts nothing from the internet. Ansible reaches it through a proxy.
- Fluent Bit on each VM sends the logs and metrics to port 30427 of the monitoring cluster. The cluster reads the metrics of its own nodes itself.

## Tailnet

```mermaid
flowchart LR
  admin["Owner and admins"] -->|"all ports"| hosts["Hosts<br/>tag:server"]
  admin -->|"all ports"| all["All Tailscale Services"]
  member["Members"] -->|"port 443"| pages["Monitoring pages"]
  ci["GitHub deploy jobs<br/>tag:ci"] -->|"port 443"| wh["svc:swarm-wh-vultr"]
```

- Each host has the tag `tag:server`. Tailscale SSH and Tailscale DNS are off, so `ssh` uses normal OpenSSH.
- `group:ops` reaches every host and Service.
- A host cannot reach a laptop, and a member cannot reach the laptop of another member.
- The rules are in `policy.hujson` of the repository `freeCodeCamp/tailscale-acls`.

A `stg-`, `prd-` or `tst-` VM joins in `play-vultr--base.yml`. The Swarm manager and the monitoring nodes join with `play-tailscale--1b-server-join.yml`. When OpenTofu deletes a Vultr VM, it also removes the tailnet device. If a host is not on the tailnet, use [Rejoin the tailnet](../runbooks/fix-host.md#rejoin-the-tailnet).

## Tailscale Services

A Service gives a tool one HTTPS name on the tailnet.

| Service | Tool | Served by |
| --- | --- | --- |
| `svc:grafana` | Grafana | The 3 monitoring nodes |
| `svc:argocd-o11y` | Argo CD of the monitoring cluster | The 3 monitoring nodes |
| `svc:alertmanager-o11y` | Alertmanager | The 3 monitoring nodes |
| `svc:swarm-wh-vultr` | The deploy webhook | The Swarm manager |

If each cluster can have the same tool, put the cluster in the name, as in `svc:argocd-o11y`. To add a page, use [Monitoring pages](../runbooks/set-up-vultr-host.md#monitoring-pages).

## CI deploys

```mermaid
sequenceDiagram
  participant GH as GitHub deploy job
  participant TS as Tailscale
  participant WH as Deploy webhook
  participant SW as Docker Swarm
  GH->>TS: Identity of the GitHub environment
  TS-->>GH: Join as tag:ci
  GH->>WH: Call the hook, with a shared secret
  WH->>SW: Update the service
  WH-->>GH: Result
```

Each GitHub environment has its own Tailscale credential, which accepts only that environment. The hooks and their answers are in [Oncall stack](../guides/oncall.md). The environments and their branches are in [Swarm and its stacks](../guides/swarm.md).
