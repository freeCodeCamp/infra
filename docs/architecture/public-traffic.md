# Public traffic

How a request from a user reaches a service.

```mermaid
flowchart LR
  user["User"] -->|"HTTPS"| cf["Cloudflare"]
  cf -->|"HTTPS, port 443"| pxy["NGINX<br/>3 pxy VMs"]
  pxy -->|"HTTP in the VPC"| api["API<br/>3 api VMs"]
  pxy --> soc["Socrates<br/>3 soc VMs"]
  pxy --> nws["News<br/>3 nws VMs"]
  pxy --> web["Client<br/>3 web VMs"]
```

1. The public name points at Cloudflare, not at a Vultr host.
2. Cloudflare connects to one of the three proxies.
3. NGINX selects a group of VMs from the host name and the path.
4. The VM sends the request from its published port to the container.

Staging and production have the same layout. Their VMs start with `stg-` and `prd-`, such as `prd-vm-api-1`.

## Groups in NGINX

| Group | Services | VMs |
| --- | --- | --- |
| `api` | `svc-api-alpha` and `svc-api-bravo` | `api` |
| `socrates` | The Socrates services | `soc` |
| `jms-<lang>` | One News service for each language. `eng` is in production only. | `nws` |
| `client-<lang>` | One client service for each language | `web` |

The ports are in [`vultr-maps.yml`](../../ansible/vars/vultr-maps.yml). The groups must have the same names as in `freeCodeCamp/nginx-config`.

## Limits

- **No health check removes a proxy.** If a connection fails with a 521, 522, 523, 525 or 526 error, Cloudflare tries one other proxy. To take a proxy out of the traffic, use the [traffic runbook](https://github.com/freeCodeCamp/terraform-cloudflare/blob/main/cf-origin-records/README.md#a-vultr-nginx-vm-must-get-no-traffic) (private repository).
- Ports 80 and 443 are open to Cloudflare only, on the proxies only.
- The proxies use the VPC address of each VM. A new VM needs a [new upstream map](../runbooks/set-up-vultr-host.md#4-update-the-upstream-map).

## Where each part is defined

| Part | Defined in |
| --- | --- |
| Public DNS records | `cf-origin-records` in the private repository `terraform-cloudflare` |
| Firewall and VPC | [`terraform/vultr-base`](../../terraform/vultr-base/) |
| VMs | [`terraform/stg-vultr`](../../terraform/stg-vultr/), [`terraform/prd-vultr`](../../terraform/prd-vultr/) |
| NGINX sites | The repository `freeCodeCamp/nginx-config` |
| NGINX setup and certificates | [`play-vultr--nginx.yml`](../../ansible/play-vultr--nginx.yml), with encrypted files from `infra-secrets` |
| Upstream map | [`play-vultr--render-maps.yml`](../../ansible/play-vultr--render-maps.yml) |
| Services | [`docker/swarm/stacks`](../../docker/swarm/stacks/), and [Swarm and its stacks](../guides/swarm.md) |
