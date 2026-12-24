# Ansible plays

What each play in `ansible/` does, and how to run it.

**[Run a play](#run-a-play)** · **[Hosts](#host-plays)** · **[Swarm](#swarm-plays)** · **[Vultr](#vultr-plays)** · **[k3s](#k3s-plays)** · **[Housekeeping](#housekeeping)** · **[GitHub workflows](#github-workflows)** · **[Limits](#limits)** · **[Problems](#problems)**

To add or replace a VM, use [Set up a Vultr host](../runbooks/set-up-vultr-host.md).

## Run a play

[Set up your laptop](laptop-setup.md) first. Unlock the 1Password app: some plays read it. Run each command from `ansible/`.

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-any--uptime.yml -e variable_host=stg_api
```

- `variable_host` is a group, such as `stg_api`, or one VM, such as `stg-vm-api-1`. Put `:` between two names.
- Add `--check` to see the changes and make none.
- The output is also in `ansible/.ansible/ansible.log`.

Show the groups:

```bash
ansible-inventory -i inventory/vultr.yml -i inventory/constructed.yml --graph
```

The backoffice nodes are on DigitalOcean. Use `-i inventory/digitalocean.yml` for them, with `DO_API_TOKEN` from `../../infra-secrets/do-primary/.env.enc`. [Secrets](secrets.md) shows how to load that file.

> [!IMPORTANT]
> Use one checkout for the whole command. A path into another clone or worktree mixes the code of two branches.

## Host plays

Each play takes `variable_host`. The last column lists its other inputs.

| Play | What it does | Other inputs |
| --- | --- | --- |
| `play-any--uptime.yml` | Shows the uptime | — |
| `play-any--check-disk-space.yml` | Fails on a host that uses too much disk or too many inodes. The limit is 80%. | `variable_disk_threshold`, `variable_inode_threshold`, `variable_disk_fstypes` |
| `play-any--verify-nginx.yml` | Checks NGINX, and restarts it once if it is down | `variable_nginx_port` |
| `play-any--update.yml` | Upgrades the packages, except held ones, and removes old Docker images | `variable_serial` |
| `play-any--reboot.yml` | Reboots a host that needs it or is up for more than 7 days, then checks its Swarm services | `variable_force_reboot=true`, `variable_manager`, `variable_serial` |
| `play-any--restart-docker.yml` | Restarts Docker if it is down, or if you force it | `variable_force_restart=true`, `variable_serial` |
| `play-any--fail2ban.yml` | Installs and configures fail2ban | `variable_serial` |
| `play-any--cleanup-jms.yml` | Removes old Docker images | `variable_serial` |
| `play-any--git-patch.yml` | Applies a patch from `files/patches/` to a repository on the host | `variable_patch_file` and `variable_repo_dir` (required), `variable_followup_script`, `variable_followup_force=true`, `variable_source_envs` |
| `play-tailscale--0-install.yml` | Installs Tailscale | `variable_serial` |
| `play-tailscale--1b-server-join.yml` | Installs Tailscale and joins the host as `tag:server` | `variable_serial` |
| `play-tailscale--2-add-cert.yml` | Gets the HTTPS certificate of the tailnet name | `variable_tailnet_dns_name` (required), `variable_serial` |
| `play-tailscale--9-down.yml` | Disconnects the host from the tailnet | `variable_serial` |

An old image stays if a container uses it. The 2 newest of each repository stay, and so does an image of less than 7 days. The limits are in `roles/docker/defaults/main.yml`.

## Swarm plays

| Play | What it does | Inputs |
| --- | --- | --- |
| `play-swarm--form.yml` | Forms the Swarm, joins the workers and sets the node labels | `swarm_manager_group`, `swarm_worker_group`, `swarm_rejoin=true` for a worker of another Swarm |
| `play-swarm--verify.yml` | Checks each node, then the services | `variable_host`, `variable_manager`, `variable_service_prefix`, `variable_swarm_retries` |
| `play-swarm--upgrade-docker.yml` | Upgrades Docker on one node at a time, and checks the services after each node | `variable_host`, `variable_manager`, `variable_service_prefix`, `variable_swarm_retries` |
| `play-swarm--docker-guard.yml` | Holds the Docker packages, and removes [stray overlay devices](../runbooks/fix-host.md#stray-overlay-device) each time Docker starts | `variable_host`, `variable_serial` |

Housekeeping does not upgrade Docker, because its packages are held. Upgrade one staging group first:

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-swarm--upgrade-docker.yml -e variable_host=stg_api -e variable_service_prefix=stg-
```

## Vultr plays

| Play | What it does | Inputs |
| --- | --- | --- |
| `play-vultr--base.yml` | Sets up a host: packages, sudo, fail2ban, Docker, node exporter, Fluent Bit and sshd. Joins a `stg-`, `prd-` or `tst-` VM to the tailnet. | `variable_host`, `variable_serial`, `--tags login_user` for the shell and group steps only |
| `play-vultr--fluent-bit.yml` | Changes only Fluent Bit, which sends the logs and metrics | `variable_host`, `variable_serial` |
| `play-vultr--manager.yml` | Prepares the Swarm manager, and serves the deploy webhook on the tailnet | `variable_host=ops_swarm_mgr` |
| `play-vultr--render-maps.yml` | Writes the NGINX upstream map as plain text | `maps_env=stg` or `prd`, `maps_write=upstreams` |
| `play-vultr--nginx.yml` | Sets up NGINX on a proxy, with its certificates and upstream map | `variable_host=stg_pxy` or `prd_pxy` |
| `play-vultr--o11y-tailnet-services.yml` | Serves the [monitoring pages](../runbooks/set-up-vultr-host.md#monitoring-pages) on the tailnet | `variable_host=ops_o11y_vultr` |

Change Fluent Bit on all hosts, for example after a new `vlagent_host`:

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--fluent-bit.yml -e variable_host=provider_vultr
```

> [!WARNING]
> The first base run on a VM upgrades its packages and can reboot it. The file `/var/lib/freecodecamp-first-configure` on the VM shows that this is done.

## k3s plays

| Play | What it does | Inputs |
| --- | --- | --- |
| `play-k3s--servers.yml` | Installs k3s on the monitoring nodes or an [app cluster](../runbooks/build-app-cluster.md), saves an etcd snapshot, and writes the kubeconfig to your laptop | `variable_host=ops_o11y_vultr` or `<env>_k3s` |
| `play-k3s--reboot.yml` | Reboots one node at a time, and waits for a healthy cluster before and after each | `variable_host=ops_o11y_vultr`, `variable_force_reboot=true` |
| `play-k3s--verify-o11y.yml` | Checks the cluster, then runs a short test pod on each node | `variable_host=ops_o11y_vultr` |
| `play-k3s--longhorn.yml` | Installs Longhorn on the backoffice nodes | `variable_host=tools_k3s` |
| `play-k3s--teardown.yml` | Removes k3s from **every host in the group** | `variable_host`, `confirm_teardown=<group>` (required), `skip_snapshot=true` |

Apply a change of the k3s settings or the etcd key. Unlock the 1Password app first. The play restarts k3s on each node, and keeps the k3s version that runs now. `--forks=1` restarts one node at a time.

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-k3s--servers.yml -e variable_host=ops_o11y_vultr --forks=1
```

> [!CAUTION]
> Do not run this command when `ops-vm-o11y-1` is a new VM: it starts a new, empty cluster. Use [Replace a VM](../runbooks/restore-o11y.md#replace-a-vm).

<details>
<summary>What the cluster check needs, and how to remove manual snapshots</summary>

The check passes when all of these are true:

- Each node is ready and accepts pods, and etcd is healthy.
- Each workload in the namespace `o11y` is ready.
- No container in `o11y` stopped in the last 15 minutes. Job pods do not count.

The reboot play waits up to 20 minutes for this before a reboot, and up to 30 minutes after it. If a reboot fails, look for a cordoned node and uncordon it.

The plays set `kernel.apparmor_restrict_unprivileged_unconfined=0`. Without it, a container cannot send a signal to itself (Launchpad 2172746). The test pod checks this.

k3s does not remove a manual etcd snapshot. To keep the newest 3, run this on the node that saved them. Give both limits, or R2 keeps 60:

```bash
sudo k3s etcd-snapshot prune --name on-demand --etcd-snapshot-retention 3 --etcd-s3-retention 3
```

</details>

## Housekeeping

The [oncall stack](oncall.md) starts `ansible--housekeeping.yml` on Wednesday and Saturday. It upgrades and reboots staging, checks it, and then does production.

```mermaid
flowchart LR
  window{"Wed or Sat,<br/>00:00-06:00 UTC?"} -->|yes| stg["Staging:<br/>update, reboot, check"]
  window -->|no| stop["Stop"]
  stg -->|pass| prd["Production:<br/>update, reboot, check"]
  stg -->|fail| last["Last check of NGINX<br/>and Swarm"]
  prd -->|pass| mgr["Reboot the Swarm manager,<br/>then the monitoring nodes"]
  prd -->|fail| last
  mgr --> last
  last --> chat["Summary in Google Chat"]
```

- To run it at another time, start the workflow with `window_check` off.
- A failed staging step stops production for that night. An NGINX that was down also counts as a failure, even if the restart fixed it.
- After each Swarm node reboots, the play waits up to 20 minutes for the services. If they do not recover, no other node of that group reboots.
- A host with a broken NGINX config does not reboot. Correct the config, then reboot it by hand.
- The details of a Swarm failure are in the job log, not in Chat.

## GitHub workflows

The workflows run on Vultr hosts only. `update` and `reboot` take `check: true` to change nothing. To force a k3s reboot, run the play from your laptop.

- The GitHub workflows that use the fleet keys run only from `main`. These are the `ansible--*` workflows (not `ansible--test.yml`), `packer--vultr.yml` and `vultr--snapshot-cleanup.yml`. The keys `SSH_PRIVATE_KEY`, `VULTR_API_KEY` and `VULTR_ROOT_PASSWORD` are secrets of the GitHub environment `fleet`, not of the repository. Set its deployment branches to "Selected branches and tags", with one branch rule, `main`, and no tag rule. Do not use "Protected branches only": it can let every branch in. To replace one, run `gh secret set <name> -R freeCodeCamp/infra --env fleet`. A new workflow job that uses one must name this environment.

## Limits

**Order.** A play with `variable_serial` does one host at a time and stops at the first failure. Give a number to do more at a time. The NGINX, Docker upgrade, patch and k3s reboot plays always do one host at a time.

**Restarts.** systemd stops the restart loop of these two services. The service then shows `failed`.

| Service | Stops after | Set in |
| --- | --- | --- |
| `nginx` | 10 starts in 10 minutes, 20 s apart | `roles/nginx/tasks/harden-unit.yml` |
| `node_exporter` | 5 starts in 10 minutes, 15 s apart | `roles/node-exporter/templates/node_exporter.service.j2` |

Correct the cause, then run `sudo systemctl restart <service>` on the host.

**Logs.** Fluent Bit does not send its own `info` lines. To read them, run `journalctl -u fluent-bit` on the host.

## Problems

| You see | Do this |
| --- | --- |
| `Could not match supplied host pattern` | The group name is wrong, `variable_host` is missing (the name is then `null`), or the inventory is empty. Show the groups. |
| `HTTP Error 401: Unauthorized` | `VULTR_API_KEY` is not loaded. Run from `ansible/`, and see [Secrets](secrets.md). |
| `TF_VAR_vpc_cidr is not set` | The variable is not loaded. Do the same. |
| `TF_VAR_vpc_cidr must be a private IPv4 range` | Correct the range in `vultr/.env.enc` of `infra-secrets`. |
| `Unable to sign in to 1Password` | Unlock the 1Password app, run the play again, and approve the prompt. |
| `Failed to import the required Python library` | Install the Ansible tools again: [Set up your laptop](laptop-setup.md). |
