# Tailscale Infrastructure Inventory

Hosts join the tailnet through the Ansible plays below. The admin console lists every device.

On Vultr, these plays join the VMs to the tailnet. Public SSH (key-only) stays open on each VM.

- `play-vultr--base.yml` joins the fleet VMs (the `vultr_fleet` group: labels that start with `stg-`, `prd-` or `tst-`).
- `play-tailscale--1b-server-join.yml` joins any host, such as the Swarm manager or an o11y VM.
- Each host gets the tag `tag:server`, with Tailscale SSH and Tailscale DNS off.

## Fleet Join

The fleet join reads the field `credential` of the 1Password item `Tailscale-OAuth-Client-server-join` in the vault `Service-Automation`. The item holds the secret of an OAuth client with the scope `auth_keys` and the tag `tag:server`. Unlock the 1Password app before you run the play. `op` reads the item through the app. If the app is locked, or if you do not approve its prompt, the play stops with `Unable to sign in to 1Password`. If the item is missing, the base play stops at the join, after every role.

The play skips the join on a VM that is on the tailnet. Then it checks that the VM is online with only `tag:server`, with Tailscale SSH and Tailscale DNS off. If the check fails on a VM:

1. On the VM, run `sudo tailscale logout`.
2. In the admin console, remove the device of the VM.
3. Run `play-tailscale--1b-server-join.yml` with `-e variable_host=<VM name>`.
4. If the VM is a k3s node, restart CoreDNS on its cluster: `kubectl --kubeconfig k3s/<cluster>/.kubeconfig.yaml -n kube-system rollout restart deployment/coredns`. CoreDNS keeps the DNS servers that it read when it started.
5. If the VM runs Docker containers, recreate each Swarm service that has a task on it: `docker --context vultr service update --force <service>`. A container keeps the DNS servers that it got when Docker created it.
6. If the VM serves a Tailscale Service, run the play of that Service again. Then, in **Services**, approve the new device. The new join makes a new device.

## Change the Tags of a Host

Use this procedure to move a host that is on the tailnet to `tag:server`. The host keeps its device, so it needs no new approval for its Services.

Do not remove the old tag from the policy before step 4 passes. A host that still lists a removed tag in `AdvertiseTags` can fail its next login.

1. In the admin console, open **Machines**, then the actions menu of the host, then **Edit ACL tags…**. Set `tag:server` as the only tag and click **Save**.
2. On the host, set the same tag in the local settings. Restate the other flags of the join: `sudo tailscale up --advertise-tags=tag:server --accept-dns=false --ssh=false --hostname=<host>`.
3. If the host serves a Tailscale Service, advertise each Service again: `sudo tailscale serve advertise <svc:name>`. Step 2 clears the list of advertised Services.
4. Check the result: `tailscale debug prefs` shows only `tag:server` in `AdvertiseTags` and each Service in `AdvertiseServices`.

## Services

| Service              | Host                    | Purpose                                                               |
| -------------------- | ----------------------- | --------------------------------------------------------------------- |
| `svc:swarm-wh-vultr` | `ops-vm-swarm-mgr-1`    | Deploy webhook of the Vultr Swarm (`play-vultr--manager.yml`)         |
| `svc:grafana`        | `ops-vm-o11y-1` to `-3` | Grafana of `ops-o11y-vultr` (`play-vultr--o11y-tailnet-services.yml`) |
| `svc:argocd-o11y`    | `ops-vm-o11y-1` to `-3` | Argo CD of `ops-o11y-vultr` (`play-vultr--o11y-tailnet-services.yml`) |
| `svc:alertmanager-o11y` | `ops-vm-o11y-1` to `-3` | Alertmanager of `ops-o11y-vultr`, with no login (`play-vultr--o11y-tailnet-services.yml`) |

Name the Service of a tool that each cluster can run with the cluster, such as `svc:argocd-o11y`.

## Management

**Admin Console:** https://login.tailscale.com/admin/machines
