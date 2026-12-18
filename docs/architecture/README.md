# Architecture

This folder describes how the freeCodeCamp infrastructure is built and how its parts connect.

## System map

```mermaid
flowchart LR
  users["Users"]
  subgraph CF["Cloudflare"]
    cfedge["DNS and proxy"]
    r2["Cloudflare R2"]
  end
  subgraph VULTR["Vultr"]
    subgraph PXY["Proxies"]
      stgpxy["stg pxy"]
      prdpxy["prd pxy"]
    end
    subgraph SWARM["Docker Swarm"]
      mgr["swarm manager"]
      workers["workers: api, soc, nws, web"]
    end
    o11y["o11y k3s cluster"]
  end
  subgraph DO["DigitalOcean"]
    backoffice["backoffice k3s cluster"]
    spaces["Spaces"]
  end
  subgraph TS["Tailnet"]
    ops["Operator devices"]
    ci["CI"]
  end
  subgraph EXT["External services"]
    op["1Password"]
    sentry["Sentry"]
    gchat["Google Chat"]
    gh["GitHub"]
  end

  users --> cfedge
  cfedge --> stgpxy
  cfedge --> prdpxy
  stgpxy --> workers
  prdpxy --> workers
  mgr --- workers
  workers --> r2
  workers --> sentry
  workers -->|"logs, metrics"| o11y
  mgr -->|"logs, metrics"| o11y
  stgpxy -->|"logs, metrics"| o11y
  prdpxy -->|"logs, metrics"| o11y
  o11y -->|"backups"| r2
  o11y --> gchat
  o11y --> sentry
  backoffice --> spaces
  ci --> gh
  ops -.-> mgr
  ops -.-> o11y
  ops -.-> backoffice
  ci -.-> mgr
  ops -.-> workers
  ops -.-> stgpxy
  ops -.-> prdpxy
  ops --> op
```

Solid lines show data flow, including the telemetry from the hosts to o11y and the o11y backups to Cloudflare R2. Dotted lines show tailnet access. The tailnet reaches every host in the diagram.

## Pages

| Page                                     | Content                                                            |
| ---------------------------------------- | ------------------------------------------------------------------ |
| [public-traffic.md](public-traffic.md)   | How a public request travels from Cloudflare to a Swarm service    |
| [private-network.md](private-network.md) | The Vultr VPC, the firewall groups, Swarm networks and the tailnet |
| [dns.md](dns.md)                         | Public records, host resolvers and cluster DNS                     |
| [clusters.md](clusters.md)               | The Swarm and the two k3s clusters                                 |
| [data-flows.md](data-flows.md)           | Images, releases, logs, metrics and alerts between systems         |

## Where to look next

- To operate a system, read the primers in [infra-guides](../infra-guides/).
- To do a task, find its runbook in the [runbook index](../runbooks/00-index.md).
