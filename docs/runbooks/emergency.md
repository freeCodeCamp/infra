# Fix an app by hand in an emergency

Use this when one app on an app cluster fails for users, and a commit in `freeCodeCamp/releases` is not possible or is too slow.

**[Look](#1-look)** → **[Restart](#2-restart)** → **[Stop Flux](#3-stop-flux-for-the-app)** → **[Roll back or scale](#4-roll-back-or-scale)** → **[Start Flux again](#5-start-flux-again)** · **[Without Tailscale](#if-tailscale-is-down)** · **[Problems](#problems)**

The commands use the cluster `prd` and the app `api` as the example. For another cluster, change each `prd` to `stg` or `tst`. For another app, change each `api`.

For News, the Kustomization is `news`. The HelmRelease and the Deployment have the name of one language, such as `news-eng`.

If more than one app fails, or a server fails, the cause is the cluster. The limited login does not reach that. Use the admin file `k3s/prd-apps-vultr/.kubeconfig.yaml`.

## Before you start

- [ ] Tailscale is on. If it is down, go to [If Tailscale is down](#if-tailscale-is-down).
- [ ] You are in the root of `infra`.
- [ ] `flux` is on your laptop. Install it [before an emergency](../guides/laptop-setup.md#install-the-tools): the installation needs GitHub.
- [ ] The file `k3s/prd-apps-vultr/emergency/.kubeconfig.yaml` is there. If not, [make the limited login](build-app-cluster.md#make-the-limited-login).

## 1. Look

```bash
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps get pods -o wide
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps get events
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps logs deployment/api --all-pods=true --since=10m
```

If a new version is the cause, go to [part 3](#3-stop-flux-for-the-app). If not, try a restart first.

## 2. Restart

```bash
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout restart deployment/api
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout status deployment/api
```

**You see:** `deployment "api" successfully rolled out`. If the app works, stop here.

## 3. Stop Flux for the app

Flux can undo a change that you make by hand. Stop it first, in this order.

```bash
flux --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps suspend kustomization api
flux --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps suspend helmrelease api
```

**You see:** `kustomization suspended`, then `helmrelease suspended`.

From now on, a commit in `releases` does not change this app.

## 4. Roll back or scale

> [!WARNING]
> This changes the live app.

### Roll back

1. Show the versions. The line with a number above `0` under `READY` runs now.

   ```bash
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps get replicasets -o wide
   ```

2. List the revisions.

   ```bash
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout history deployment/api
   ```

3. Show the image of a revision. Replace `<n>` with its number. Start with the highest number and go down, until the image is the last good one.

   ```bash
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout history deployment/api --revision=<n>
   ```

4. Go back to that revision. Always give the number: after a restart, the revision before this one has the same bad image.

   ```bash
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout undo deployment/api --to-revision=<n>
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout status deployment/api
   ```

   **You see:** `deployment.apps/api rolled back`, then `deployment "api" successfully rolled out`.

### Scale

Replace `<copies>` with the number of copies.

```bash
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps scale deployment/api --replicas=<copies>
kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps rollout status deployment/api
```

If the app file has `autoscaling.enabled: true`, the cluster sets the number of copies back. Change `autoscaling.min` in `releases`, or use the admin file.

## 5. Start Flux again

> [!CAUTION]
> Do not start the HelmRelease first. It still holds the bad version, and Flux can put that version back.

1. Make the same change in `releases` with the [`app` workflow](https://github.com/freeCodeCamp/releases/actions/workflows/app.yml): run `rollback`, or `scale` with the new number of copies.
   - After a rollback, open the app file in `releases`. If the digest is not the one of the image from part 4, edit the file on `main` by hand.
   - Do not wait for the run to end. It can wait 30 minutes for Flux, so do the next steps at once.
   - If GitHub Actions is down, edit the file on `main` by hand.
2. Start the Kustomization.

   ```bash
   flux --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps resume kustomization api --wait=false
   ```

3. Show the image and the number of copies that the HelmRelease holds. Repeat the command until both are the ones in your commit. This can take a few minutes.

   ```bash
   kubectl --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps get helmrelease api -o jsonpath='{.spec.values.image.digest} {.spec.values.replicas}{"\n"}'
   ```

4. Start the HelmRelease.

   ```bash
   flux --kubeconfig k3s/prd-apps-vultr/emergency/.kubeconfig.yaml --namespace apps resume helmrelease api
   ```

   **You see:** `HelmRelease api reconciliation completed`.

## If Tailscale is down

Ansible reaches the control servers through a proxy, without Tailscale. This way has full admin rights, so read each command twice.

1. Go to the `ansible` folder.

   ```bash
   cd ansible
   ```

2. Run the `kubectl` commands of parts 1, 2 and 4 in this form. Replace the text after `--namespace apps`.

   ```bash
   ansible prd-vm-ctl-1 -i inventory/vultr.yml -i inventory/constructed.yml --become -a "k3s kubectl --namespace apps get pods"
   ```

3. For part 3, stop Flux with these commands. Keep `--field-manager=flux`: without it, Flux starts again by itself within 10 minutes.

   ```bash
   ansible prd-vm-ctl-1 -i inventory/vultr.yml -i inventory/constructed.yml --become -a "k3s kubectl --namespace apps patch kustomization api --type merge --field-manager=flux --patch '{\"spec\":{\"suspend\":true}}'"
   ansible prd-vm-ctl-1 -i inventory/vultr.yml -i inventory/constructed.yml --become -a "k3s kubectl --namespace apps patch helmrelease api --type merge --field-manager=flux --patch '{\"spec\":{\"suspend\":true}}'"
   ```

4. Leave Flux stopped until Tailscale is back. Then do [part 5](#5-start-flux-again) from the root of `infra`.

## Problems

| You see | Do this |
| --- | --- |
| `is forbidden: User "<name>@github"` | The limited login does not permit this. If you must do it, use the admin file. |
| `You must be logged in to the server` | The certificate ended. [Renew it](build-app-cluster.md#renew-the-certificate-after-9-months). |
| The bad version comes back | Flux still runs for the app. Do [part 3](#3-stop-flux-for-the-app), then roll back again. |
