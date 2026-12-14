# ops-backoffice-tools

Internal tools cluster on k3s with Longhorn storage.

Run every command on this page from the repository root.

## Access

```bash
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml get nodes
```

## Applications

| App      | Namespace | URL                       |
| -------- | --------- | ------------------------- |
| Appsmith | appsmith  | `https://<appsmith-host>` |
| Outline  | outline   | `https://<outline-host>`  |

The hostnames are in the Cloudflare DNS dashboard.

## Storage

- **Longhorn**: Replicas=2, daily backups to DO Spaces
- **Backup Target**: `s3://net.freecodecamp.ops-k3s-backups@nyc3/`
- **Appsmith data**: in MongoDB Atlas, from `APPSMITH_DB_URL`. The `appsmith-data` volume holds the configuration, the logs and an embedded Postgres with no tables.

---

## Restore a Volume from a Backup

This procedure restores the newest Longhorn backup of one volume into a new volume. A test restore uses the namespace `backoffice-restore-proof` and the volume prefix `restore-proof-`.

Do not start a test restore between 23:00 and 03:00 UTC. The daily backup at 02:00 UTC also backs up a test volume.

1. Find the PV of the PVC:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml get pv \
     -o custom-columns=PV:.metadata.name,CLAIM:.spec.claimRef.name,NS:.spec.claimRef.namespace
   ```

1. Find the newest backup of that PV. The backup volume name starts with the PV name:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml -n longhorn-system get backupvolumes.longhorn.io
   ```

1. Read the backup name in the `LASTBACKUPNAME` column of the backup volume.

1. Read the URL and the size of that backup. The size is a byte count:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml -n longhorn-system \
     get backups.longhorn.io <backup> -o jsonpath='{.status.url} {.status.volumeSize}{"\n"}'
   ```

1. Write the volume manifest to a file. Put the size in quotes. Use `numberOfReplicas: 1` for a test:

   ```yaml
   apiVersion: longhorn.io/v1beta2
   kind: Volume
   metadata:
     name: restore-proof-<name>
     namespace: longhorn-system
   spec:
     size: "<volumeSize>"
     fromBackup: "<url>"
     numberOfReplicas: 1
     frontend: blockdev
     dataEngine: v1
   ```

1. Create the volume:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml apply -f <volume-file>
   ```

1. Wait until the volume shows `detached` and `false`:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml -n longhorn-system get volumes.longhorn.io \
     -o custom-columns=NAME:.metadata.name,STATE:.status.state,RESTORE:.status.restoreRequired
   ```

1. Create the namespace for a test:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml create namespace backoffice-restore-proof
   ```

1. Write the PV and PVC manifest to a file. The PV `volumeHandle` is the volume name. The `<size>` is the byte count of the backup:

   ```yaml
   apiVersion: v1
   kind: PersistentVolume
   metadata:
     name: restore-proof-<name>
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
       volumeHandle: restore-proof-<name>
   ---
   apiVersion: v1
   kind: PersistentVolumeClaim
   metadata:
     name: restore-proof-<name>
     namespace: backoffice-restore-proof
   spec:
     accessModes:
       - ReadWriteOnce
     storageClassName: longhorn-static
     volumeName: restore-proof-<name>
     resources:
       requests:
         storage: <size>
   ```

1. Create the PV and the PVC:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml apply -f <pv-file>
   ```

1. Write a pod manifest for the PVC to a file. Use the image, the mount path and the settings of the volume:

   | PVC                | Image                  | Mount path                 | Settings                                                                            |
   | ------------------ | ---------------------- | -------------------------- | ----------------------------------------------------------------------------------- |
   | `outline-postgres` | `postgres:16.6-alpine` | `/var/lib/postgresql/data` | `PGDATA=/var/lib/postgresql/data/pgdata`                                            |
   | `appsmith-data`    | `postgres:14`          | `/appsmith-stacks`         | `runAsUser: 104`, `PGDATA=/appsmith-stacks/data/postgres/main`, the arguments below |
   | `outline-data`     | `busybox:1.37`         | `/data`, read-only         | the command `sleep 3600`                                                            |

   The pod for `appsmith-data`:

   ```yaml
   apiVersion: v1
   kind: Pod
   metadata:
     name: appsmith-postgres
     namespace: backoffice-restore-proof
   spec:
     restartPolicy: Never
     securityContext:
       runAsUser: 104
       runAsGroup: 104
     containers:
       - name: postgres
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
     volumes:
       - name: data
         persistentVolumeClaim:
           claimName: restore-proof-appsmith-data
   ```

1. Start the pod:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml apply -f <pod-file>
   ```

1. Read the data. Run the command of the volume in the pod with `kubectl exec`:
   - `outline-postgres`: `psql -U outline -d outline -c 'select count(*) from documents'`
   - `appsmith-data`: `psql -h /tmp -U postgres -l`
   - `outline-data`: `du -sh /data`

1. After a test, delete the namespace, the PVs and the volumes:

   ```bash
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml delete namespace backoffice-restore-proof
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml delete pv restore-proof-<name>
   kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml -n longhorn-system delete volumes.longhorn.io restore-proof-<name>
   ```

---

## Tailscale Operator

Gives tailnet access to the cluster services. It is the only Tailscale device the repository defines ([`tailscale.md`](./tailscale.md)).

`read -rs` takes the OAuth client secret without echo, so it stays out of the shell history.

```bash
helm repo add tailscale https://pkgs.tailscale.com/helmcharts
helm repo update
(
  printf 'OAuth client secret: '
  read -rs TS_OAUTH_CLIENT_SECRET; echo
  helm --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml upgrade tailscale-operator tailscale/tailscale-operator \
    --namespace tailscale --create-namespace --install \
    -f k3s/ops-backoffice-tools/cluster/tailscale/operator-values.yaml \
    --set oauth.clientId=<CLIENT_ID> \
    --set-file oauth.clientSecret=<(printf %s "$TS_OAUTH_CLIENT_SECRET")
)
```

---

## Deployment Pattern

All apps use Kustomize:

```bash
# Deploy: decrypt the secrets and TLS, apply, then delete the plaintext
APP=<app>
ENC=../infra-secrets/k3s/ops-backoffice-tools
SEC=k3s/ops-backoffice-tools/apps/$APP/manifests/base/secrets
sops decrypt --input-type dotenv --output-type dotenv "$ENC/$APP.secrets.env.enc" > "$SEC/.secrets.env" &&
  sops decrypt "$ENC/$APP.tls.crt.enc" > "$SEC/tls.crt" &&
  sops decrypt "$ENC/$APP.tls.key.enc" > "$SEC/tls.key" &&
  kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml apply -k "k3s/ops-backoffice-tools/apps/$APP/manifests/base/"
rm -f "$SEC/.secrets.env" "$SEC/tls.crt" "$SEC/tls.key"

# Check
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml get all -n <app>

# Logs
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml logs -n <app> deploy/<app>
```

### Secrets Structure

```
apps/<app>/manifests/base/secrets/
├── .secrets.env         # Variables (gitignored)
├── .secrets.env.sample  # Template (committed)
├── tls.crt              # Certificate (gitignored)
└── tls.key              # Private key (gitignored)
```

---

## Troubleshooting

### Tailscale Connectivity

```bash
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml logs -n tailscale deploy/operator
```

### PVC Stuck Pending

```bash
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml get volumes.longhorn.io -n longhorn-system
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml describe pvc -n <namespace> <pvc-name>
```

### Longhorn UI

```bash
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml port-forward -n longhorn-system svc/longhorn-frontend 8080:80
```
