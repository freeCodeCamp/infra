# Backoffice tools

Deploy Appsmith or Outline, or restore one of their volumes from a backup.

**[Deploy an app](#deploy-an-app)** · **[Restore a volume](#restore-a-volume)** · **[Problems](#problems)**

For the nodes, the storage and the traffic path, see [Clusters](../architecture/clusters.md#ops-backoffice-tools).

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] You are in the root of `infra`.
- [ ] Your shell points at this cluster. It does so until you close it.

```bash
export KUBECONFIG=k3s/ops-backoffice-tools/.kubeconfig.yaml
```

## Deploy an app

The commands are for Outline. For Appsmith, use `appsmith` in place of `outline`. There is no staging copy, and the app is down while its pod restarts.

1. If you must change a secret, edit it. Commit and push the file in `infra-secrets`.

   ```bash
   sops edit --input-type dotenv --output-type dotenv ../infra-secrets/k3s/ops-backoffice-tools/outline.secrets.env.enc
   ```

2. Decrypt the secrets and the certificate. Git ignores these three files.

   ```bash
   sops decrypt --input-type dotenv --output-type dotenv ../infra-secrets/k3s/ops-backoffice-tools/outline.secrets.env.enc > k3s/ops-backoffice-tools/apps/outline/manifests/base/secrets/.secrets.env
   sops decrypt ../infra-secrets/k3s/ops-backoffice-tools/outline.tls.crt.enc > k3s/ops-backoffice-tools/apps/outline/manifests/base/secrets/tls.crt
   sops decrypt ../infra-secrets/k3s/ops-backoffice-tools/outline.tls.key.enc > k3s/ops-backoffice-tools/apps/outline/manifests/base/secrets/tls.key
   ```

3. Show what will change. Nothing changes yet.

   ```bash
   kubectl diff -k k3s/ops-backoffice-tools/apps/outline/manifests/base
   ```

> [!WARNING]
> Stop and read the output. The next step changes the live app. Continue only if you see your change and no other.

4. Apply.

   ```bash
   kubectl apply -k k3s/ops-backoffice-tools/apps/outline/manifests/base
   ```

5. If you changed only a secret, restart the app. It reads its secrets only when it starts.

   ```bash
   kubectl -n outline rollout restart deploy/outline
   ```

6. Wait for the app.

   ```bash
   kubectl -n outline rollout status deploy/outline
   ```

   **You see:** `successfully rolled out`.\
   **If not:** go to [Problems](#problems).

7. Delete the decrypted files. Do this also when a step failed.

   ```bash
   rm k3s/ops-backoffice-tools/apps/outline/manifests/base/secrets/{.secrets.env,tls.crt,tls.key}
   ```

8. Open the app and sign in.

**To roll back:** put the old files and the old secret back, then do these steps again.

## Restore a volume

These steps restore the newest backup into a new volume beside the live one, and read it. They do not change the app. This page has no steps to move an app to the restored volume.

> [!IMPORTANT]
> Do not start between 23:00 and 03:00 UTC. The daily backup at 02:00 also backs up a test volume.

The commands are for `outline-postgres`, the Outline database. For another volume, use its name and the changes in [Other volumes](#other-volumes).

1. Find the PV of the volume. Its claim is `outline/outline-postgres`.

   ```bash
   kubectl get pv
   ```

2. Find the row whose name starts with that PV. Copy its `LASTBACKUPNAME`.

   ```bash
   kubectl -n longhorn-system get backupvolumes.longhorn.io
   ```

3. Read the URL and the size of the backup. Replace `<backup>`.

   ```bash
   kubectl -n longhorn-system get backups.longhorn.io <backup> -o jsonpath='{.status.url} {.status.volumeSize}'
   ```

4. Save this as `/tmp/volume.yaml`. Replace `<url>` and `<size>`, and keep the quotes.

   ```yaml
   apiVersion: longhorn.io/v1beta2
   kind: Volume
   metadata:
     name: restore-proof-outline-postgres
     namespace: longhorn-system
   spec:
     size: "<size>"
     fromBackup: "<url>"
     numberOfReplicas: 1
     frontend: blockdev
     dataEngine: v1
   ```

5. Create the volume, then wait for the restore.

   ```bash
   kubectl apply -f /tmp/volume.yaml
   kubectl -n longhorn-system get volumes.longhorn.io restore-proof-outline-postgres -o custom-columns=STATE:.status.state,RESTORE:.status.restoreRequired
   ```

   **You see:** `detached` and `false`.\
   **If not:** wait, and run the second command again.

6. Save this as `/tmp/restore.yaml`. Replace `<size>` in both places.

   <details>
   <summary><code>restore.yaml</code></summary>

   ```yaml
   apiVersion: v1
   kind: Namespace
   metadata:
     name: backoffice-restore-proof
   ---
   apiVersion: v1
   kind: PersistentVolume
   metadata:
     name: restore-proof-outline-postgres
   spec:
     capacity:
       storage: <size>
     volumeMode: Filesystem
     accessModes:
       - ReadWriteOnce
     persistentVolumeReclaimPolicy: Retain
     storageClassName: longhorn-static
     csi:
       driver: driver.longhorn.io
       fsType: ext4
       volumeHandle: restore-proof-outline-postgres
   ---
   apiVersion: v1
   kind: PersistentVolumeClaim
   metadata:
     name: restore-proof-outline-postgres
     namespace: backoffice-restore-proof
   spec:
     accessModes:
       - ReadWriteOnce
     storageClassName: longhorn-static
     volumeName: restore-proof-outline-postgres
     resources:
       requests:
         storage: <size>
   ---
   apiVersion: v1
   kind: Pod
   metadata:
     name: reader
     namespace: backoffice-restore-proof
   spec:
     restartPolicy: Never
     containers:
       - name: reader
         image: postgres:16.6-alpine
         env:
           - name: PGDATA
             value: /var/lib/postgresql/data/pgdata
         volumeMounts:
           - name: data
             mountPath: /var/lib/postgresql/data
     volumes:
       - name: data
         persistentVolumeClaim:
           claimName: restore-proof-outline-postgres
   ```

   </details>

7. Start the pod, then count the documents.

   ```bash
   kubectl apply -f /tmp/restore.yaml
   kubectl -n backoffice-restore-proof exec reader -- psql -U outline -d outline -c 'select count(*) from documents'
   ```

   **You see:** a number that fits the live Outline.\
   **If not:** the pod needs some time to start. Run the second command again.

8. Remove the test.

   ```bash
   kubectl delete namespace backoffice-restore-proof
   kubectl delete pv restore-proof-outline-postgres
   kubectl -n longhorn-system delete volumes.longhorn.io restore-proof-outline-postgres
   ```

### Other volumes

Change each `outline-postgres` in the commands and files to the name of the volume. Then replace the `containers` part of the pod.

<details>
<summary><code>outline-data</code>, the uploaded files</summary>

The claim is `outline/outline-data`. In step 7, run `du -sh /data`.

```yaml
  containers:
    - name: reader
      image: busybox:1.37
      command: ["sleep", "3600"]
      volumeMounts:
        - name: data
          mountPath: /data
          readOnly: true
```

</details>

<details>
<summary><code>appsmith-data</code>, the configuration of Appsmith</summary>

The application data is in MongoDB Atlas, not here. The claim is `appsmith/appsmith-data`. In step 7, run `psql -h /tmp -U postgres -l`.

```yaml
  securityContext:
    runAsUser: 104
    runAsGroup: 104
  containers:
    - name: reader
      image: postgres:14
      args:
        - postgres
        - -c
        - unix_socket_directories=/tmp
        - -c
        - listen_addresses=127.0.0.1
      env:
        - name: PGDATA
          value: /appsmith-stacks/data/postgres/main
      volumeMounts:
        - name: data
          mountPath: /appsmith-stacks
```

</details>

## Problems

| You see | Do this |
| --- | --- |
| The app does not start | `kubectl -n outline get pods`, then `kubectl -n outline logs deploy/outline` |
| A volume claim stays `Pending` | `kubectl -n outline describe pvc`, then `kubectl -n longhorn-system get volumes.longhorn.io` |
| You need the Longhorn UI | `kubectl -n longhorn-system port-forward svc/longhorn-frontend 8080:80`, then open <http://localhost:8080> |
