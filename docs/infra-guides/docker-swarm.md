# Docker Swarm

> Docker stack configs for our Docker swarm clusters

## Usage

The Swarm runs on Vultr. It has one manager, `ops-vm-swarm-mgr-1`. `play-swarm--form.yml` forms the Swarm, joins the workers and applies the node labels. See [Configure a Vultr Environment](ansible.md#configure-a-vultr-environment). To make the Swarm again after a manager loss, see [runbook 18](../runbooks/18-swarm-manager-rebuild.md).

On a new machine, create the Docker context once:

```shell
docker context create vultr --docker host=ssh://freecodecamp@ops-vm-swarm-mgr-1
```

### Deploy Branches

The deploy workflows (`deploy-api.yml` and `deploy-client.yml` in `freeCodeCamp/freeCodeCamp`, `deploy-api.yml` in `freeCodeCamp/socrates`) deploy `prod-current` to production and every other branch to staging. Each GitHub environment accepts only these branches:

| Environment                              | Branches                   |
| ---------------------------------------- | -------------------------- |
| `stg-api`, `stg-clients`, `stg-socrates` | `prod-staging`, `main`     |
| `prd-api`, `prd-socrates`                | `prod-current`             |
| `prd-clients`                            | `prod-current`, `hotfix-*` |

A `hotfix-*` branch cannot deploy to staging. To test a hotfix on staging, merge it to `prod-staging` first. Then merge it to `prod-current` and deploy production.

### Node Labels

The stack files use the node labels in their placement constraints. The play makes the labels from the host name `<env>-vm-<role>-<n>` (`ansible/vars/swarm.yml`).

| Label                                  | Value                                                     |
| -------------------------------------- | --------------------------------------------------------- |
| `env`                                  | `stg`, `prd`, or `ops` on the manager                     |
| `role`                                 | `api`, `soc`, `nws`, `web`, or `swarm-mgr` on the manager |
| `api.enabled`, `api.variant`           | On `api` nodes: `true`, and `dev` (stg) or `org` (prd)    |
| `socrates.enabled`, `socrates.variant` | On `soc` nodes: `true`, and `dev` (stg) or `org` (prd)    |
| `jms.enabled`, `jms.variant`           | On `nws` nodes: `true`, and `dev` (stg) or `org` (prd)    |

Read the labels on the manager:

```shell
ssh freecodecamp@ops-vm-swarm-mgr-1 docker node ls
ssh freecodecamp@ops-vm-swarm-mgr-1 docker node inspect --format '{{json .Spec.Labels}}' <node id>
```

### Deploy the Stacks

- [oncall](docker-swarm-oncall.md#deployment), [News](docker-swarm-news.md) and [Socrates](docker-swarm-socrates.md#deployment): from the CLI.
- [API](docker-swarm-api.md): a new image from the `deploy-api.yml` workflow in `freeCodeCamp/freeCodeCamp`; a secret or stack-file change from the CLI.
- Clients: each language runs `docker/swarm/stacks/client/stack-client.yml` as the stack `<env>-client-<lang>`, with 1 task on each `web` node. Each language job of the `deploy-client.yml` workflow in `freeCodeCamp/freeCodeCamp` uploads the release to R2. Then it updates the stack in one of two ways: a workflow that calls the [deploy hook](docker-swarm-oncall.md#deploy-hooks) updates the `web` service, and a workflow that has no hook call runs `docker stack deploy` on the manager over Tailscale SSH. In the housekeeping window (Wed and Sat, 00:00-06:00 UTC), the job stops before the update; run the workflow again after 06:00 UTC. A secret or stack-file change needs a [stack deploy from the CLI](#deploy-a-client-stack-from-the-cli).

The client stack reads these variables:

| Variable                                                                       | Value                                                                                                                          |
| ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------ |
| `DOCKER_REGISTRY`, `DEPLOYMENT_TLD`, `DEPLOYMENT_VERSION`                      | The image `learn-client`, as for API                                                                                           |
| `CLIENT_ENV`                                                                   | `stg` or `prd`. The node label `env` has the short name. `DEPLOYMENT_ENV` has the long name (`staging`), so do not use it here |
| `CLIENT_LANG`                                                                  | The language code, for example `eng`                                                                                           |
| `CLIENT_PORT`                                                                  | The host port of the language in `vultr_maps_web_ports` (`ansible/vars/vultr-maps.yml`)                                        |
| `CLIENT_RELEASE`, `CLIENT_RELEASE_SHA256`                                      | The release and its sha256 from the R2 upload step of the deploy                                                               |
| `CLIENT_BUCKET`                                                                | `stg-client-releases` or `prd-client-releases`                                                                                 |
| `CLIENT_R2_ENDPOINT`, `CLIENT_R2_ACCESS_KEY_ID`, `CLIENT_R2_SECRET_ACCESS_KEY` | The read token of the bucket                                                                                                   |

A client task pulls its release from R2 when it starts. The health check start period is 300 s: 12 times the English pull on a staging host (16 s), for 12 pulls on one node, and not less than 300 s. The updates are stop-first with parallelism 1, because each node holds 1 task on a host port. 2 of 3 tasks serve during each step.

Each line of a client task log has the field `attrs.CLIENT_LANG`, the language code. In VictoriaLogs, find the logs of one language with `role:web attrs.CLIENT_LANG:kor`. A stack deploy from the CLI reads the stack file from your checkout of this repository. A workflow that deploys over SSH reads it from the manager's `~/infra` checkout, and nothing updates that checkout on its own. After a merge, pull it on the manager with `git -C ~/infra pull --ff-only`. A hook call reads no stack file.

Each stack's default network sets the MTU option to 1450, the VPC MTU. Docker subtracts 50 bytes for VXLAN, so containers get MTU 1400. `docker stack deploy` does not change an existing network, so the new MTU takes effect only after the stack's network is re-created (`docker stack rm`, then deploy).

### Deploy a Client Stack from the CLI

The deploy hook does not change secrets or the stack file. For these changes, deploy the stack of each language from the CLI. The block reads the image, the version and the release from the running service, so the deploy keeps them. It reads the R2 read token from 1Password.

Start Tailscale. Sign in to 1Password. Log Docker in to the registry once, as for [Socrates](docker-swarm-socrates.md#deployment):

```bash
doctl --context primary registry login --read-only --never-expire
```

Then run the block from the repository root. Use `stg` or `prd` in `env`, and `Stg` or `Prd` in `Env`. Set `lang` to the language code. Deploy `stg` first.

```bash
env=stg Env=Stg lang=eng
cd docker/swarm/stacks/client
(
  set -eu
  svc="$env-client-${lang}_web"
  image=$(docker --context vultr service inspect "$svc" --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}')
  running=$(docker --context vultr service inspect "$svc" \
    --format '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' |
    grep -E '^(DEPLOYMENT_VERSION|CLIENT_RELEASE|CLIENT_RELEASE_SHA256)=')
  while IFS= read -r line; do export "$line"; done <<< "$running"
  item="op://Service-Automation/R2-User-Token-$Env-Client-Releases-Read"
  CLIENT_R2_ENDPOINT=$(op read "$item/Endpoint")
  CLIENT_R2_ACCESS_KEY_ID=$(op read "$item/Access Key ID")
  CLIENT_R2_SECRET_ACCESS_KEY=$(op read "$item/Secret Access Key")
  CLIENT_PORT=$(yq -e ".vultr_maps_web_ports.$lang" ../../../../ansible/vars/vultr-maps.yml)
  path=${image%%/learn-client*}
  DEPLOYMENT_TLD=${path##*/} DOCKER_REGISTRY=${path%/*}
  CLIENT_ENV=$env CLIENT_LANG=$lang CLIENT_BUCKET="$env-client-releases"
  export CLIENT_R2_ENDPOINT CLIENT_R2_ACCESS_KEY_ID CLIENT_R2_SECRET_ACCESS_KEY CLIENT_PORT \
    DEPLOYMENT_TLD DOCKER_REGISTRY CLIENT_ENV CLIENT_LANG CLIENT_BUCKET
  docker --context vultr stack deploy --with-registry-auth \
    -c stack-client.yml "$env-client-$lang"
)
cd -
```

If the service has no `DEPLOYMENT_VERSION`, the image line holds the tag: `learn-client:<tag>@sha256:...`. Export `DEPLOYMENT_VERSION` with that tag before the deploy.

If the stack does not exist, for example on a new manager, the `docker service inspect` commands fail. Set the values by hand:

- `DOCKER_REGISTRY` to `registry.digitalocean.com/<registry name>`, and `DEPLOYMENT_TLD` to `dev` for `stg` or `org` for `prd`.
- `DEPLOYMENT_VERSION` to the newest tag that `doctl --context primary registry repository list-tags <dev|org>/learn-client` shows.
- `CLIENT_RELEASE` and `CLIENT_RELEASE_SHA256` to the release of the last client deploy. The summary of the last `deploy-client.yml` run shows the R2 object and its sha256 for each language.

### Rotate the Client R2 Read Token

The client tasks read the bucket `<env>-client-releases` with a Cloudflare user token. Each environment has its own token.

| Place                                                             | Name                                                                                                 |
| ----------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- |
| 1Password, vault Service-Automation                               | `R2-User-Token-<Env>-Client-Releases-Read` (Access Key ID, Secret Access Key, Token value, Endpoint) |
| GitHub environment `<env>-clients` of `freeCodeCamp/freeCodeCamp` | `CLIENT_R2_READ_ACCESS_KEY_ID`, `CLIENT_R2_READ_SECRET_ACCESS_KEY`                                   |
| The client stack                                                  | `CLIENT_R2_ACCESS_KEY_ID`, `CLIENT_R2_SECRET_ACCESS_KEY`                                             |

Rotate the token when it leaks, and when a person with Docker access on the manager leaves. `docker service inspect` shows the token. Also rotate it before the owner of the token leaves the Cloudflare account. A user token stops when its user is removed from the account ([R2 API tokens](https://developers.cloudflare.com/r2/api/tokens/)).

Do not use **Roll** on the old token. Roll stops the old token at once, before the stacks have the new token.

1. Read the ID of the old token with `cf user tokens list`. Keep it for step 6. The new token has the same name.
2. Write a policy file. It is a JSON array with one policy:

   ```json
   [
     {
       "effect": "allow",
       "resources": {
         "com.cloudflare.edge.r2.bucket.<ACCOUNT_ID>_default_<env>-client-releases": "*"
       },
       "permission_groups": [
         { "id": "<group id>", "name": "Workers R2 Storage Bucket Item Read" }
       ]
     }
   ]
   ```

   `cf user tokens permission-groups` shows the group ID. Create the token:

   ```shell
   cf user tokens create --name R2-User-Token-<Env>-Client-Releases-Read --policies @<file>
   ```

   The command shows the token value. Clear the terminal scrollback after step 3.

3. Put the new values in the 1Password item. The Access Key ID is the token `id`. The Secret Access Key is the SHA-256 of the token `value`, with no newline. Paste the value at the hidden prompt. The command puts the hash on the clipboard and shows nothing:

   ```shell
   read -rs TOKEN_VALUE && printf '%s' "$TOKEN_VALUE" | shasum -a 256 | cut -d ' ' -f 1 | tr -d '\n' | pbcopy && unset TOKEN_VALUE
   ```

4. If the GitHub environment `<env>-clients` has the secrets below, set each one. If you do not, a workflow deploy that uses them restores the old token. `gh` asks for the value at a hidden prompt. Then clear the clipboard:

   ```shell
   gh secret set CLIENT_R2_READ_ACCESS_KEY_ID --repo freeCodeCamp/freeCodeCamp --env <env>-clients
   gh secret set CLIENT_R2_READ_SECRET_ACCESS_KEY --repo freeCodeCamp/freeCodeCamp --env <env>-clients
   printf '' | pbcopy
   ```

5. Deploy the stack of each of the 12 languages with [Deploy a Client Stack from the CLI](#deploy-a-client-stack-from-the-cli). The block reads the new token from 1Password. Then make sure that each stack updated after you started:

   ```shell
   docker service inspect --format '{{.UpdatedAt}}' <env>-client-<lang>_web
   ```

6. Do not delete the old token while you can need `docker service rollback`. The previous spec of each service holds the old token. After the delete, a rollback works only when the release is still on the node's volume. Delete the old token with the ID from step 1:

   ```shell
   cf user tokens delete <old token id>
   ```

### Roll Back a Client Release

A failed update rolls back on its own (`FailureAction: rollback`). To roll back a release that deployed but is wrong, use the previous spec of the service. The previous spec holds the release, its sha256 and the image of the last deploy. The registry cleanup keeps the last 3 tags of `learn-client`. R2 deletes a release after 60 days (bucket lifecycle rule `Delete releases after 60 days`).

Do these steps for each language that you must restore.

1. Show the release that the language serves now:

   ```shell
   ssh freecodecamp@ops-vm-swarm-mgr-1 "docker service inspect --format '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' <env>-client-<lang>_web | grep CLIENT_RELEASE="
   ```

2. Show the release of the previous spec. If the command shows no line, the service has no previous spec. Then stop, and deploy again from the deploy branch.

   ```shell
   ssh freecodecamp@ops-vm-swarm-mgr-1 "docker service inspect --format '{{if .PreviousSpec}}{{range .PreviousSpec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}{{end}}' <env>-client-<lang>_web | grep CLIENT_RELEASE="
   ```

3. Roll back the service:

   ```shell
   ssh freecodecamp@ops-vm-swarm-mgr-1 docker service rollback <env>-client-<lang>_web
   ```

4. Do step 1 again. `CLIENT_RELEASE` must show the release of step 2.
5. Make sure that 3 tasks run:

   ```shell
   ssh freecodecamp@ops-vm-swarm-mgr-1 docker service ps --filter desired-state=running <env>-client-<lang>_web
   ```

Do not run the rollback twice. A second rollback swaps the specs again and restores the bad release. The rollback goes back one deploy only. A service has no previous spec if it had no update since it was created, or if an automatic rollback ran. To go back more than one deploy, revert the change on the deploy branch and run `deploy-client.yml` again.

## Stray Overlay Device

Symptom: tasks on one node stay `Rejected` with this error, and the service stays below its target:

```text
network sandbox join failed: subnet sandbox join failed for "<subnet>": error creating vxlan interface: file exists
```

Cause: at shutdown, Docker moves each overlay device to the host namespace, then deletes it. If the daemon exits between these two steps, the device stays. The next daemon does not remove it. Upstream issue: [moby#49555](https://github.com/moby/moby/issues/49555).

A stray device on `ingress` shows a different symptom. The tasks stay at their target, and the Docker journal shows `Failed creating ingress network: ... file exists`.

Fix: on the node, find the device and delete it. On a node without the guard below, a Docker restart does not clear the device. Swarm starts the tasks at its next attempt.

```shell
ip -o link show type vxlan
sudo ip link delete <vx-device>
```

Three controls guard against this fault:

- `play-swarm--docker-guard.yml` deletes stray devices each time Docker starts, and holds the Docker packages. See [Ansible Plays](ansible.md#swarm-docker-plays).
- `svc-watchdog-swarm` and `svc-watchdog-vxlan` post to Google Chat. See [Swarm Watchdogs](docker-swarm-oncall.md#swarm-watchdogs).
- The housekeeping workflow checks the staging Swarm before it updates production. See [Housekeeping Workflow](ansible.md#housekeeping-workflow).
