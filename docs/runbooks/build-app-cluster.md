# Build an app cluster

You get a k3s cluster of 3 control servers and 3 workers for one environment, from an empty account.

**[Once](#1-once-the-firewall-group)** · **[Servers](#2-the-servers)** · **[k3s](#4-install-k3s)** · **[Checks](#5-check-the-cluster)** · **[Problems](#problems)**

To get back a lost cluster, build it again with this runbook. The local etcd snapshots are only for a broken upgrade.

In each command, replace `<env>` with `tst`, `stg` or `prd`. The cluster is `<env>-apps-vultr`. Its servers are `<env>-vm-ctl-1` to `-3` and `<env>-vm-wkr-1` to `-3`.

A new server has no public SSH. Ansible reaches it over the private network, through `stg-vm-pxy-1` for `tst` and `stg`, and through `prd-vm-pxy-1` for `prd`.

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] The proxy that reaches the new servers is up: `stg-vm-pxy-1` or `prd-vm-pxy-1`.
- [ ] You are in the root of `infra`.
- [ ] For `tst`: the old test servers in `terraform/tst-vultr` are gone. One of them has the name of a new worker.

## 1. Once: the firewall group

The group `vultr-k3s` lets in only the private network. All three environments use it. A cluster folder cannot plan before the group exists.

1. Permit `direnv`, and prepare OpenTofu.

   ```bash
   direnv allow terraform/vultr-base
   direnv exec terraform/vultr-base tofu -chdir=terraform/vultr-base init
   ```

2. Apply the shared resources.

   ```bash
   direnv exec terraform/vultr-base tofu -chdir=terraform/vultr-base apply
   ```

   **You see:** `3 to add, 0 to change, 0 to destroy` the first time. Answer `yes`.\
   **If not:** answer `no`. No present rule must change.

## 2. The servers

1. Permit `direnv`, and prepare OpenTofu.

   ```bash
   direnv allow terraform/<env>-k3s-vultr
   direnv exec terraform/<env>-k3s-vultr tofu -chdir=terraform/<env>-k3s-vultr init
   ```

2. Find the image. Copy the ID of the newest snapshot with the status `complete` and a description that starts with `img-`.

   ```bash
   direnv exec terraform/<env>-k3s-vultr vultr-cli snapshot list
   ```

3. Create the 6 servers.

   ```bash
   direnv exec terraform/<env>-k3s-vultr tofu -chdir=terraform/<env>-k3s-vultr apply -var snapshot_id=<ID>
   ```

   **You see:** `6 to add, 0 to change, 0 to destroy`. Answer `yes`.\
   **If not:** answer `no`.

## 3. Set up the base

Run the rest of the Ansible commands from `ansible/`.

```bash
cd ansible
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--base.yml -e variable_host=<env>_k3s
```

**You see:** `is online as tag:server` for each of the 6 servers.\
**If not:** correct the cause, and run the play again.

## 4. Install k3s

> [!CAUTION]
> Do not run this command when `<env>-vm-ctl-1` is a new VM in a cluster that exists: it starts a new, empty cluster.

`--forks=1` restarts one node at a time.

```bash
ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-k3s--servers.yml -e variable_host=<env>_k3s --forks=1
```

**You see:** `<env>-apps-vultr at v1.36.4+k3s1`, then the 6 nodes. The kubeconfig is in `k3s/<env>-apps-vultr/` on your laptop.

## 5. Check the cluster

Go back to the root of `infra`.

1. Show the nodes.

   ```bash
   cd ..
   kubectl --kubeconfig k3s/<env>-apps-vultr/.kubeconfig.yaml get nodes -o wide
   ```

   **You see:** 6 nodes with the status `Ready`. The 3 with `ctl` in the name have the role `control-plane`.

2. Check that the control servers accept no apps.

   ```bash
   kubectl --kubeconfig k3s/<env>-apps-vultr/.kubeconfig.yaml describe nodes <env>-vm-ctl-1 <env>-vm-ctl-2 <env>-vm-ctl-3
   ```

   **You see:** `node-role.kubernetes.io/control-plane=true:NoSchedule` for each.

> [!IMPORTANT]
> Build `tst` and `stg` first. Start `prd` only when each check passes on them.

## Problems

| You see | Do this |
| --- | --- |
| `no-private-address.invalid` | Vultr gave no private address for that server. Check that the server is in the private network, wait, and run the command again. |
| `holds the datastore` | Run the play on the whole group. A `--limit` must include `<env>-vm-ctl-1`. |
| `no results` for the firewall group in a plan | Do [part 1](#1-once-the-firewall-group). |
