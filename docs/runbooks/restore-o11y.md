# Restore monitoring

Bring back the metrics, the logs or the cluster state of the o11y cluster from its last backup.

```mermaid
flowchart TD
  q{"What is lost?"}
  q -->|"A whole VM"| vm["Replace a VM,<br/>then its disks"]
  q -->|"A metrics disk<br/>vmstorage-vm-0, 1 or 2"| m["Restore a metrics disk<br/>stops all metrics for hours"]
  q -->|"A log disk<br/>vlogs-a, b or c"| l["Restore a log disk<br/>the other stores keep working"]
  q -->|"Two VMs"| two["Reset the last node,<br/>then replace both VMs"]
  q -->|"The control plane, or all 3 VMs:<br/>kubectl fails on each node"| e["Restore etcd"]
```

**[VM](#replace-a-vm)** · **[Metrics disk](#restore-a-metrics-disk)** · **[Log disk](#restore-a-log-disk)** · **[etcd](#restore-etcd)** · **[Practise](#practise-a-restore)** · **[Backups](#backups)** · **[Problems](#problems)**

Restore only what is lost: a restore takes a disk back to its last backup. If only a backup alert fires, you need no restore: do [its steps](19-o11y-alerts.md#o11ybackupfailed).

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] You are in the root of `infra`.
- [ ] Your shell points at the o11y cluster. It does so until you close it.

```bash
export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
```

If `ops-vm-o11y-1` is the lost VM, add `--server=https://ops-vm-o11y-2:6443` to each `kubectl` command.

## Replace a VM

A lost VM loses its metrics disk and its log disk. The other two VMs keep the cluster alive. If two are lost, start at [If two VMs are lost](#if-two-vms-are-lost). If all three are lost, start at [If all three VMs are lost](#if-all-three-vms-are-lost).

Nobody has done this on this cluster yet. The commands are for `ops-vm-o11y-2`.

> [!CAUTION]
> Do step 1 before the new VM joins the cluster. A backup of an empty disk deletes the only good copy.

1. Find the disks that were on the VM. The pod names show them: `vmstorage-vm-<n>`, and `vlsingle-vlogs-<letter>`.

   ```bash
   kubectl -n o11y get pods -o wide
   ```

   Then do part 1 of the [metrics disk](#1-protect-the-backup), and of the [log disk](#restore-a-log-disk), for those disks.

2. Remove the old node from the cluster.

   ```bash
   kubectl delete node ops-vm-o11y-2
   ```

3. Find the image. Copy the ID of the newest snapshot with the status `complete` and a description that starts with `img-`.

   ```bash
   direnv exec terraform/ops-o11y-vultr vultr-cli snapshot list
   ```

4. Replace the VM.

   ```bash
   direnv exec terraform/ops-o11y-vultr tofu -chdir=terraform/ops-o11y-vultr apply -var snapshot_id=<ID> -replace='module.fleet.vultr_instance.this["ops-vm-o11y-2"]'
   ```

   **You see:** `1 to add, 0 to change, 1 to destroy`. Answer `yes`.\
   **If not:** answer `no`. No other VM must change.

5. Remove the old host key from your laptop, then go to `ansible/`.

   ```bash
   ssh-keygen -R ops-vm-o11y-2
   cd ansible
   ```

6. Set up the VM, then join it to the tailnet.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--base.yml -e variable_host=ops-vm-o11y-2
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-tailscale--1b-server-join.yml -e variable_host=ops-vm-o11y-2
   ```

7. Join it to the cluster. **If the new VM is `ops-vm-o11y-1`, add `-e k3s_init_host=ops-vm-o11y-2`.** Without it, the play starts a new, empty cluster.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-k3s--servers.yml -e variable_host=ops_o11y_vultr --forks=1
   ```

8. Serve the [monitoring pages](set-up-vultr-host.md#monitoring-pages) from the new VM, and approve it.
9. All hosts send their data to the private address of one VM: the field `vlagent_host` of the 1Password item `ops-vultr-private-network`. If that was the lost VM, put the new address in the field. Then run `play-vultr--fluent-bit.yml` on [all hosts](../guides/ansible.md#vultr-plays).
10. Go back to the root of `infra`. Restore each lost disk, from part 2.

### If two VMs are lost

The last node cannot work alone, so `kubectl` fails. First make it a cluster of one node, then add two new VMs. The cluster keeps its state, so you need no snapshot. Replace `<last node>` in each command.

1. Read the private address of the last node. Step 3 needs it as `<address>`.

   ```bash
   ssh freecodecamp@<last node> systemctl cat k3s | grep node-ip
   ```

2. Stop K3s. Then remove the setting that makes this node join another one.

   ```bash
   ssh freecodecamp@<last node> sudo k3s-killall.sh
   ssh freecodecamp@<last node> "sudo sed -i '/^server:/d' /etc/rancher/k3s/config.yaml"
   ```

3. Make it a cluster of one node.

   ```bash
   ssh freecodecamp@<last node> sudo k3s server --cluster-reset --node-ip=<address> --advertise-address=<address>
   ```

   **You see:** `Managed etcd cluster membership has been reset, restart without --cluster-reset flag now.`\
   **If not:** stop, and do not replace a VM.

4. Start K3s, and check the node.

   ```bash
   ssh freecodecamp@<last node> sudo systemctl start k3s
   kubectl --server=https://<last node>:6443 get nodes
   ```

   **You see:** the last node, with the status `Ready`.

5. For each of the two lost VMs, do steps 1 to 6 of [Replace a VM](#replace-a-vm). Start each one in the root of `infra`, and add `--server=https://<last node>:6443` to each `kubectl` command.
6. In `ansible/`, join both new VMs to the last node.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-k3s--servers.yml -e variable_host=ops_o11y_vultr -e k3s_init_host=<last node> --forks=1
   ```

7. Do steps 8 to 10 of [Replace a VM](#replace-a-vm).

## Restore a metrics disk

The commands are for `vmstorage-vm-0`. For another disk, change that number in each command.

Each sample is on two of the three disks, so the metrics still work after you lose one. Do parts 1 and 2 now. You can do part 3 later, at a quiet time.

### 1. Protect the backup

> [!CAUTION]
> A backup of an empty disk deletes the only good copy. Do this part before you replace the disk.

1. Stop the backup of the disk.

   ```bash
   kubectl -n o11y patch cronjob vmbackup-vmstorage-vm-0 --type merge -p '{"spec":{"suspend":true}}'
   ```

2. Stop Argo CD, so that it does not undo the next steps.

   ```bash
   kubectl -n argocd patch application root --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
   kubectl -n argocd patch application victoria-metrics --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
   ```

3. Delete each job whose name starts with `vmbackup-vmstorage-vm-0`. A job that waits can run on the empty disk, and a finished job can hold the old disk.

   ```bash
   kubectl -n o11y get jobs
   kubectl -n o11y delete job <job name>
   ```

### 2. Replace the disk

> [!IMPORTANT]
> Stop here. You cannot undo the next step. Check that the disk is really lost, and that its number is correct in each command.

1. Delete the disk, then its pod.

   ```bash
   kubectl -n o11y delete pvc vmstorage-db-vmstorage-vm-0 --wait=false
   kubectl -n o11y delete pod vmstorage-vm-0
   ```

   **If the pod delete does not end:** the VM is dead. Press Ctrl+C, and add `--force --grace-period=0`.

2. Wait for the new disk. Repeat this until you see it.

   ```bash
   kubectl -n o11y get pvc vmstorage-db-vmstorage-vm-0
   ```

   **You see:** `Bound`, with an `AGE` of a few minutes. `Terminating` is the old disk.

**To do part 3 later,** start Argo CD again with [part 4, step 4](#4-check-then-start-the-backup), and leave the backup stopped. `O11yBackupStale` then fires, to remind you. The restore removes the samples that this disk takes until then.

### 3. Restore

> [!WARNING]
> All metrics, metric alerts and dashboards stop until the end of this part. It can take hours, and some new samples can be lost. Tell the team first. Sentry will report a missed Watchdog check-in.

1. If you started Argo CD again, stop it: part 1, step 2.
2. Stop the three metrics stores.

   ```bash
   kubectl -n o11y patch vmcluster vm --type merge -p '{"spec":{"paused":true}}'
   kubectl -n o11y scale statefulset vmstorage-vm --replicas=0
   kubectl -n o11y wait --for=delete pod -l app.kubernetes.io/name=vmstorage --timeout=5m
   ```

3. Start the restore, and watch it.

   ```bash
   kubectl -n o11y apply -l restore-disk=vmstorage-vm-0 -f k3s/ops-o11y-vultr/tools/restore.yaml
   kubectl -n o11y get job -l restore-disk=vmstorage-vm-0 -w
   ```

   **You see:** `Complete`. Press Ctrl+C.\
   **If not:** `Failed` means that it stopped. Read `kubectl -n o11y logs job/restore-vmstorage-vm-0`, then go to [Problems](#problems).

4. Delete the restore job, then start the stores again.

   ```bash
   kubectl -n o11y delete job -l restore-disk
   kubectl -n o11y patch vmcluster vm --type merge -p '{"spec":{"paused":false}}'
   kubectl -n o11y scale statefulset vmstorage-vm --replicas=3
   ```

### 4. Check, then start the backup

> [!IMPORTANT]
> Stop here. The next backup replaces the good copy with what is on the disk now. Start it only when the data is back.

1. Count the rows on the disk.

   ```bash
   kubectl get --raw /api/v1/namespaces/o11y/pods/vmstorage-vm-0:8482/proxy/metrics | grep '^vm_rows{'
   ```

   **You see:** counts far above 0.

2. Open Grafana, and look at a metric from before the loss.
3. Start the backup again. Argo CD does not do this for you.

   ```bash
   kubectl -n o11y patch cronjob vmbackup-vmstorage-vm-0 --type merge -p '{"spec":{"suspend":false}}'
   ```

4. Start Argo CD again. `root` starts the other applications.

   ```bash
   kubectl -n argocd patch application root --type merge -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
   ```

## Restore a log disk

Each of the three stores has all the logs, so the other two keep working. There is one backup, of `vlogs-a`, and it can restore each store.

The commands are for `vlogs-a`. For another store, change the letter in each command, and leave out the two steps for `vlogs-backup`.

> [!CAUTION]
> For `vlogs-a`, do part 1 before you replace the disk. A backup of an empty disk damages the only copy.

**Part 1. Protect the backup**

1. Stop the backup. Then delete each job whose name starts with `vlogs-backup`.

   ```bash
   kubectl -n o11y patch cronjob vlogs-backup --type merge -p '{"spec":{"suspend":true}}'
   kubectl -n o11y get jobs
   kubectl -n o11y delete job <job name>
   ```

2. Stop Argo CD, so that it does not undo the next steps.

   ```bash
   kubectl -n argocd patch application root --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
   kubectl -n argocd patch application victoria-logs --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
   ```

**Part 2. Replace the disk.** You cannot undo this. Check that the disk is really lost, and that the letter is correct.

1. Delete the disk, then its pod.

   ```bash
   kubectl -n o11y delete pvc vlsingle-vlogs-a --wait=false
   kubectl -n o11y delete pod -l app.kubernetes.io/instance=vlogs-a
   ```

   **If the pod delete does not end:** the VM is dead. Press Ctrl+C, and add `--force --grace-period=0`.

2. Wait for the new disk, for about 1 minute. Repeat this until you see it.

   ```bash
   kubectl -n o11y get pvc vlsingle-vlogs-a
   ```

   **You see:** `Bound`, with an `AGE` of a few minutes. `Terminating` is the old disk.

**Part 3. Restore**

1. Stop the store.

   ```bash
   kubectl -n o11y patch vlsingle vlogs-a --type merge -p '{"spec":{"paused":true}}'
   kubectl -n o11y scale deployment vlsingle-vlogs-a --replicas=0
   kubectl -n o11y wait --for=delete pod -l app.kubernetes.io/instance=vlogs-a --timeout=5m
   ```

2. Start the restore, and watch it. It removes the logs that this store took after the backup.

   ```bash
   kubectl -n o11y apply -l restore-disk=vlogs-a -f k3s/ops-o11y-vultr/tools/restore.yaml
   kubectl -n o11y get job -l restore-disk=vlogs-a -w
   ```

   **You see:** `Complete`. Press Ctrl+C.\
   **If not:** `Failed` means that it stopped. Read `kubectl -n o11y logs job/restore-vlogs-a`, then go to [Problems](#problems).

3. Delete the restore job, then start the store again. It gets its pod back without a `scale` command.

   ```bash
   kubectl -n o11y delete job -l restore-disk
   kubectl -n o11y patch vlsingle vlogs-a --type merge -p '{"spec":{"paused":false}}'
   ```

**Part 4. Check, then start the backup**

1. In Grafana, open **Explore** with the datasource `VictoriaLogs vlogs-a`. Look for logs from before the loss. **Do not continue without them:** the next backup replaces the good copy with what is on the disk now.
2. Start the backup again. Argo CD does not do this for you.

   ```bash
   kubectl -n o11y patch cronjob vlogs-backup --type merge -p '{"spec":{"suspend":false}}'
   ```

3. Start Argo CD again. `root` starts the other applications.

   ```bash
   kubectl -n argocd patch application root --type merge -p '{"spec":{"syncPolicy":{"automated":{"prune":true,"selfHeal":true}}}}'
   ```

## Restore etcd

etcd holds the state of the cluster. Restore it only when the control plane is lost, or its data is bad. The metrics and logs on the disks stay. If the VMs are lost too, start at [If all three VMs are lost](#if-all-three-vms-are-lost).

Nobody has done this on this cluster yet. The steps come from the [K3s documentation](https://docs.k3s.io/cli/etcd-snapshot#restoring-snapshots).

1. List the snapshots. Write down the file name of the newest good one. It starts with `etcd-snapshot-`.

   ```bash
   kubectl get etcdsnapshotfile
   ```

   **If the cluster does not answer:** open the R2 bucket `ops-o11y-etcd` in the Cloudflare dashboard.

2. Read the private address of the first node. Step 4 needs it as `<address>`.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 systemctl cat k3s | grep node-ip
   ```

> [!CAUTION]
> Stop here. The next step takes the whole cluster down, and it goes back to the time of the snapshot. Close each `kubectl` that watches the cluster.

3. Stop K3s and its pods on the three nodes.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo k3s-killall.sh
   ssh freecodecamp@ops-vm-o11y-2 sudo k3s-killall.sh
   ssh freecodecamp@ops-vm-o11y-3 sudo k3s-killall.sh
   ```

4. Restore the snapshot on the first node. Give the file name only, not a path. K3s gets the file from R2.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo k3s server --cluster-reset --cluster-reset-restore-path=<file name> --node-ip=<address> --advertise-address=<address>
   ```

   **You see:** `Managed etcd cluster membership has been reset, restart without --cluster-reset flag now.`\
   **If not:** go to [Problems](#problems). Do not touch the other two nodes.

5. Start K3s on the first node.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo systemctl start k3s
   ```

6. On the second node, move the old data away, then start K3s.

   ```bash
   ssh freecodecamp@ops-vm-o11y-2 sudo mv /var/lib/rancher/k3s/server/db /var/lib/rancher/k3s/server/db.bak
   ssh freecodecamp@ops-vm-o11y-2 sudo systemctl start k3s
   ```

7. When `kubectl get nodes` shows that node as `Ready`, do the same on the third node.

   ```bash
   ssh freecodecamp@ops-vm-o11y-3 sudo mv /var/lib/rancher/k3s/server/db /var/lib/rancher/k3s/server/db.bak
   ssh freecodecamp@ops-vm-o11y-3 sudo systemctl start k3s
   ```

8. Check the applications. Each must become `Synced` and `Healthy`.

   ```bash
   kubectl -n argocd get applications
   ```

### If all three VMs are lost

You need the [server token](#backups) of the old cluster. Without it, K3s cannot read the snapshot.

> [!CAUTION]
> Do step 7 immediately after step 6, and do not do step 6 between 06:45 and 09:00 UTC. The new disks are empty, and a backup of an empty disk deletes the only good copy.

1. Make the three new VMs. For each one, do steps 3 to 6 of [Replace a VM](#replace-a-vm). Start each one in the root of `infra`.
2. In `ansible/`, install K3s on the first VM. This starts an empty cluster, and writes the R2 settings to the VM. Then go back to the root of `infra`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-k3s--servers.yml -e variable_host=ops_o11y_vultr --limit ops-vm-o11y-1
   cd ..
   ```

3. Stop K3s, and move the empty cluster away.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo k3s-killall.sh
   ssh freecodecamp@ops-vm-o11y-1 sudo mv /var/lib/rancher/k3s/server /var/lib/rancher/k3s/server.empty
   ```

4. Copy the old token to the clipboard. Then send it to a file on the VM. The command does not show it.

   ```bash
   pbpaste | ssh freecodecamp@ops-vm-o11y-1 sudo tee /root/k3s-token > /dev/null
   ```

5. Do steps 1 and 2 of [Restore etcd](#restore-etcd). Use a snapshot from before the loss. Then restore it.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo k3s server --cluster-reset --cluster-reset-restore-path=<file name> --token-file=/root/k3s-token --node-ip=<address> --advertise-address=<address>
   ```

   **You see:** `Managed etcd cluster membership has been reset, restart without --cluster-reset flag now.`\
   **If not:** go to [Problems](#problems).

6. Start K3s, and delete the token file. Then [get the cluster file](../guides/laptop-setup.md#get-the-cluster-files) again.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sudo systemctl start k3s
   ssh freecodecamp@ops-vm-o11y-1 sudo rm /root/k3s-token
   ```

7. Stop the backups: do part 1 of the [metrics disk](#1-protect-the-backup) for the three disks, and part 1 of the [log disk](#restore-a-log-disk).
8. Remove what the cluster knows of the old VMs. If you do not, it refuses the new VMs, because they have the same names.

   ```bash
   kubectl -n kube-system delete secret ops-vm-o11y-1.node-password.k3s
   kubectl delete node ops-vm-o11y-2 ops-vm-o11y-3
   ssh freecodecamp@ops-vm-o11y-1 sudo systemctl restart k3s
   ```

9. Go to `ansible/`, and add the other two VMs: do steps 7 to 10 of [Replace a VM](#replace-a-vm). Do not add `k3s_init_host`.

## Practise a restore

This restores the last backup to new disks and new pods. It does not touch the running data. Each o11y node needs free disk space for one copy of the data.

1. Start it, and watch the two pods.

   ```bash
   kubectl -n o11y apply -f k3s/ops-o11y-vultr/tools/restore-drill.yaml
   kubectl -n o11y get pod restore-drill-metrics restore-drill-logs -w
   ```

   **You see:** `Running` for each pod, after the restore. Press Ctrl+C.\
   **If not:** `Init:Error` means that the restore failed. Go to [Problems](#problems).

2. Count the rows of the metrics, then of the logs.

   ```bash
   kubectl get --raw /api/v1/namespaces/o11y/pods/restore-drill-metrics:8482/proxy/metrics | grep '^vm_rows{'
   kubectl get --raw /api/v1/namespaces/o11y/pods/restore-drill-logs:9428/proxy/metrics | grep '^vl_storage_rows'
   ```

   **You see:** counts far above 0. The metrics count is near that of the running `vmstorage-vm-0`.

3. Delete the practice pods and their disks.

   ```bash
   kubectl -n o11y delete -f k3s/ops-o11y-vultr/tools/restore-drill.yaml
   ```

## Backups

All times are UTC. The first three rows are in the R2 bucket `ops-o11y-backups`, and etcd is in `ops-o11y-etcd`.

| Data | When | Where | Kept |
| --- | --- | --- | --- |
| Metrics, one job for each disk | Each night, 07:00, 07:15 and 07:30 | `vmstorage/vmstorage-vm-<n>/` | The last night |
| Metrics, weekly copy | Sunday, in the same jobs | `vmstorage-weekly/<year>-W<week>/vmstorage-vm-<n>/` | 35 days, by an R2 rule |
| Logs of `vlogs-a` | Each night, 07:45 | `vlogs/<day>/` | 15 days |
| etcd, from each node | Every 6 hours | The bucket `ops-o11y-etcd` | 20 on the node, 60 in R2 |

- **The server token** opens the etcd snapshots. It is in the file `/var/lib/rancher/k3s/server/token` on each node. Keep a copy in 1Password.
- **The R2 rule** for the weekly copies is a lifecycle rule in Cloudflare, not in git. Its prefix is `vmstorage-weekly/`. Do not make a rule for `vmstorage/`: it would delete the good copy.
- **To start a backup now:** `kubectl -n o11y create job --from=cronjob/vlogs-backup vlogs-backup-manual`. If you see `AlreadyExists`, run `kubectl -n o11y delete job vlogs-backup-manual` first.
- **To restore an older week of metrics,** change `-src` of that disk in `k3s/ops-o11y-vultr/tools/restore.yaml` to `s3://ops-o11y-backups/vmstorage-weekly/<year>-W<week>/vmstorage-vm-<n>`. Do this before you start the restore, and do not commit it.

## Problems

| You see | Cause | Do this |
| --- | --- | --- |
| `CreateContainerConfigError` | The R2 key is not in the cluster. | Read the error: `kubectl -n o11y describe externalsecret o11y-r2-backups` |
| `403` or `AccessDenied` | The R2 key cannot use the bucket. | Correct the key in the Cloudflare dashboard. |
| `vmrestore` says that the backup is not complete | The last backup stopped halfway. | Restore the last weekly copy. Or add `-skipBackupCompleteCheck` to the job: the data can then have gaps. |
| `no partitions to back up` | `vlogs-a` has no logs. | Go to [LogStoreStale](19-o11y-alerts.md#logstorestale). |
| `CopyObject` or `501 NotImplemented`, on a Sunday | R2 refused the weekly copy. | Check that the Sunday line in `vmbackup.yaml` has `-s3SkipTaggingDirective`. If it does, remove `-origin` from that line. The copy is then a full upload. |
| K3s does not start after an etcd restore | The token is not the token of the snapshot. | Restore again with the old token in `--token-file`: [steps 3 to 6](#if-all-three-vms-are-lost). |
