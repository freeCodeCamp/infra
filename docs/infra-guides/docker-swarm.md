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
- [API](docker-swarm-api.md): from the `deploy-api.yml` workflow in `freeCodeCamp/freeCodeCamp`.
- Clients: each language deploys `docker/swarm/stacks/client/stack-client.yml` as the stack `<env>-client-<lang>`, with 1 task on each `web` node. Each language job of the `deploy-client.yml` workflow in `freeCodeCamp/freeCodeCamp` deploys its stack in the same run as the VM upload. In the housekeeping window (Wed and Sat, 00:00-06:00 UTC), the job stops before the stack deploy; run the workflow again after 06:00 UTC.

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

A client task pulls its release from R2 when it starts. The health check start period is 300 s: 12 times the English pull on a staging client VM (16 s), for 12 pulls on one node, and not less than 300 s. The updates are stop-first with parallelism 1, because each node holds 1 task on a host port. 2 of 3 tasks serve during each step.

Each line of a client task log has the field `attrs.CLIENT_LANG`, the language code. In VictoriaLogs, find the logs of one language with `role:web attrs.CLIENT_LANG:kor`. The deploy reads the stack file from the manager's `~/infra` checkout, and nothing updates that checkout on its own. After a merge, pull it on the manager with `git -C ~/infra pull --ff-only`. A task gets the field at the first deploy after the pull.

Each stack's default network sets the MTU option to 1450, the VPC MTU. Docker subtracts 50 bytes for VXLAN, so containers get MTU 1400. `docker stack deploy` does not change an existing network, so the new MTU takes effect only after the stack's network is re-created (`docker stack rm`, then deploy).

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
