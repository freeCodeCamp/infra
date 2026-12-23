# Alerts

Find the alert by its name, do the steps in order, and stop when it clears.

To silence, test or change an alert, use [Alerting](../guides/alerting.md).

## Find your alert

| Public sites | Hosts | Logs and metrics from hosts | The o11y cluster |
| --- | --- | --- | --- |
| [ProbeFailed](#probefailed) | [HostDown](#hostdown) | [VultrMetricsPushDown](#vultrmetricspushdown) | [Watchdog](#watchdog) |
| [NginxHigh5xxRate](#nginxhigh5xxrate) | [NginxVmDown](#nginxvmdown) | [FluentBitDroppedRecords](#fluentbitdroppedrecords) | [TargetDown](#targetdown) |
| [NginxGatewayErrors](#nginxgatewayerrors) | [DiskSpaceLow](#diskspacelow) | [FluentBitBufferBacklog](#fluentbitbufferbacklog) | [O11yPodRestarting](#o11ypodrestarting) |
| [NginxUpstreamDown](#nginxupstreamdown) | [MemoryHigh](#memoryhigh) | [VlagentDroppedData](#vlagentdroppeddata) | [ArgoCDAppUnhealthy](#argocdappunhealthy) |
| | [HousekeepingStale](#housekeepingstale) | [LogStoreDown](#logstoredown) | [VmalertExecutionErrors](#vmalertexecutionerrors) |
| | | [LogStoreStale](#logstorestale) | [ScrapeConfigReloadFailed](#scrapeconfigreloadfailed) |
| | | | [O11yBackupFailed](#o11ybackupfailed) |
| | | | [O11yBackupStale](#o11ybackupstale) |
| | | | [EtcdSnapshotMissing](#etcdsnapshotmissing) |

> [!IMPORTANT]
> If `VultrMetricsPushDown` fires, fix it first. While it fires, the host, NGINX and Fluent Bit alerts are muted, so a real fault can be hidden.

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] You are in the root of `infra`.

Text in `<...>` is a label of the alert, such as `<instance>` or `<pod>`. If the card does not show it, open the alert in [Alertmanager](../guides/alerting.md#open-the-uis).

The `export` line in a section points your shell at the o11y cluster until you close the shell.

### Reach a fleet VM

The steps use `ssh freecodecamp@<instance>`. If the VM is not on the tailnet, go through the Swarm manager.

1. Get the private address of the VM.

   ```bash
   ssh freecodecamp@ops-vm-swarm-mgr-1 docker node inspect -f '{{.Status.Addr}}' <instance>
   ```

   A `pxy` VM is not in the Swarm. Get its address from `ansible/`:

   ```bash
   ansible-inventory -i inventory/vultr.yml --host <instance>
   ```

   The address is `vultr_internal_ip`.

2. Use this form in each step.

   ```bash
   ssh -J freecodecamp@ops-vm-swarm-mgr-1 freecodecamp@<address>
   ```

If the manager does not answer, go to [Rebuild the Swarm manager](rebuild-swarm-manager.md).

### Read the logs

Open `http://ops-vm-o11y-1:30427/select/vmui`. Sign in as `ops`, with the password from the 1Password item `o11y-vmauth-logs-reader`. If that node is down, use `ops-vm-o11y-2` or `ops-vm-o11y-3`.

## Public sites

### ProbeFailed

**Critical.** A public URL did not answer with a 2xx status for 3 minutes. `<instance>` is the URL.

1. Check that the failure is real.

   ```bash
   curl -sSL -o /dev/null -w '%{http_code}\n' <instance>
   ```

   **You see:** `200` when the site works.

2. If the status is `502`, `503` or `504`, go to [NginxGatewayErrors](#nginxgatewayerrors).
3. If the failure started with a release, [roll back the release](release.md#rollback).
4. If there is no answer, look for [NginxVmDown](#nginxvmdown) on the NGINX VMs.

**Still firing, but the site works for you?** The probe runs in the o11y cluster. If many sites fail at the same time, check that the cluster can reach the internet.

### NginxHigh5xxRate

**Critical.** More than 5% of the requests to one site return a 5xx status, for 5 minutes. `<server_name>` is the site.

1. Find the upstream that fails. Run this query in the [logs](#read-the-logs):

   ```text
   _time:15m _stream:{level=~"error|crit|alert|emerg"} upstream
   ```

2. Find the service from the port of the upstream, in the table of [NginxUpstreamDown](#nginxupstreamdown).
3. If the errors started with a release, [roll back the release](release.md#rollback). If they started with a changed secret, use the **Rollback** part of the [deploy page](../README.md#i-want-to-do-a-task) of that service.
4. If nothing changed, read the service logs.

   ```bash
   docker --context vultr service logs --since 15m <service>
   ```

**Still firing?** If the log has no upstream errors, the application itself returns the 5xx. The cause is in the service logs.

### NginxGatewayErrors

**Critical.** One site returned 5 or more responses with the status 502, 503 or 504 in 5 minutes. No upstream of the site answered. A normal release does not cause this.

1. See which NGINX VMs return the errors. Run this query in the [logs](#read-the-logs):

   ```text
   _time:15m env:<env> server_name:"<server_name>" status:~"^50[234]$" | stats by (host, status) count()
   ```

2. Do the steps of [NginxUpstreamDown](#nginxupstreamdown) for that site.

**Still firing?** If only one NGINX VM returns the errors, do the steps of [NginxVmDown](#nginxvmdown) on it.

### NginxUpstreamDown

**Warning.** An NGINX VM cannot connect to one upstream, in 4 or more of the last 5 minutes. A task stopped and did not start again. `<up>` is the address and port.

1. Find the service from the port in `<up>`.

   | Port | Service, with `stg-` or `prd-` in front |
   | --- | --- |
   | 2345, 2346 | API: `api_svc-api-alpha`, `api_svc-api-bravo` |
   | 4001 to 4008 | News |
   | 4010, 4011 | Socrates |
   | 5001 to 5012 | Clients, one port for each language |

2. Get the exact name of the service, then read why its task stopped.

   ```bash
   docker --context vultr service ls
   docker --context vultr service ps --no-trunc <service>
   ```

3. If the last release is the cause, [roll it back](release.md#rollback). If not, restart the service.

   ```bash
   docker --context vultr service update --force <service>
   ```

**Still firing?** If the tasks stay `Rejected`, go to [Fix a host](fix-host.md). To see each error, run this query in the [logs](#read-the-logs):

```text
_time:15m _stream:{level=~"error|crit|alert|emerg",host="<host>"} "connect() failed (111" "<up>"
```

## Hosts

### HostDown

**Critical.** A Vultr host sent no metrics for about 5 minutes. The host is down, or its metrics sender stopped.

NGINX VMs have their own alert, [NginxVmDown](#nginxvmdown). A lost o11y node shows as [TargetDown](#targetdown).

1. Connect to the host.

   ```bash
   ssh freecodecamp@<instance> uptime
   ```

   **If not:** try the way [through the manager](#reach-a-fleet-vm). If that fails too, restart the VM in the Vultr console.

2. Restart the two services that send the metrics.

   ```bash
   ssh freecodecamp@<instance> sudo systemctl restart node_exporter fluent-bit
   ```

**Still firing?** Look for a refused token. If this shows a `401`, [install the sender token again](rotate-credentials.md#fluent-bit-sender-token).

```bash
ssh freecodecamp@<instance> 'sudo journalctl -u fluent-bit --since -30min --no-pager --grep "HTTP status=401"'
```

If you destroyed the VM on purpose, the alert ends 1 day later. [Silence](../guides/alerting.md#silence-an-alert) that `instance`. A `tst` VM sends no alert to Chat.

### NginxVmDown

**Critical.** An NGINX VM sent no metrics for about 4 minutes, or NGINX is not active for 2 minutes.

1. Test the NGINX configuration.

   ```bash
   ssh freecodecamp@<instance> sudo nginx -t
   ```

   **You see:** `test is successful`.\
   **If not:** go to step 3.

2. Restart NGINX.

   ```bash
   ssh freecodecamp@<instance> sudo systemctl restart nginx
   ```

3. If the VM does not answer or NGINX does not start, [take the VM out of traffic](https://github.com/freeCodeCamp/terraform-cloudflare/blob/main/cf-origin-records/README.md#a-vultr-nginx-vm-must-get-no-traffic) (private repo).
4. Repair the VM, or [replace it](set-up-vultr-host.md). Then put it back in traffic.

**Still firing, but NGINX works?** The metrics do not arrive. Do step 2 of [HostDown](#hostdown).

### DiskSpaceLow

**Warning.** The root disk of a host is more than 80% full for 15 minutes.

Do not run `docker image prune` or `docker system prune`. They break image pulls that run at the same time ([moby#53321](https://github.com/moby/moby/issues/53321)).

1. Find the large directories.

   ```bash
   ssh freecodecamp@<instance> 'sudo du -xh --max-depth=2 / 2>/dev/null | sort -h | tail -15'
   ```

2. If the host runs Docker, list its images.

   ```bash
   ssh freecodecamp@<instance> docker image ls
   ```

3. Remove each old image by its ID, not its tag. Docker refuses an image that a container uses.

   ```bash
   ssh freecodecamp@<instance> docker image rm <id>
   ```

**Still firing?** Give the VM a larger disk.

### MemoryHigh

**Warning.** A host uses more than 90% of its memory for 15 minutes.

1. Find the processes that use the most memory.

   ```bash
   ssh freecodecamp@<instance> 'ps -eo pid,rss,comm --sort=-rss | head'
   ```

2. Restart the service that uses too much.

**Still firing?** If the use is normal for that host, give the VM more memory.

### HousekeepingStale

**Warning.** A host got no package updates for more than 8 days. It missed two housekeeping runs, which are on Wednesday and Saturday.

1. List the last runs.

   ```bash
   gh run list -R freeCodeCamp/infra -w ansible--housekeeping.yml -L 5
   ```

2. If a run failed, read why, and correct the cause.

   ```bash
   gh run view <run id> -R freeCodeCamp/infra --log-failed
   ```

3. If no run started, read the log of the service that starts them.

   ```bash
   docker --context vultr service logs --since 96h oncall_svc-dispatch-housekeeping
   ```

**Still firing?** It clears after the next good run. To run it now, use the command below. It updates and reboots staging and production hosts, one at a time in each group.

```bash
gh workflow run ansible--housekeeping.yml -R freeCodeCamp/infra -f window_check=false
```

## Logs and metrics from hosts

Each Vultr host sends its logs and metrics with Fluent Bit. They go through `vmauth` to the o11y cluster. [Data flows](../architecture/data-flows.md#logs-and-metrics) has the diagram.

### VultrMetricsPushDown

**Critical.** No Vultr host sends metrics. The receiver in the o11y cluster is down, or it refuses all hosts. Fluent Bit keeps up to 256 MB of metrics on each host and sends them later.

1. Check the nodes.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl get nodes
   ```

   **You see:** three nodes, each `Ready`.\
   **If not:** connect to that node with `ssh`. If it does not answer, restart the VM in the Vultr console. If the VM is lost, [replace it](restore-o11y.md#replace-a-vm).

2. Check the receiver, `vmauth`, and then `vmagent` behind it.

   ```bash
   kubectl -n o11y get pods -l o11y.freecodecamp.org/component=vmauth
   kubectl -n o11y get pods -l app.kubernetes.io/name=vmagent
   ```

   **If a pod is not `Running`:** read its events with `kubectl -n o11y describe pod <pod>`.

3. Read the send errors on one host, such as `prd-vm-api-1`.

   ```bash
   ssh freecodecamp@prd-vm-api-1 'sudo journalctl -u fluent-bit --since -30min --no-pager -n 20 --grep prometheus_remote_write'
   ```

4. If you see `HTTP status=401`, [install the sender token again](rotate-credentials.md#fluent-bit-sender-token).

**Still firing?** All hosts send to one o11y node. Its address is the field `vlagent_host` of the 1Password item `ops-vultr-private-network`. Compare it with `INTERNAL-IP` in `kubectl get nodes -o wide`. The Service `vmauth-o11y` must show `8427:30427/TCP`:

```bash
kubectl -n o11y get svc vmauth-o11y
```

### FluentBitDroppedRecords

**Warning.** Fluent Bit on a host dropped logs or metrics in the last 15 minutes. In `<name>`, `http` means logs and `prometheus_remote_write` means metrics.

1. Find the cause.

   ```bash
   ssh freecodecamp@<instance> 'sudo journalctl -u fluent-bit --since -30min --no-pager --grep "HTTP status=|will not be retried"'
   ```

2. Do the action for what you see.

   | You see | Do this |
   | --- | --- |
   | `HTTP status=401` | [Install the sender token again](rotate-credentials.md#fluent-bit-sender-token). |
   | Another 4xx status, then `will not be retried` | The receiver refused the data. Read its log with step 3. |
   | No `will not be retried` | The buffer is full, and the oldest data is lost. Go to [FluentBitBufferBacklog](#fluentbitbufferbacklog). |

3. Read the log of the log agent.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs -l o11y.freecodecamp.org/component=vlagent --tail=100
   ```

**Still firing?** It stays on for 15 minutes after the last drop. Refused data stays on the host in `/var/lib/fluent-bit/storage/rejected`, up to 256 MB. Fluent Bit does not send it again.

### FluentBitBufferBacklog

**Warning.** Fluent Bit on a host cannot send as fast as it reads. Half of a buffer is full for 15 minutes. A full buffer loses data.

1. Check the receivers.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y get pods -l 'o11y.freecodecamp.org/component in (vlagent,vmauth)' -o wide
   ```

   **If a pod is not ready:** read its events with `kubectl -n o11y describe pod <pod>`. The buffer empties when the pod works again.

2. If the pods are ready, find the send error on the host.

   ```bash
   ssh freecodecamp@<instance> sudo journalctl -u fluent-bit --since -30min --no-pager -n 50
   ```

3. Do the action for what you see.

   | You see | Do this |
   | --- | --- |
   | A connection error | The private network or an o11y node has a fault. Check the nodes with `kubectl get nodes`. |
   | `HTTP status=401` | [Install the sender token again](rotate-credentials.md#fluent-bit-sender-token). |
   | `HTTP status=429` | Too many hosts send at once. This is normal for a short time after an outage. Wait. |
   | A 5xx status | Read the `vmauth` log: `kubectl -n o11y logs -l o11y.freecodecamp.org/component=vmauth --tail=100` |

**Still firing with 429?** In Grafana, open **VictoriaMetrics - vmauth** and read **Concurrent limit reached**. Then raise `max_concurrent_requests` of `fluent-bit-sender` in `k3s/ops-o11y-vultr/cluster/victoria-logs/vmauth.yaml`, in a PR.

### VlagentDroppedData

**Warning.** The log agent dropped logs for one log store in the last 15 minutes. The other two stores still have them.

1. Find the store. The label `url` or `name` starts with its number: `1` is `vlogs-a`, `2` is `vlogs-b`, `3` is `vlogs-c`.
2. Read why.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs <pod> --tail=100
   ```

3. If the buffer is full, the store was down for a long time. Do the steps of [LogStoreDown](#logstoredown) or [LogStoreStale](#logstorestale).
4. If the store refused the data with status 400 or 404, read the log of the store.

   ```bash
   kubectl -n o11y logs deploy/vlsingle-<store> --tail=100
   ```

**Still firing?** It stays on for 15 minutes after the last drop. To read the lost period, choose one of the other two stores as the datasource in Grafana.

### LogStoreDown

**Warning.** One of the three log stores is down for 5 minutes. No logs are lost while another store runs. `<job>` names the store.

1. Find the pod and its node. Then read its events and its log.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y get pods -l o11y.freecodecamp.org/component=vlogs -o wide
   kubectl -n o11y describe pod <pod>
   kubectl -n o11y logs <pod> --tail=100
   ```

2. If the node does not answer `ssh`, restart the VM in the Vultr console. If its disk is full, go to [DiskSpaceLow](#diskspacelow).
3. If the disk or its data is lost, go to [Restore monitoring](restore-o11y.md).

**Still firing?** The log agent keeps 3 GiB for each store that is down. After that, it drops the oldest logs for that store. A store that comes back is behind until the agent has sent them, so a log alert can miss events.

### LogStoreStale

**Warning.** A log store runs, but it took no new logs for 10 minutes. Some log searches and log alerts miss recent events. `<job>` names the store.

1. Look for send errors in the log agent. Then read the log of the store.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs -l o11y.freecodecamp.org/component=vlagent --tail=100
   kubectl -n o11y logs deploy/<job> --tail=100
   ```

2. If the disk is full or read-only, go to [DiskSpaceLow](#diskspacelow).
3. If the store hangs, delete its pod. Kubernetes starts a new one, and the log agent sends what the store missed.

   ```bash
   kubectl -n o11y get pods -l o11y.freecodecamp.org/component=vlogs
   kubectl -n o11y delete pod <pod>
   ```

**Still firing for all three stores?** The hosts or the log agent are the cause. Go to [FluentBitBufferBacklog](#fluentbitbufferbacklog).

## The o11y cluster

### Watchdog

**Sentry reports a missed check-in.** This alert always fires, and a job reports it to Sentry every 5 minutes. A missed check-in means that alerts may not reach Google Chat.

1. Find the last failed job.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y get jobs --sort-by=.metadata.creationTimestamp
   ```

   **If the cluster does not answer:** connect to `ops-vm-o11y-1`, `-2` and `-3` with `ssh`. If a VM does not answer, restart it in the Vultr console. If the control plane is lost, go to [Restore monitoring](restore-o11y.md).

2. Read its log.

   ```bash
   kubectl -n o11y logs job/<job name>
   ```

3. Do the action for what you see.

   | You see | Do this |
   | --- | --- |
   | `Watchdog is not active` | Look for a silence on `Watchdog`. Then check vmalert and Alertmanager with step 4. |
   | `Alertmanager notifications failing` | Google Chat gets no alerts. Read the calert log with step 5. |
   | `notification metrics` | The metrics cannot be read. Check that the `vmselect` and `vmstorage` pods run: `kubectl -n o11y get pods` |
   | A `curl` error | The job cannot reach Alertmanager or Sentry. Check the DNS and the internet access of the cluster. |

4. Check vmalert and Alertmanager. Each pod must be `Running`. If one is not, read its events and its log.

   ```bash
   kubectl -n o11y get pods -l 'app.kubernetes.io/name in (vmalert,vmalertmanager)'
   ```

5. Read the logs of calert, then of Alertmanager.

   ```bash
   kubectl -n o11y logs -l app.kubernetes.io/name=calert --tail=50
   kubectl -n o11y logs -l app.kubernetes.io/name=vmalertmanager -c alertmanager --tail=50
   ```

**Sentry shows OK again?** That does not prove that Google Chat works. [Send a test alert](../guides/alerting.md#test-the-alert-path).

### TargetDown

**Warning.** A part of the o11y cluster gives no metrics for 5 minutes. `<job>` and `<instance>` name it.

1. If `<job>` is `o11y/node-exporter`, the fault is on the o11y node itself. Restart its exporter. If the VM does not answer, restart it in the Vultr console. If it is lost, [replace it](restore-o11y.md#replace-a-vm).

   ```bash
   ssh freecodecamp@<instance> sudo systemctl restart node_exporter
   ```

2. For each other job, find the pod. Then read its events and its log.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl get pods -A -o wide
   kubectl -n <namespace> describe pod <pod>
   kubectl -n <namespace> logs <pod> --tail=100
   ```

3. Delete the pod. Kubernetes starts a new one.

   ```bash
   kubectl -n <namespace> delete pod <pod>
   ```

**Still firing?** If the new pod fails in the same way, the cause is in its manifest or its node. Look for [ArgoCDAppUnhealthy](#argocdappunhealthy).

### O11yPodRestarting

**Warning.** A container of the o11y cluster restarted more than 2 times in 30 minutes. `<reason>` says why it stopped.

1. If the reason is `OOMKilled`, the container needs more memory. Raise its limit in its manifest or chart values, in a PR. The nodes have little memory to spare, so keep the three equally loaded.
2. If the reason is `Error`, read the log of the container that stopped.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs <pod> -c <container> --previous --tail=50
   ```

3. If `vmalert`, `vmagent` or `vmauth` stop with `Error`, check this kernel setting on each of the three nodes.

   ```bash
   ssh freecodecamp@ops-vm-o11y-1 sysctl kernel.apparmor_restrict_unprivileged_unconfined
   ```

   **You see:** `= 0`.\
   **If not:** [run the k3s play](../guides/ansible.md#k3s-plays).

**Still firing?** The count looks back 30 minutes, so the alert ends some time after the last restart.

### ArgoCDAppUnhealthy

**Warning.** An Argo CD application does not match git, or does not work, for 15 minutes. `<name>` names it. During a [restore](restore-o11y.md), this is normal.

1. Read the status, then the cause.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n argocd get applications
   kubectl -n argocd describe application <name>
   ```

2. Do the action for what you see.

   | You see | Do this |
   | --- | --- |
   | `OutOfSync` | The sync failed. Correct the manifest or chart value in git. Argo CD applies the fix. |
   | `Unknown` | Argo CD cannot compare. Check that it can reach GitHub and the Helm repositories. |
   | `Synced`, but not `Healthy` | A resource does not work. Read the events and the log of its pod. |

**Still firing?** Open the application in the [Argo CD UI](../guides/alerting.md#open-the-uis). It shows the resource that fails.

### VmalertExecutionErrors

**Warning.** Some alert rules cannot run, so their alerts cannot fire. `<job>` is `vmalert-vm` for metric rules and `vmalert-vlogs` for log rules.

1. Find the error.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs <pod> -c vmalert --tail=100
   ```

2. If a rule expression is wrong, correct it in git. Argo CD applies the fix.
3. If the rule is correct, check that its data source runs: a `vlsingle` pod for log rules, the `vmselect` and `vmstorage` pods for metric rules.

   ```bash
   kubectl -n o11y get pods
   ```

**Still firing?** It can fire once when a log store goes down. Look for [LogStoreDown](#logstoredown).

### ScrapeConfigReloadFailed

**Warning.** The metrics agent cannot load its new configuration for 5 minutes. It continues with the old one.

1. Find the error.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y logs <pod> -c vmagent --tail=100
   ```

2. Correct the scrape resource or the chart value in git. Argo CD applies the fix.

### O11yBackupFailed

**Warning.** A nightly backup started more than 3 hours ago and did not succeed. `<cronjob>` names it.

> [!CAUTION]
> If a disk or a VM of the o11y cluster was lost, do not start a backup. A backup of an empty disk deletes the good copy. Go to [Restore monitoring](restore-o11y.md).

1. Find the last job of that backup, and read its log.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y get jobs --sort-by=.metadata.creationTimestamp
   kubectl -n o11y logs job/<job name>
   ```

2. Find the error in [Problems](restore-o11y.md#problems), and correct it.
3. Start the backup again. The first command removes the job of an earlier try.

   ```bash
   kubectl -n o11y delete job <cronjob>-manual --ignore-not-found
   kubectl -n o11y create job --from=cronjob/<cronjob> <cronjob>-manual
   ```

**Still firing?** It clears when a backup succeeds or when the next run starts. It fires again 3 hours after each failed run.

### O11yBackupStale

**Warning.** A nightly backup did not succeed for 36 hours. `<cronjob>` names it.

1. Check whether somebody stopped the backup for a restore.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y get cronjobs
   ```

   **If `SUSPEND` is `True`:** a restore is not complete. Do not start the backup. Go to [Restore monitoring](restore-o11y.md).

2. If it is `False`, do the steps of [O11yBackupFailed](#o11ybackupfailed).

**Still firing?** It clears when a backup succeeds.

### EtcdSnapshotMissing

**Warning.** An o11y node saved no copy of the cluster state (etcd) to R2 for 8 hours. It must save one every 6 hours. `<node>` names it.

1. Read the errors on the node, then list the snapshots that exist.

   ```bash
   ssh freecodecamp@<node> 'sudo journalctl -u k3s --since -12h --no-pager --grep snapshot'
   ssh freecodecamp@<node> sudo k3s etcd-snapshot ls
   ```

2. If R2 refuses the key, check in the Cloudflare dashboard that it can write to the bucket `ops-o11y-etcd`. The key is the 1Password item `R2-User-Token-Infra-O11y-etcd`.
3. After you change the key or the settings in `ansible/inventory/group_vars/ops_o11y_vultr.yml`, [run the k3s play](../guides/ansible.md#k3s-plays).

**Still firing?** It clears after the next good snapshot. The other two nodes save their own, so look for a good one there.
