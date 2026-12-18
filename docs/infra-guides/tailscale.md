# Tailscale Infrastructure Inventory

Tailscale devices that the repository defines in a file. Hosts also join the tailnet through the Ansible plays below. The admin console lists every device.

On Vultr, these plays join the VMs to the tailnet. Public SSH (key-only) stays open on each VM.

- `play-vultr--base.yml` and `play-tailscale--1b-server-join.yml` join the fleet VMs (the `vultr_fleet` group: labels that start with `stg-`, `prd-` or `tst-`). Each fleet VM gets the tag `tag:server`, with Tailscale SSH and Tailscale DNS off.
- The Swarm manager and the 3 o11y VMs join through `play-tailscale--1a-up.yml`. This play refuses a fleet VM.

## Fleet Join

The fleet join reads the field `credential` of the 1Password item `Tailscale-OAuth-Client-server-join` in the vault `Service-Automation`. The item holds the secret of an OAuth client with the scope `auth_keys` and the tag `tag:server`. Unlock the 1Password app before you run the play. `op` reads the item through the app. If the app is locked, or if you do not approve its prompt, the play stops with `Unable to sign in to 1Password`. If the item is missing, the base play stops at the join, after every role.

The play skips the join on a VM that is on the tailnet. Then it checks that the VM is online with only `tag:server`, with Tailscale SSH and Tailscale DNS off. If the check fails on a VM:

1. On the VM, run `sudo tailscale logout`.
2. In the admin console, remove the device of the VM.
3. Run `play-tailscale--1b-server-join.yml` with `-e variable_host=<VM name>`.

## Architecture

```
                      Tailscale Network (<tailnet>.ts.net)
                                    |
                    +---------------+---------------+
                    |                               |
                    v                               v
          +-------------------+          +------------------+
          | backoffice-tools  |          | Docker Swarm     |
          | k3s cluster       |          |                  |
          |                   |          |                  |
          | - operator        |          | Host Tailscale   |
          +-------------------+          +------------------+
```

## Device Inventory

| Device                        | Cluster          | Type     | FQDN |
| ----------------------------- | ---------------- | -------- | ---- |
| `ops-k3s-backoffice-operator` | backoffice-tools | Operator | -    |

**Defined in the repository: 1 device**

## Services

| Service              | Host                    | Purpose                                                               |
| -------------------- | ----------------------- | --------------------------------------------------------------------- |
| `svc:swarm-wh-vultr` | `ops-vm-swarm-mgr-1`    | Deploy webhook of the Vultr Swarm (`play-vultr--manager.yml`)         |
| `svc:grafana`        | `ops-vm-o11y-1` to `-3` | Grafana of `ops-o11y-vultr` (`play-vultr--o11y-tailnet-services.yml`) |
| `svc:argocd-o11y`    | `ops-vm-o11y-1` to `-3` | Argo CD of `ops-o11y-vultr` (`play-vultr--o11y-tailnet-services.yml`) |
| `svc:alertmanager-o11y` | `ops-vm-o11y-1` to `-3` | Alertmanager of `ops-o11y-vultr`, with no login (`play-vultr--o11y-tailnet-services.yml`) |

Name the Service of a tool that each cluster can run with the cluster, such as `svc:argocd-o11y`.

## Naming Convention

| Pattern                       | Example                        | Purpose             |
| ----------------------------- | ------------------------------ | ------------------- |
| `ops-k3s-<cluster>-operator`  | `ops-k3s-backoffice-operator`  | Kubernetes operator |
| `ops-k3s-<cluster>-<service>` | `ops-k3s-backoffice-<service>` | Service ingress     |

## Configuration

| Cluster          | Path                                          |
| ---------------- | --------------------------------------------- |
| backoffice-tools | `k3s/ops-backoffice-tools/cluster/tailscale/` |

## Management

**Admin Console:** https://login.tailscale.com/admin/machines

**Install or upgrade the operator:** [`ops-backoffice-tools.md`](./ops-backoffice-tools.md#tailscale-operator).
