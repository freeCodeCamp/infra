# Fix a host

Put a host back on the tailnet, refresh its DNS, or remove a stray network device.

| You see | Go to |
| --- | --- |
| A host is not on the tailnet | [Rejoin the tailnet](#rejoin-the-tailnet) |
| `is not online as tag:server with Tailscale SSH and DNS off` | [Rejoin the tailnet](#rejoin-the-tailnet) |
| Names do not resolve after a DNS change on a host | [Refresh DNS](#refresh-dns) |
| Swarm tasks stay `Rejected`, with `file exists` | [Stray overlay device](#stray-overlay-device) |

If the VM is lost, [replace it](set-up-vultr-host.md).

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] You are in the root of `infra`.

## Rejoin the tailnet

If the host was never on the tailnet, start at step 4.

1. Find the public IP of the VM.

   ```bash
   direnv exec terraform/stg-vultr vultr-cli instance list
   ```

2. Log the VM out of the tailnet. Use the public IP, because the tailnet name stops here.

   ```bash
   ssh freecodecamp@<public IP> sudo tailscale logout
   ```

3. Open [Machines](https://login.tailscale.com/admin/machines) in the Tailscale admin console, and remove the VM.

4. Join it again, from `ansible/`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-tailscale--1b-server-join.yml -e variable_host=<VM>
   ```

   **You see:** `is online as tag:server`.\
   **If not:** for `Unable to sign in to 1Password`, unlock the app and run the play again.

5. If Tailscale DNS was on before, do [Refresh DNS](#refresh-dns).

6. If the VM serves a Tailscale Service, serve it again and approve the VM. The new join is a new device.

   - Swarm manager: [Prepare the manager](rebuild-swarm-manager.md#5-prepare-the-manager).
   - Monitoring node: [Monitoring pages](set-up-vultr-host.md#monitoring-pages).

## Refresh DNS

CoreDNS and each container copy the DNS servers of their host when they start. After a change on the host, start them again. [DNS](../architecture/dns.md) shows how.

**On a k3s node**

1. Select the cluster. For the backoffice nodes, use `ops-backoffice-tools`. Your shell stays on this cluster until you close it.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   ```

2. Restart CoreDNS.

   ```bash
   kubectl -n kube-system rollout restart deployment/coredns
   ```

3. Look up a public name from a new pod.

   ```bash
   kubectl run dns-check --rm -it --restart=Never --image=curlimages/curl:8.22.0 --command -- nslookup www.freecodecamp.org
   ```

**On a Swarm node**

1. List the tasks on the node.

   ```bash
   docker --context vultr node ps --filter desired-state=running <VM>
   ```

2. Recreate each service, one at a time. This recreates its tasks on every node, not only on this one.

   ```bash
   docker --context vultr service update --force <service>
   ```

   **You see:** `converged`.

3. Look up a public name from a new container. `docker ps` on the VM shows the container names.

   ```bash
   ssh freecodecamp@<VM> docker exec <container> getent hosts www.freecodecamp.org
   ```

## Stray overlay device

Docker can leave a network device behind when it stops. The next tasks on that node then fail:

```text
network sandbox join failed: ... error creating vxlan interface: file exists
```

If the device is from the `ingress` network, the tasks run, but the Docker journal shows `Failed creating ingress network: ... file exists`.

1. Find the node that rejects the tasks.

   ```bash
   docker --context vultr service ps --no-trunc <service>
   ```

2. List the stray devices on that node. Their names start with `vx-`.

   ```bash
   ssh freecodecamp@<VM> ip -o link show type vxlan
   ```

3. Delete each one. Swarm starts the tasks at its next attempt.

   ```bash
   ssh freecodecamp@<VM> sudo ip link delete <vx-device>
   ```

Each start of Docker removes these devices. If one stays after a restart, install the guard again with `play-swarm--docker-guard.yml`: [Swarm plays](../guides/ansible.md#swarm-plays). The cause is a Docker bug, [moby#49555](https://github.com/moby/moby/issues/49555).

## Change the tag of a host

<details>
<summary>Move a host to <code>tag:server</code> and keep its device</summary>

The host keeps its device, so its Services need no new approval. **Do not remove the old tag from the tailnet policy before step 4 passes.** If you do, the next login of the host can fail.

1. In [Machines](https://login.tailscale.com/admin/machines), open the menu of the host and select **Edit ACL tags…**. Set only `tag:server`, and select **Save**.

2. Set the same tag on the host.

   ```bash
   ssh freecodecamp@<VM> sudo tailscale up --advertise-tags=tag:server --accept-dns=false --ssh=false --hostname=<VM>
   ```

3. If the host serves a Tailscale Service, advertise each one again. Step 2 clears the list.

   ```bash
   ssh freecodecamp@<VM> sudo tailscale serve advertise <svc:name>
   ```

4. Read the settings. `AdvertiseTags` shows only `tag:server`, and `AdvertiseServices` shows each Service.

   ```bash
   ssh freecodecamp@<VM> sudo tailscale debug prefs
   ```

</details>
