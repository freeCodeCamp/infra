# Deploy News

Apply a change of a News stack file, or start the newest News images on staging.

New English articles need no deploy: [`deploy-eng.yml`](https://github.com/freeCodeCamp/news/actions/workflows/deploy-eng.yml) publishes them every 3 hours. No workflow builds the translated sites. A new image of a translated site starts only when you deploy its stack file, or [call `run-gantry`](../guides/oncall.md#deploy-hooks) by hand.

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Problems](#problems)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] You are in the root of `infra`.
- [ ] You have the registry name, for `<registry>` in the commands. It comes after `registry.digitalocean.com/` in the `IMAGE` column:

  ```bash
  docker --context vultr service ls --filter name=prd-news
  ```

If you changed only `stack-news.prd.yml`, start at [Production](#3-production) step 2: staging has no English site.

## 1. Staging

Deploy the 7 translated sites. Replace `<registry>`.

```bash
DOCKER_REGISTRY=registry.digitalocean.com/<registry> DEPLOYMENT_ENV=dev docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/news/stack-news.yml stg-news
```

**You see:** `converged` for each of the 7 services.\
**If not:** go to [Problems](#problems).

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when the box is true.

- [ ] The staging sites open, such as <https://www.freecodecamp.dev/espanol/news>.

## 3. Production

> [!WARNING]
> This changes the live site. Do not add `--prune`: it removes the services of the other file.

1. Deploy the 7 translated sites. Replace `<registry>`.

   ```bash
   DOCKER_REGISTRY=registry.digitalocean.com/<registry> DEPLOYMENT_ENV=org docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/news/stack-news.yml prd-news
   ```

   **You see:** `converged` for each of the 7 services.\
   **If not:** go to [Problems](#problems).

2. Deploy the English site. Replace `<registry>`.

   ```bash
   DOCKER_REGISTRY=registry.digitalocean.com/<registry> DEPLOYMENT_ENV=org docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/news/stack-news.prd.yml prd-news
   ```

   **You see:** `converged`.\
   **If not:** go to [Problems](#problems).

3. Open <https://www.freecodecamp.org/news> and <https://www.freecodecamp.org/espanol/news>.

   **If a site does not work:** do the [Rollback](#rollback).

## Rollback

> [!CAUTION]
> Run the command once for each service. A second rollback brings the bad change back.

1. Roll back the service of the bad site.

   ```bash
   docker --context vultr service rollback prd-news_svc-eng
   ```

2. Remove the cause.
   - **A bad stack file:** revert it. If you do not, the next deploy uses it again.
   - **A bad English build:** revert the change in `freeCodeCamp/news`, then run `deploy-eng.yml`. It also runs every 3 hours, so the rollback holds only until its next run.

## Problems

| You see | Do this |
| --- | --- |
| `rollback` in the output | The new tasks failed their health check, and Docker put the old ones back. Read the logs. |
| `invalid reference format` | `DOCKER_REGISTRY` or `DEPLOYMENT_ENV` is empty or wrong. Run the full command again. |
| `could not be accessed on a registry` | Log Docker in to the registry: [Set up your laptop](../guides/laptop-setup.md#log-in-to-the-registry). |

Read the logs. The service names are in [Swarm](../guides/swarm.md#ports).

```bash
docker --context vultr service logs --since 15m prd-news_svc-eng
```
