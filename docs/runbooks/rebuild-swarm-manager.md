# Rebuild the Swarm manager

Make a new `ops-vm-swarm-mgr-1`, form a new Swarm on it, and deploy every stack again.

There is one manager. Without it, you cannot deploy, and the workers cannot choose a new one. Their tasks continue to run until step 6.

**[New VM](#1-find-the-image)** → **[Set up](#3-set-up-the-vm)** → **[New Swarm](#6-form-the-new-swarm)** → **[Deploy the stacks](#7-deploy-the-stacks)** · **[Problems](#problems)** · **[Practice](#practice-on-the-test-vms)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] You are in the root of `infra`.
- [ ] The command below prints `2`. Step 2 needs these two values to remove the old tailnet device.

```bash
direnv exec terraform/ops-swarm-vultr env | grep -c '^TAILSCALE_DEVICES_OAUTH_CLIENT_'
```

## 1. Find the image

```bash
direnv exec terraform/ops-swarm-vultr vultr-cli snapshot list
```

Copy the ID of the newest snapshot with the status `complete` and a description that starts with `img-`.

## 2. Replace the VM

> [!CAUTION]
> This deletes the VM and the Swarm state on it. Use `-replace`, not `tofu taint`: a tainted VM keeps its old tailnet device.

1. Replace the VM. Put the image ID in `<ID>`.

   ```bash
   direnv exec terraform/ops-swarm-vultr tofu -chdir=terraform/ops-swarm-vultr apply -var snapshot_id=<ID> -replace='module.fleet.vultr_instance.this["ops-vm-swarm-mgr-1"]'
   ```

   **You see:** `1 to add, 0 to change, 1 to destroy`. Answer `yes`. Then you see `tailscale: deleted`, or `tailscale: no tag:server device` if the VM was not on the tailnet.\
   **If not:** answer `no`, or go to [Problems](#problems).

2. Remove the old host key from your laptop.

   ```bash
   ssh-keygen -R ops-vm-swarm-mgr-1
   ```

3. Go to `ansible/` for steps 3 to 6.

   ```bash
   cd ansible
   ```

## 3. Set up the VM

This play upgrades the packages, can reboot the VM, and starts its monitoring.

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--base.yml -e variable_host=ops_swarm_mgr
```

## 4. Join the tailnet

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-tailscale--1b-server-join.yml -e variable_host=ops_swarm_mgr
```

**You see:** `ops-vm-swarm-mgr-1` in the name before `is online as tag:server`.\
**If not:** go to [Problems](#problems).

## 5. Prepare the manager

1. Run the play. It restores the files that the stacks use, and serves the deploy webhook.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--manager.yml -e variable_host=ops_swarm_mgr
   ```

2. Log Docker in to the registry on the manager. The deploy webhook and Gantry use this login. It is read-only and does not expire. Accept the new host key.

   ```bash
   doctl --context primary registry docker-config --show | ssh freecodecamp@ops-vm-swarm-mgr-1 'cat > .docker/config.json'
   ```

   The command shows nothing when it works. If you see an error, correct the cause and run it again.

3. In the Tailscale admin console, open **Services** and select `svc:swarm-wh-vultr`. In **Service hosts**, find the pending host and select **Approve**.

## 6. Form the new Swarm

> [!WARNING]
> The sites go down here. Each worker stops its tasks when it leaves the old Swarm. The sites stay down until you deploy the stacks.

1. Form the Swarm and move all workers to it.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-swarm--form.yml -e swarm_manager_group=ops_swarm_mgr -e swarm_worker_group=stg_api:stg_soc:stg_nws:stg_web:prd_api:prd_soc:prd_nws:prd_web -e swarm_rejoin=true
   ```

2. List the nodes.

   ```bash
   ssh freecodecamp@ops-vm-swarm-mgr-1 sudo docker node ls
   ```

   **You see:** the manager and each worker, all `Ready`.\
   **If not:** go to [Problems](#problems).

3. Go back to the root of `infra`.

   ```bash
   cd ..
   ```

## 7. Deploy the stacks

The new Swarm has no stacks, configs or secrets. The deploy workflows cannot create a stack, so deploy each one from your laptop. Do production first, because the sites are down.

| Stack | Page | On a new Swarm |
| --- | --- | --- |
| `prd-api`, `stg-api` | [API](deploy-api.md) | No version runs, so `curl` cannot show it. Use the newest tag, from the command below. |
| `prd-client-<lang>`, `stg-client-<lang>` | [Create a client stack](deploy-client.md#create-a-stack) | Do each language. Use the release of the last client deploy. |
| `prd-news`, `stg-news` | [News](deploy-news.md) | No service runs, so read `<registry>` with `doctl --context primary registry get`. |
| `prd-socrates`, `stg-socrates` | [Socrates](deploy-socrates.md) | Skip the Redis check. The deploy creates Redis. |
| `oncall` | [First deploy of oncall](deploy-oncall.md#first-deploy) | Create the two Chat secrets before you deploy. |

1. List the API tags. For staging, use `dev/learn-api`.

   ```bash
   doctl --context primary registry repository list-tags org/learn-api
   ```

2. Deploy each stack with its page.

3. Check that each service has all its replicas. The scheduled `oncall` services show `0/0` between runs.

   ```bash
   docker --context vultr service ls
   ```

## Problems

| You see | Do this |
| --- | --- |
| `curl: (22)`, or a variable `is not set`, in step 2 | The VM is not deleted. Correct the Tailscale OAuth client in `vultr/.env.enc` of `infra-secrets`, and do step 2 again. |
| `tailscale: delete ... failed: HTTP 403` | The VM is not deleted. The OAuth client has no right to delete that device. Correct its rights, and do step 2 again. |
| The tailnet name is `ops-vm-swarm-mgr-1-1` | The old device was still there. Remove both devices: [Rejoin the tailnet](fix-host.md#rejoin-the-tailnet). |
| `Re-run with -e swarm_rejoin=true` | A worker is in another Swarm, or a join failed. Run the command of step 6 again, with `swarm_rejoin=true`. |
| HTTP 503 when a worker joins | The worker cannot reach the manager on port 2377. Do the two checks below. A firewall on one of the VMs is the usual cause. |
| A node shows twice, one `Down` | It joined again with a new ID. Run `docker --context vultr node rm <ID of the Down node>`. |

For the HTTP 503, run this on the manager. It shows the VPC address that listens:

```bash
ss -Hltn sport = :2377
```

Then run this on the worker:

```bash
nc -z -w 5 <manager VPC address> 2377
```

## Practice on the test VMs

<details>
<summary>The same steps on <code>tst-vultr</code></summary>

Do the steps with these changes, and record the time from step 2 to the last `Ready` node.

| In the commands | Use |
| --- | --- |
| `terraform/ops-swarm-vultr` | `terraform/tst-vultr` |
| `ops-vm-swarm-mgr-1` | `tst-vm-mgr-1` |
| `ops_swarm_mgr` | `tst_mgr` |
| The list of worker groups | `tst_wkr` |

**Step 1.** Use the snapshot that the test VMs have now. Another one replaces every test VM.

```bash
direnv exec terraform/tst-vultr tofu -chdir=terraform/tst-vultr state show 'vultr_instance.tst["tst-vm-mgr-1"]' | grep snapshot_id
```

**Step 2.** The VM has a different name in the state.

```bash
direnv exec terraform/tst-vultr tofu -chdir=terraform/tst-vultr apply -var snapshot_id=<ID> -replace='vultr_instance.tst["tst-vm-mgr-1"]'
```

**Steps 5 and 7.** Skip them. Log in to each test VM in the Vultr web console. Then run the test from the root of `infra`:

```bash
SNAPSHOT_ID=<ID> CONSOLE_LOGIN_OK=yes direnv exec terraform/tst-vultr terraform/tst-vultr/spike-check.sh
```

**You see:** `0 checks failed`.

</details>
