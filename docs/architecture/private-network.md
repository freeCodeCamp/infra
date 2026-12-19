# Private Network

This page shows the private networks of the infrastructure and who reaches what. The networks are the Vultr VPC, the DigitalOcean network of the backoffice cluster and the tailnet. For the public path, see [`public-traffic.md`](public-traffic.md). For the clusters, see [`clusters.md`](clusters.md). For the data flows, see [`data-flows.md`](data-flows.md). For name resolution, see [`dns.md`](dns.md). The index is [`README.md`](README.md).

## Networks

| Network              | Provider     | Members                                                                              | Range                                                                      |
| -------------------- | ------------ | ------------------------------------------------------------------------------------ | -------------------------------------------------------------------------- |
| Vultr VPC            | Vultr        | Every VM of `stg`, `prd`, `tst`, `ops-swarm` and `ops-o11y` in one region            | `<vpc-cidr>`                                                               |
| DigitalOcean network | DigitalOcean | The 3 `ops-vm-tools-k3s-nyc3-0X` nodes and the load balancer `ops-lb-tools-k3s-nyc3` | Not recorded in this repository.                                           |
| Tailnet              | Tailscale    | Every VM, the operator devices and the CI jobs                                       | `100.64.0.0/10` (`tailnet_cidr` in `ansible/inventory/group_vars/all.yml`) |
| Pod and Service nets | k3s          | Inside each k3s cluster                                                              | `10.42.0.0/16` and `10.43.0.0/16`                                          |
| Swarm overlay pool   | Docker       | Inside the Swarm                                                                     | `10.60.0.0/16`                                                             |

The Terraform root [`terraform/vultr-base`](../../terraform/vultr-base/) creates one VPC for the region. Each VM attaches to it by description. The range comes from the variable `TF_VAR_vpc_cidr`. The repository does not hold the range.

## VPC Traffic

The Vultr firewall groups accept all TCP and UDP ports from the VPC range. Public ports are SSH (22 for each VM) and 80 and 443 (Cloudflare source, `pxy` VMs only). See [`terraform/vultr-base/main.tf`](../../terraform/vultr-base/main.tf).

```mermaid
flowchart LR
  subgraph vultr["Vultr VPC (<vpc-cidr>)"]
    pxy["pxy VMs"]
    svc["api, soc, nws and web VMs<br/>(Swarm workers)"]
    mgr["ops-vm-swarm-mgr-1<br/>(Swarm manager)"]
    o11y["ops-vm-o11y-1 to 3<br/>(k3s ops-o11y-vultr)"]
  end
  subgraph do["DigitalOcean (nyc3)"]
    tools["ops-vm-tools-k3s-nyc3-01 to 03<br/>(k3s ops-backoffice-tools)"]
  end
  pxy -->|"HTTP to published host ports"| svc
  mgr <-->|"Swarm: 2377, 7946, 4789"| svc
  svc -->|"Fluent Bit to vmauth NodePort"| o11y
  mgr -->|"Fluent Bit to vmauth NodePort"| o11y
  pxy -->|"Fluent Bit to vmauth NodePort"| o11y
```

- A `pxy` VM sends each request to the VPC address of an upstream VM. The upstream ports are in [`public-traffic.md`](public-traffic.md).
- The Swarm manager and the workers advertise and listen on their VPC addresses. The manager listens on `2377`. Swarm also uses `7946` and `4789` between the nodes. Only `2377` is named in this repository. The VPC rule opens all ports.
- Each Vultr host runs Fluent Bit. It sends logs to the `vmauth` NodePort of `ops-o11y-vultr`. The address of the receiver is in the 1Password field `vlagent_host`. The address is not in this repository.
- The k3s nodes of `ops-o11y-vultr` use the VPC for node traffic. k3s accepts NodePort traffic on the tailnet range and on the VPC range (`nodeport-addresses` in `ansible/inventory/group_vars/ops_o11y_vultr.yml`).
- The DigitalOcean nodes use no Vultr firewall group. The VPC of DigitalOcean is not described in this repository.

## Tailnet Membership

Each host joins the tailnet as `tag:server`. Tailscale SSH is off and Tailscale DNS is off.

- A fleet VM (`stg-`, `prd-` or `tst-` prefix) joins in the base play [`play-vultr--base.yml`](../../ansible/play-vultr--base.yml). The play includes the task files [`tailscale-install.yml`](../../ansible/tasks/tailscale-install.yml) and [`tailscale-server-join.yml`](../../ansible/tasks/tailscale-server-join.yml). The play [`play-tailscale--1b-server-join.yml`](../../ansible/play-tailscale--1b-server-join.yml) is the entry point for a re-join.
- The Swarm manager and the 3 o11y nodes also carry `tag:server`, with Tailscale SSH and DNS off. For the join steps, see [`tailscale.md`](../infra-guides/tailscale.md).
- The task file checks that the host is online with only `tag:server`, `RunSSH` false and `CorpDNS` false.

## Tailnet Access Policy

The policy is the file `policy.hujson` in the repository `freeCodeCamp/tailscale-acls`. A GitHub Actions workflow of that repository syncs the file to the tailnet. A separate OIDC trust credential lets that workflow write the policy.

```mermaid
flowchart LR
  ops["group:ops"]
  adm["Owner and admins"]
  mem["Members"]
  ci["tag:ci<br/>(GitHub Actions job)"]
  tagged["All tagged devices"]
  server["tag:server"]
  services["tag:services"]
  pages["svc:grafana<br/>svc:argocd-o11y<br/>svc:alertmanager-o11y"]
  wh["svc:swarm-wh-vultr"]
  own["Member devices"]
  ops -->|"all ports"| tagged
  adm -->|"all ports"| server
  adm -->|"all ports"| services
  adm -->|"all ports"| retired["tag:added-by-ops<br/>tag:deployment-tgt<br/>(retired)"]
  mem -->|"443 only"| pages
  mem -->|"own devices only"| own
  ci -->|"443 only"| wh
  tagged -. "no grant" .-> own
```

- `group:ops` has one member. It reaches every tagged device on every port.
- The owner and the admins reach `tag:server` and `tag:services` on every port. They also reach the two retired tags, `tag:added-by-ops` and `tag:deployment-tgt`, which no device carries. These grants keep a host reachable if it logs in again with an old local tag.
- A member reaches the three Service pages on port 443, and the own devices of the user. A member does not reach the devices of another member.
- A job with `tag:ci` reaches only `svc:swarm-wh-vultr`, on port 443.
- No grant lets a tagged device reach a member device.
- The policy has no `ssh` rules, so Tailscale SSH accepts no connection. Tailscale SSH is off on every host. The network grants decide who reaches port 22 for OpenSSH.

## Tailscale Services

A Tailscale Service gives one tailnet name and port 443 to a tool that runs on a host. A host serves the Service with `tailscale serve`.

The Services are `svc:grafana`, `svc:argocd-o11y` and `svc:alertmanager-o11y` on the 3 o11y nodes, and `svc:swarm-wh-vultr` on the Swarm manager. The inventory table with the plays is in [`tailscale.md`](../infra-guides/tailscale.md#services).

The o11y play reads each ClusterIP from the cluster. It stops if a node serves a Service to another target. The names and ports are in `o11y_tailnet_services` in `ansible/inventory/group_vars/ops_o11y_vultr.yml`.

The steps to define and approve a Service are in [`ansible.md`](../infra-guides/ansible.md#configure-a-vultr-environment) for `svc:swarm-wh-vultr` and in [`ansible.md`](../infra-guides/ansible.md#serve-the-o11y-web-uis-on-the-tailnet) for the three o11y Services.

## Operator Access

An operator reaches the hosts from a device that runs the Tailscale client. The operator must be the owner, an admin or in `group:ops`. The client resolves the names `ops-vm-*` and `<name>.<tailnet>.ts.net`.

```mermaid
flowchart LR
  op["Operator device<br/>(Tailscale client, MagicDNS)"]
  subgraph tn["Tailnet"]
    host["Host (tag:server)<br/>OpenSSH on port 22"]
    mgr["ops-vm-swarm-mgr-1"]
    k3s["k3s API on port 6443"]
  end
  op -->|"ssh freecodecamp@host"| host
  op -->|"docker --context vultr<br/>ssh://freecodecamp@ops-vm-swarm-mgr-1"| mgr
  op -->|"kubectl --kubeconfig<br/>k3s/cluster/.kubeconfig.yaml"| k3s
  op -->|"HTTPS to a Service"| svcs["svc:grafana, svc:argocd-o11y,<br/>svc:alertmanager-o11y"]
```

- **SSH.** OpenSSH over the tailnet. The [`sshd` role template](../../ansible/roles/sshd/templates/hardening.conf.j2) sets `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitRootLogin no` and `PubkeyAuthentication yes`, and limits the users with `AllowUsers`. The user is `freecodecamp`. Public SSH on port 22 stays open.
- **Docker.** The context `vultr` points at the manager over SSH. The manager name resolves only on the tailnet, so start Tailscale first. The create command is in [`docker-swarm.md`](../infra-guides/docker-swarm.md#usage).
- **kubectl.** Give `--kubeconfig k3s/<cluster>/.kubeconfig.yaml` on each call. The cluster names are `ops-o11y-vultr` and `ops-backoffice-tools`. See [`k3s-general.md`](../infra-guides/k3s-general.md).
- **Web tools.** Open the Service names of the o11y tools in a browser on the operator device.

## CI Deploy Path

A GitHub Actions job of `freeCodeCamp/freeCodeCamp` joins the tailnet and calls the deploy webhook on the Swarm manager. Each deploy environment has one OIDC trust credential with the tag `tag:ci`. The credential accepts only the matching GitHub environment. The repository `freeCodeCamp/freeCodeCamp` holds the workflow. This repository does not.

```mermaid
sequenceDiagram
  participant GH as GitHub Actions job
  participant TS as Tailscale control plane
  participant WH as svc:swarm-wh-vultr (manager)
  participant SW as Docker Swarm
  GH->>TS: Present the OIDC token of the deploy environment
  TS-->>GH: Join as tag:ci
  GH->>WH: POST to the webhook on port 443
  Note over GH,WH: The policy allows tag:ci to this Service on 443 only
  WH->>SW: docker service update (deploy_service.sh)
  SW-->>WH: Deploy result
  WH-->>GH: Response
```

- The environments are `stg-api`, `stg-clients`, `prd-api` and `prd-clients`.
- The manager serves the Service to a local port. The `oncall` stack publishes the webhook on that port. See [`docker-swarm-oncall.md`](../infra-guides/docker-swarm-oncall.md).
- Each call carries a shared secret in a header. The hook endpoints are `/hooks/run-gantry`, `/hooks/deploy-stg` and `/hooks/deploy-prd`.
- `/hooks/deploy-stg` and `/hooks/deploy-prd` run `deploy_service.sh`, which runs `docker service update` to one image digest. `/hooks/run-gantry` runs Gantry. See [Deploy Hooks](../infra-guides/docker-swarm-oncall.md#deploy-hooks). The workflow and the trust credential names are not recorded in this repository. The [Gantry example](../infra-guides/docker-swarm-oncall.md#gha-integration) uses an OIDC trust credential, as the deploy workflows do.

## Device Lifecycle

```mermaid
flowchart LR
  create["Terraform creates the VM"]
  join["Base play joins the VM<br/>as tag:server"]
  live["VM is a tailnet device"]
  destroy["tofu destroy"]
  del["tailscale-device-delete.sh<br/>deletes the device"]
  create --> join --> live --> destroy --> del
```

- **Join.** The play reads the field `credential` of the 1Password item `Tailscale-OAuth-Client-server-join` in the vault `Service-Automation`. The item holds an OAuth client with the tag `tag:server`. The task writes the key to `/run/tailscale-server-join/key` and deletes it after the join.
- **Delete.** [`terraform/modules/vultr-fleet/main.tf`](../../terraform/modules/vultr-fleet/main.tf) runs [`tailscale-device-delete.sh`](../../terraform/modules/vultr-fleet/tailscale-device-delete.sh) when a VM is destroyed. The script finds the device by host name and deletes it through the Tailscale API. It uses the variables `TAILSCALE_DEVICES_OAUTH_CLIENT_ID` and `TAILSCALE_DEVICES_OAUTH_CLIENT_SECRET`. It treats a device that is already gone as success.
- **Re-join.** If the join check fails, follow the steps in [`tailscale.md`](../infra-guides/tailscale.md#fleet-join).
