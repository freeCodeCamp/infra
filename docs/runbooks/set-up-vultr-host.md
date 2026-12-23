# Set up a Vultr host

Replace a VM, build an environment, or change where the proxies send requests.

| You want to | Do |
| --- | --- |
| Replace a VM that runs a site (`api`, `soc`, `nws`, `web`) | Parts [1](#1-create-the-vm), [2](#2-set-up-the-base), [3](#3-join-the-swarm) and [4](#4-update-the-upstream-map) |
| Replace a proxy (`pxy`) | [Replace a proxy](#replace-a-proxy) |
| Build all VMs of an environment | Parts 1 to 4, with the group names |
| Change only the upstream map | Part [4](#4-update-the-upstream-map) |
| Replace the Swarm manager | [Rebuild the Swarm manager](rebuild-swarm-manager.md) |
| Replace a monitoring VM (`ops-vm-o11y`) | [Restore monitoring](restore-o11y.md#replace-a-vm) |
| Add a monitoring page | [Monitoring pages](#monitoring-pages) |

```mermaid
flowchart LR
  vm["1. Create the VM"] --> base["2. Base play"]
  base -->|"api, soc, nws, web"| swarm["3. Join the Swarm"]
  swarm --> map["4. Upstream map,<br/>NGINX play on all proxies"]
  base -->|"pxy"| one["NGINX play<br/>on the new proxy"]
  one --> dns["Cloudflare record"]
```

The commands use `stg-vm-api-1` as the example. For production, change each `stg` to `prd`.

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] No deploy and no [housekeeping](../guides/ansible.md#housekeeping) is in progress.
- [ ] You are in the root of `infra`.

## 1. Create the VM

1. Find the image. Copy the ID of the newest snapshot with the status `complete` and a description that starts with `img-`.

   ```bash
   direnv exec terraform/stg-vultr vultr-cli snapshot list
   ```

2. Replace the VM. To build an environment, remove the `-replace` part.

   ```bash
   direnv exec terraform/stg-vultr tofu -chdir=terraform/stg-vultr apply -var snapshot_id=<ID> -replace='module.fleet.vultr_instance.this["stg-vm-api-1"]'
   ```

   **You see:** `1 to add, 0 to change, 1 to destroy`. For a new environment, you see `15 to add, 0 to change, 0 to destroy`. Answer `yes`.\
   **If not:** answer `no`. No other VM must change.

3. Remove the old node from the Swarm. If you do not, part 3 cannot set the labels, because two nodes have the same name. Skip this for a proxy or a new environment.

   ```bash
   docker --context vultr node rm stg-vm-api-1
   ```

4. Remove the old host key from your laptop, then go to `ansible/` for the next parts.

   ```bash
   ssh-keygen -R stg-vm-api-1
   cd ansible
   ```

## 2. Set up the base

This play upgrades the packages, can reboot the VM, and joins it to the tailnet. It can wait 30 minutes for the package lock of the first boot.

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--base.yml -e variable_host=stg-vm-api-1
```

**You see:** `is online as tag:server`.\
**If not:** correct the cause, and run the play again.

To build an environment, use `variable_host=stg_pxy:stg_api:stg_soc:stg_nws:stg_web`.

## 3. Join the Swarm

1. Join the VM. It gets its labels from its name.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-swarm--form.yml -e swarm_manager_group=ops_swarm_mgr -e swarm_worker_group=stg-vm-api-1
   ```

   To build an environment, use `swarm_worker_group=stg_api:stg_soc:stg_nws:stg_web`. Then deploy its stacks: [Deploy the stacks](rebuild-swarm-manager.md#7-deploy-the-stacks).

2. Check that the tasks start on the VM.

   ```bash
   docker --context vultr node ps stg-vm-api-1
   ```

   **You see:** `Running` for each service.

## 4. Update the upstream map

A new VM has a new address. The proxies send it no requests until you do this part.

1. Write the new map as plain text, from `ansible/`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--render-maps.yml -e maps_env=stg -e maps_write=upstreams
   ```

2. In `infra-secrets`, encrypt the map and delete the plain text.

   ```bash
   cd ../../infra-secrets
   sops encrypt --input-type yaml --output-type yaml --output docker/vultr/pxy-upstreams-stg.yaml.enc docker/vultr/pxy-upstreams-stg.yaml.plaintext
   rm docker/vultr/pxy-upstreams-stg.yaml.plaintext
   ```

3. Commit and push `docker/vultr/pxy-upstreams-stg.yaml.enc`.

4. Go back to `ansible/`, and send the map to the proxies.

   ```bash
   cd ../infra/ansible
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--nginx.yml -e variable_host=stg_pxy
   ```

> [!IMPORTANT]
> If you change both environments, stop here. Sign in on <https://www.freecodecamp.dev/learn>. Start production only when this works.

## Replace a proxy

A new proxy has a new public address, and Cloudflare must get it.

> [!WARNING]
> Replace one proxy at a time. The other two serve the sites.

1. Take the proxy out of the traffic. Do steps 1 and 2 of [A Vultr NGINX VM must get no traffic](https://github.com/freeCodeCamp/terraform-cloudflare/blob/main/cf-origin-records/README.md#a-vultr-nginx-vm-must-get-no-traffic) (private repository).

2. Do parts [1](#1-create-the-vm) and [2](#2-set-up-the-base) for the proxy. A proxy is not in the Swarm.

3. Set up NGINX, from `ansible/`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--nginx.yml -e variable_host=stg-vm-pxy-1
   ```

4. Do step 3 of the Cloudflare section. It puts the proxy back, with its new address.

## Replace the Origin CA certificate

<details>
<summary>Change the certificate files of the proxies</summary>

The file has a map `nginx_tls_files` with these keys: `dhparam.pem`, `freecodecamp.dev.crt`, `freecodecamp.dev.key`, `freecodecamp.org.crt` and `freecodecamp.org.key`. The play stops if one is missing.

1. Edit the file, from the root of `infra`.

   ```bash
   sops edit --input-type yaml --output-type yaml ../infra-secrets/docker/vultr/pxy-origin-tls.yaml.enc
   ```

2. Commit and push the file in `infra-secrets`.

3. Run the NGINX play for `stg_pxy`: step 4 of part [4](#4-update-the-upstream-map).

4. Check the staging site. Then run the play for `prd_pxy`.

</details>

## Monitoring pages

Grafana, Argo CD and Alertmanager each have a Tailscale Service on the three monitoring nodes. The list is `o11y_tailnet_services` in `ansible/inventory/group_vars/ops_o11y_vultr.yml`.

1. For a new page only, add it to the list and define its Service. In the Tailscale admin console, open **Services**, select **Advertise**, then **Define a Service**. Set the name, the endpoint `tcp:443` and the tag `tag:services`.

2. Serve the pages, from `ansible/`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--o11y-tailnet-services.yml -e variable_host=ops_o11y_vultr
   ```

3. In **Services**, select the Service and **Approve** each new node.

4. Open the health page. Replace `<tailnet>`.

   | Page | It shows |
   | --- | --- |
   | `https://grafana.<tailnet>.ts.net/api/health` | `"database": "ok"` |
   | `https://argocd-o11y.<tailnet>.ts.net/healthz` | `ok` |
   | `https://alertmanager-o11y.<tailnet>.ts.net/-/healthy` | `OK` |

The Service `svc:swarm-wh-vultr` of the Swarm manager is defined in the same way.

## Problems

| You see | Do this |
| --- | --- |
| `failed the internet check` | The VM cannot reach the Ubuntu archive, and the play changed nothing. Correct the network, and run it again. |
| `Unable to sign in to 1Password` | Unlock the app, and run the play again on that VM. |
| `is not online as tag:server`, or a tailnet name that ends in `-1-1` | [Rejoin the tailnet](fix-host.md#rejoin-the-tailnet). |
| `Re-run with -e swarm_rejoin=true` | The VM is in another Swarm, or a join failed. Add `-e swarm_rejoin=true`. Its tasks stop when it leaves. |
| `No VPC address for` | The map needs all 15 VMs of the environment. Create the VMs that the message names. |
| `nginx -t failed on` | The play stopped before the reload, so NGINX runs its old config. Correct `freeCodeCamp/nginx-config` or the map, and run the play again. |
| `serves svc:... to ..., not to ...` | The target of the page changed. Run `sudo tailscale serve clear <svc:name>` on each node, then the play again. |
| `401` in the Fluent Bit log of a host | [Install the sender token again](rotate-credentials.md#fluent-bit-sender-token). |
