# Start Flux on an app cluster

Start Flux once on a new cluster. After that, a merge to `main` changes the cluster, and a commit in `freeCodeCamp/releases` changes the apps.

**[The vault](#1-fill-the-vault)** → **[The token](#2-give-the-cluster-its-token)** → **[Start](#3-start-flux)** → **[Check](#4-check-the-cluster)** · **[Pause an app](#pause-an-app)** · **[Limits](#limits-of-the-guard)** · **[Problems](#problems)**

The commands use `tst` as the example. For another cluster, change each `tst` to `stg` or `prd`.

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] You are in the root of `infra`, on an up-to-date `main`.
- [ ] The file `k3s/tst-apps-vultr/.kubeconfig.yaml` is there, and it opens the new cluster.
- [ ] `freeCodeCamp/releases` has the folders `tst/api`, `tst/learn`, `tst/news` and `tst/socrates`. Each folder has a file `kustomization.yaml`.

## 1. Fill the vault

Each cluster has its own vault: `tst-apps`, `stg-apps` or `prd-apps`. The names below must match exactly.

| Item                                   | Fields                                                          | Used for                                                    |
| -------------------------------------- | --------------------------------------------------------------- | ----------------------------------------------------------- |
| `flux-github-app`                      | `githubAppID`, `githubAppInstallationID`, `githubAppPrivateKey` | To read `releases`, and to report each deploy on the commit |
| `google-chat`                          | `address`                                                       | To report failures in Google Chat                           |
| `docr`                                 | `.dockerconfigjson`                                             | To pull the images. Use a read-only login.                  |
| One item for each app that has secrets | The names of the environment variables                          | The app                                                     |

The item `api` must also have `AUTH0_DOMAIN` and `AUTH0_CLIENT_ID`: the guard refuses them in `releases`.

The 1Password service account of the cluster must read this vault only.

## 2. Give the cluster its token

This is the only secret that you put in the cluster by hand.

1. Make the namespace.

   ```bash
   kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml create namespace onepassword
   ```

2. Make the Secret. Replace `<reference>` with the secret reference of the service account token, such as `op://<vault>/<item>/<field>`.

   ```bash
   op read --no-newline --account freecodecamp.1password.com "<reference>" | kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace onepassword create secret generic onepassword-service-account-token --from-file=token=/dev/stdin
   ```

   **You see:** `secret/onepassword-service-account-token created`. This line also comes when `op` fails, so do the next step.

3. Check that the token is not empty. This prints its length only.

   ```bash
   kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace onepassword get secret onepassword-service-account-token --output go-template='{{len .data.token}}{{"\n"}}'
   ```

   **You see:** a number that is not `0`.\
   **If not:** delete the Secret, correct the reference, and do step 2 again.

   ```bash
   kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace onepassword delete secret onepassword-service-account-token
   ```

## 3. Start Flux

> [!WARNING]
> For production, this starts the live apps on the cluster.

Run this line. It applies the files, waits for the new types, and applies the files again.

```bash
kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml apply --server-side -k k3s/tst-apps-vultr/flux-system; kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml wait --for=condition=Established --timeout=2m crd/gitrepositories.source.toolkit.fluxcd.io crd/kustomizations.kustomize.toolkit.fluxcd.io && kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml apply --server-side -k k3s/tst-apps-vultr/flux-system
```

The first part prints `no matches for kind`. This is correct: the types are new.

**You see:** `kustomization.kustomize.toolkit.fluxcd.io/platform serverside-applied`.\
**If not:** run the line again.

Do not run it again later. Flux updates itself from `main`.

## 4. Check the cluster

1. Wait until each part is ready. This can take 10 minutes.

   ```bash
   flux --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml get kustomizations --all-namespaces
   ```

   **You see:** `READY` is `True` for `flux-system`, `operator`, `guards`, `platform`, `api`, `learn`, `news` and `socrates`.\
   **If not:** go to [Problems](#problems).

2. Check that 1Password gave each secret.

   ```bash
   kubectl --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml get onepassworditems --all-namespaces --output custom-columns='NAMESPACE:.metadata.namespace,NAME:.metadata.name,READY:.status.conditions[?(@.type=="Ready")].status,MESSAGE:.status.conditions[?(@.type=="Ready")].message'
   ```

   **You see:** `READY` is `True` on each line.\
   **If not:** `MESSAGE` gives the cause. Compare the item with [the vault](#1-fill-the-vault).

## Pause an app

Pause an app before you change it by hand. While it is paused, a commit in `releases` does not change it.

1. Pause the app.

   ```bash
   flux --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace apps suspend kustomization api
   flux --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace apps suspend helmrelease api
   ```

2. Resume it. Flux puts back what Git says.

   ```bash
   flux --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace apps resume helmrelease api
   flux --kubeconfig k3s/tst-apps-vultr/.kubeconfig.yaml --namespace apps resume kustomization api
   ```

Flux puts back a change to a Deployment only if the app file has `driftDetection.mode: enabled`.

## Add an app

All three clusters share the files in `k3s/shared/app-cluster`. A change there reaches `tst`, `stg` and `prd` at the merge. Use one word in small letters as the name of the app.

1. If the app has secrets, add an item with the name of the app to the vaults `tst-apps`, `stg-apps` and `prd-apps`.
2. In `releases`, add the folders `tst/<app>`, `stg/<app>` and `prd/<app>`, each with a `kustomization.yaml` and the app file.
3. In `infra`, change these two files in one pull request. Write `${env}` where the cluster name `tst`, `stg` or `prd` belongs.
   - `k3s/shared/app-cluster/platform/apps.yaml`: add a Kustomization for the app, with the path `./${env}/<app>`.
   - `k3s/shared/app-cluster/guards/policy.yaml`: add the app to the table `apps`, with its image names, its item and the names of its settings. If the app has no secrets, leave `item` empty.

A new setting name or a new image name of an app needs the same pull request to `policy.yaml`, before the commit in `releases`.

An app file must set `namespace: apps`, `chartRef` to the OCIRepository `app`, and `serviceAccountName: install`. The name of the release is the name of the app, or that name, a hyphen and more, such as `news-english`.

## Limits of the guard

- A file in `releases` can make releases of our app chart only, in the namespace `apps`.
- A person who can write to `releases` can still point an app at an address of their own, and that app then sends its secrets there. Give write access only to people who may know the app secrets of the cluster.

## Problems

| You see                                                                 | Do this                                                                                          |
| ----------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ |
| `operator` is not ready, and the pod shows `CreateContainerConfigError` | The Secret is missing. Do [part 2](#2-give-the-cluster-its-token). Flux tries again each minute. |
| The length of the token is `0`                                          | `op read` failed. Delete the Secret, and do [part 2](#2-give-the-cluster-its-token) again.       |
| `platform` shows `dependency 'flux-system/operator' is not ready`       | Wait for `operator`, or correct it.                                                              |
| `platform` shows `health check failed` and an `OnePasswordItem`         | 1Password did not give the secret. Do step 2 of [part 4](#4-check-the-cluster).                  |
| An app shows `values.env has a name that is not in the table`           | Add the name to `policy.yaml`. See [Add an app](#add-an-app).                                    |
| An app shows `kustomization path not found`                             | Add the folder of the app in `releases`.                                                         |
| An app shows `ValidatingAdmissionPolicy 'app-releases'`                 | The app file has a value that the guard refuses. The message names it.                           |
| An app shows `is forbidden`                                             | The app file makes something other than a HelmRelease in `apps`. Remove it.                      |
| An app does not start, and its item has no Secret                       | Compare the item and field names with [the vault](#1-fill-the-vault).                            |
