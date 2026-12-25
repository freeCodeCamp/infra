# Swarm and its stacks

One Docker Swarm on Vultr runs the API, the clients, News, Socrates and the oncall jobs, for staging and production.

```mermaid
flowchart LR
  pxy["NGINX proxies"] --> api["api servers<br/>API"]
  pxy --> web["web servers<br/>clients"]
  pxy --> nws["nws servers<br/>News"]
  pxy --> soc["soc servers<br/>Socrates, Redis"]
  mgr["ops-vm-swarm-mgr-1<br/>manager, oncall"] -.->|"starts tasks"| api & web & nws & soc
```

Each environment has 3 servers of each type, such as `stg-vm-api-1`. Each app service runs one task on each of its 3 servers.

**[Stacks](#stacks)** · **[Ports](#ports)** · **[Common commands](#common-commands)** · **[Deploy branches](#deploy-branches)** · **[Workflow secrets](#workflow-secrets-and-variables)** · **[Node labels](#node-labels)** · **[Limits](#limits)** · **[Socrates and Redis](#socrates-and-redis)**

## Stacks

`<env>` is `stg` or `prd`.

| Stack | Stack file in `docker/swarm/stacks/` | New code comes from | Secret or stack file |
| --- | --- | --- | --- |
| `<env>-api` | `api/stack-api.yml` | [Release](../runbooks/release.md) | [Deploy the API](../runbooks/deploy-api.md) |
| `<env>-client-<lang>` | `client/stack-client.yml` | [Release](../runbooks/release.md) | [Deploy a client](../runbooks/deploy-client.md) |
| `<env>-news` | `news/stack-news.yml`, and `news/stack-news.prd.yml` for English | A workflow through Gantry for English, or [a deploy](../runbooks/deploy-news.md) | [Deploy News](../runbooks/deploy-news.md) |
| `<env>-socrates` | `socrates/stack-socrates.yml` | A workflow through Gantry, or [a deploy](../runbooks/deploy-socrates.md) | [Deploy Socrates](../runbooks/deploy-socrates.md) |
| `oncall` | `oncall/stack-oncall.yml` | A deploy | [Deploy the oncall stack](../runbooks/deploy-oncall.md) |

**Gantry** is the updater in the [oncall stack](oncall.md). It runs only when a workflow or a person calls its [hook](oncall.md#deploy-hooks). It then starts the newest `latest` image of the named News or Socrates services. It does not run on a schedule.

## Ports

Each port is open on the server that runs the task. The NGINX upstream map uses the same ports, from `ansible/vars/vultr-maps.yml`. Change both together.

| Service | Port |
| --- | --- |
| `svc-api-alpha`, `svc-api-bravo` | 2345, 2346 |
| `svc-eng` (production only) | 4001 |
| `svc-chn`, `svc-esp`, `svc-ita`, `svc-jpn` | 4002, 4003, 4004, 4005 |
| `svc-kor`, `svc-por`, `svc-ukr` | 4006, 4007, 4008 |
| `svc-socrates-alpha`, `svc-socrates-bravo` | 4010, 4011 |
| `svc-redis` | 6379 |
| `web` of each client | 5001 to 5012: [Languages](../runbooks/deploy-client.md#languages) |
| `svc-webhook` | 9889 |

## Common commands

| Task | Command |
| --- | --- |
| List the services and their task counts | `docker --context vultr service ls` |
| See where the tasks of a service run, and their errors | `docker --context vultr service ps --no-trunc <service>` |
| Read the logs of a service | `docker --context vultr service logs --since 15m <service>` |
| List the servers | `docker --context vultr node ls` |

In VictoriaLogs, this query shows the logs of one client language: `role:web attrs.CLIENT_LANG:kor`.

## Deploy branches

`prod-current` deploys to production. Each other branch deploys to staging. GitHub accepts only these:

| GitHub environment | Repository | Branches | Approval |
| --- | --- | --- | --- |
| `stg-api`, `stg-clients`, `stg-clients-build` | `freeCodeCamp` | `prod-staging`, `main` | No |
| `prd-api`, `prd-clients` | `freeCodeCamp` | `prod-current` | `dev-team` |
| `prd-clients-build` | `freeCodeCamp` | `prod-current` | No |
| `stg-socrates` | `socrates` | `prod-staging`, `main` | No |
| `prd-socrates` | `socrates` | `prod-current` | `dev-team` |
| `prd-news` | `news` | `main` | No |

In `freeCodeCamp`, each deploy job also waits 2 minutes.

## Workflow secrets and variables

<details>
<summary>Names in <code>freeCodeCamp/freeCodeCamp</code></summary>

| Place | Names |
| --- | --- |
| Environments `<env>-api`, `<env>-clients` | Secrets `DEPLOY_HOOK_SECRET`, `WEBHOOK_HOST`. Variables `TS_WIF_CLIENT_ID`, `TS_WIF_AUDIENCE`. |
| Environment `<env>-clients-build`, R2 | Secrets `CLIENT_R2_ENDPOINT`, `CLIENT_R2_ACCESS_KEY_ID`, `CLIENT_R2_SECRET_ACCESS_KEY`. Variable `CLIENT_R2_BUCKET`. This is the write token. |
| Environment `<env>-clients-build`, public client keys | Secrets `ALGOLIA_API_KEY`, `ALGOLIA_APP_ID`, `GROWTHBOOK_URI`, `PATREON_CLIENT_ID`, `PAYPAL_CLIENT_ID`, `STRIPE_PUBLIC_KEY`. Each vendor dashboard shows its key. |
| Repository | Secrets `DIGITALOCEAN_ACCESS_TOKEN`, `DOCR_NAME`, `GOOGLE_CHAT_WEBHOOK` |

A client build stops when one of its values is empty. `DEPLOY_HOOK_SECRET` must be the same as `DEPLOY_STG_SECRET` or `DEPLOY_PRD_SECRET` of the [oncall stack](oncall.md). To replace a token or a webhook, use [Rotate credentials](../runbooks/rotate-credentials.md).

</details>

## Node labels

The labels decide where a task can run. [`play-swarm--form.yml`](ansible.md) makes them from the server name.

| Label | Value |
| --- | --- |
| `env` | `stg`, `prd`, or `ops` on the manager |
| `role` | `api`, `soc`, `nws`, `web`, or `swarm-mgr` on the manager |
| `api.enabled`, `socrates.enabled`, `jms.enabled` | `true` on the `api`, `soc` and `nws` servers |
| `api.variant`, `socrates.variant`, `jms.variant` | `dev` on staging, `org` on production |

Read the labels of a server:

```bash
docker --context vultr node inspect --format '{{json .Spec.Labels}}' stg-vm-api-1
```

## Limits

- **Empty variables:** a stack deploy reads variables only from your shell. It does not read a `.env` file. Most empty variables do not stop it.
- **Registry login:** without `--with-registry-auth`, the servers cannot pull a private image.
- **Slow client start:** a new client task gets its release from R2 first. It has 300 seconds before a failed health check counts. Two of three tasks serve during the update.
- **Network size:** `docker stack deploy` does not change a network that exists. To change its MTU, remove the stack and deploy it again. This stops the service.

## Socrates and Redis

Redis counts requests for the rate limit. It holds nothing else. Each `soc` server has its own Redis.

- **The real limit is 3 times the setting.** Each server counts alone. `PER_USER_LIMIT=10` permits about 30 requests each minute for one user, and `GLOBAL_LIMIT=1000` permits about 3000. Check the settings when you add or remove a server.
- **When Redis stops, there is no limit.** Socrates permits each request and logs `rate limiter error, allowing request through (fail-open)`. The cost at Groq has no limit until Redis is back. Limit the traffic at Cloudflare.
- **When Redis stops, Socrates cannot start.** A task that runs continues. A task that restarts fails again and again. Do not deploy or restart Socrates until `svc-redis` runs.
- **Docker's health check does not show it.** `/health` shows `ok` without Redis. `/health/ready` answers `503` when Redis does not answer in 1 second. It reports only the task that answers the request. Also look for `redis reconnecting` in the logs.
- **A counter can reset early.** Redis removes old counters when it uses 200 MB.
