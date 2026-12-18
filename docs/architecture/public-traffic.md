# Public traffic

This page describes how a public request reaches a service on Vultr and how the response returns, for the stg and prd environments.

## Request path

Cloudflare holds the public DNS records. Each origin record is an A record with the proxy setting on. A user therefore connects to Cloudflare, not to a Vultr host.

Cloudflare opens a second connection to a proxy VM (`pxy`). This connection uses TLS with an Origin CA certificate. NGINX on the `pxy` VM selects an upstream group by host name. It sends the request over the Vultr VPC to a Swarm worker. The worker publishes the service port on its host.

```mermaid
sequenceDiagram
  autonumber
  participant U as User
  participant CF as Cloudflare
  participant P as NGINX on pxy
  participant W as Swarm worker
  participant S as Service task

  U->>CF: HTTPS request for a public host name
  Note over CF: DNS answer is a Cloudflare address
  CF->>P: HTTPS, Origin CA certificate, port 443
  P->>P: Select upstream group by host name
  P->>W: HTTP over the VPC, published host port
  W->>S: Host-mode port to the task
  S-->>W: Response
  W-->>P: Response
  P-->>CF: Response
  CF-->>U: Response
```

## Fan-out per environment

Each environment has three VMs for each role. NGINX balances across all VMs of a role. The `<env>` prefix in a host name selects the environment.

```mermaid
flowchart LR
  subgraph STG["stg"]
    direction LR
    spxy["stg-vm-pxy-1..3"]
    sapi["stg-vm-api-1..3"]
    ssoc["stg-vm-soc-1..3"]
    snws["stg-vm-nws-1..3"]
    sweb["stg-vm-web-1..3"]
    spxy --> sapi
    spxy --> ssoc
    spxy --> snws
    spxy --> sweb
  end
  subgraph PRD["prd"]
    direction LR
    ppxy["prd-vm-pxy-1..3"]
    papi["prd-vm-api-1..3"]
    psoc["prd-vm-soc-1..3"]
    pnws["prd-vm-nws-1..3"]
    pweb["prd-vm-web-1..3"]
    ppxy --> papi
    ppxy --> psoc
    ppxy --> pnws
    ppxy --> pweb
  end
```

The upstream groups are:

- `api` points at the two `api` services on the `api` VMs.
- `socrates` points at the `soc` VMs.
- `jms-<lang>` points at one service for each language on the `nws` VMs. Only prd runs the `eng` news service.
- `client-<lang>` points at one service for each language on the `web` VMs.

Each service publishes its own host port. The port source is [`vultr-maps.yml`](../../ansible/vars/vultr-maps.yml). The template is [`upstreams.yaml.j2`](../../ansible/templates/vultr-maps/upstreams.yaml.j2).

## Roles and ports

| Role  | Host names           | What runs there                               | Port facing                          | Faces whom         |
| ----- | -------------------- | --------------------------------------------- | ------------------------------------ | ------------------ |
| `pxy` | `<env>-vm-pxy-1..3`  | NGINX with the Origin CA certificate          | 80 and 443                           | Cloudflare only    |
| `api` | `<env>-vm-api-1..3`  | Stack `api`: `svc-api-alpha`, `svc-api-bravo` | One published host port each service | `pxy` over the VPC |
| `soc` | `<env>-vm-soc-1..3`  | Stack `socrates` and its Redis                | One published host port each service | `pxy` over the VPC |
| `nws` | `<env>-vm-nws-1..3`  | Stack `news`: one service for each language   | One published host port each service | `pxy` over the VPC |
| `web` | `<env>-vm-web-1..3`  | Stack `client`: one service for each language | One published host port each service | `pxy` over the VPC |
| `mgr` | `ops-vm-swarm-mgr-1` | The one Swarm manager and the `oncall` stack  | 2377 inside the VPC                  | Swarm workers      |

Every VM also accepts SSH on port 22. The firewall groups list no other public port. They accept all TCP and UDP ports from the VPC. The groups are in [`terraform/vultr-base/main.tf`](../../terraform/vultr-base/main.tf).

Each stack publishes its HTTP ports in host mode. NGINX therefore reaches a task through the host port of the VM that runs it. The stacks are in [`docker/swarm/stacks/`](../../docker/swarm/stacks/). Read [Docker Swarm](../infra-guides/docker-swarm.md) for the stack layout.

## Traffic steps

A step sets how much of the public traffic goes to Vultr. The values are `linode`, `25`, `50` and `100`. The stg environment has no `25` step. Both environments are at `100`, so all traffic goes to Vultr.

If a connection fails with a 521, 522, 523, 525 or 526 error, Cloudflare retries one other address. No health check moves traffic.

The step setting is in the private `terraform-cloudflare` repository, in `cf-origin-records`. Read its [traffic runbook](https://github.com/freeCodeCamp/terraform-cloudflare/blob/main/cf-origin-records/README.md).

## Where each piece is defined

| Piece                     | Owner                                                                                                          |
| ------------------------- | -------------------------------------------------------------------------------------------------------------- |
| Public DNS records        | `terraform-cloudflare/cf-origin-records` in the private `terraform-cloudflare` repository                      |
| Vultr VPC and firewall    | [`terraform/vultr-base`](../../terraform/vultr-base/)                                                          |
| stg VMs                   | [`terraform/stg-vultr`](../../terraform/stg-vultr/)                                                            |
| prd VMs                   | [`terraform/prd-vultr`](../../terraform/prd-vultr/)                                                            |
| Swarm manager VM          | [`terraform/ops-swarm-vultr`](../../terraform/ops-swarm-vultr/)                                                |
| VM module                 | [`terraform/modules/vultr-fleet`](../../terraform/modules/vultr-fleet/)                                        |
| NGINX and Origin CA files | [`play-vultr--nginx.yml`](../../ansible/play-vultr--nginx.yml)                                                 |
| Upstream map              | [`play-vultr--render-maps.yml`](../../ansible/play-vultr--render-maps.yml)                                     |
| Swarm and node labels     | [`play-swarm--form.yml`](../../ansible/play-swarm--form.yml)                                                   |
| Base host setup           | [`play-vultr--base.yml`](../../ansible/play-vultr--base.yml)                                                   |
| NGINX virtual host files  | The external `freeCodeCamp/nginx-config` repository. The `nginx` role clones it to `/etc/nginx` on each proxy. |

The Origin CA files and the upstream blocks come from the secrets repository, as encrypted files. The play writes them to the proxy.

The virtual host files hold the server names and the `proxy_pass` targets. The upstream names in this repository must match them. The role checks this. See [`render-upstreams.yml`](../../ansible/roles/nginx/tasks/render-upstreams.yml) and [`config-nginx.yml`](../../ansible/roles/nginx/tasks/config-nginx.yml).

## Not recorded

- Cloudflare SSL mode for the Vultr host names: Not recorded in this repository.
- The meaning of the firewall source `cloudflare`: Not recorded in this repository.

For the full operator order, read [Configure a Vultr Environment](../infra-guides/ansible.md#configure-a-vultr-environment).
