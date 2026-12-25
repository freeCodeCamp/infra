# Change a Socrates secret

Change a secret or a setting on staging, check it, then change it on production.

To ship new code, run [`deploy-api.yml`](https://github.com/freeCodeCamp/socrates/actions/workflows/deploy-api.yml) in `freeCodeCamp/socrates`: on `prod-staging` first, then on `prod-current`.

The staging run calls [`run-gantry-stg`](../guides/oncall.md#deploy-hooks), which updates only Socrates staging. The GitHub environment `stg-socrates` holds `DEPLOY_STG_SECRET` under the name `WEBHOOK_SECRET`. The environment `prd-socrates` holds the `run-gantry` secret.

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Problems](#problems)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] You are in the root of `infra`.
- [ ] Redis runs on each server. Socrates cannot start without it. This command shows `3/3` for staging and for production:

  ```bash
  docker --context vultr service ls --filter name=stg-socrates_svc-redis --filter name=prd-socrates_svc-redis
  ```

If you changed `stack-socrates.yml` and no secret, start at step 2.

> [!IMPORTANT]
> The API sends `API_KEY` under the name `SOCRATES_API_KEY`. When you change `API_KEY`, put the same value in the API secrets and [deploy the API](deploy-api.md) in the same environment. Hints fail until both have the new value.

## 1. Staging

1. Change the secret.

   ```bash
   sops edit ../infra-secrets/docker/oldeworld/socrates-stg.enc.env
   ```

2. Deploy. This also starts the newest staging image.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/socrates-stg.enc.env 'docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/socrates/stack-socrates.yml stg-socrates'
   ```

   **You see:** `converged` for each of the three services, after some minutes.\
   **If not:** go to [Problems](#problems).

3. **If you changed `API_KEY`,** save it in GitHub too. The deploy workflow uses it for its hint check.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/socrates-stg.enc.env 'printf %s "$API_KEY" | gh secret set SOCRATES_API_KEY -R freeCodeCamp/socrates -e stg-socrates'
   ```

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when the box is true.

- [ ] On <https://www.freecodecamp.dev/learn>, check wrong code in a challenge, then click **Ask Socrates (beta)**. You get a hint.

## 3. Production

> [!WARNING]
> This changes the live site.

1. Change the secret.

   ```bash
   sops edit ../infra-secrets/docker/oldeworld/socrates-prd.enc.env
   ```

2. Deploy. This also starts the newest production image.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/socrates-prd.enc.env 'docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/socrates/stack-socrates.yml prd-socrates'
   ```

   **You see:** `converged` for each of the three services.\
   **If not:** go to [Problems](#problems).

3. **If you changed `API_KEY`,** save it in GitHub too.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/socrates-prd.enc.env 'printf %s "$API_KEY" | gh secret set SOCRATES_API_KEY -R freeCodeCamp/socrates -e prd-socrates'
   ```

4. Get a hint on <https://www.freecodecamp.org/learn>.

   **If it does not work:** do the [Rollback](#rollback).

5. **If the old value leaked,** revoke it at its provider. After that, do not roll back to it.
6. Commit and push the secrets files in `infra-secrets`.

## Rollback

> [!CAUTION]
> Run each command once. A second rollback brings the bad secret back.

1. Roll back both services. For staging, use `stg-socrates`.

   ```bash
   docker --context vultr service rollback prd-socrates_svc-socrates-alpha
   docker --context vultr service rollback prd-socrates_svc-socrates-bravo
   ```

2. Put the old value back with `sops edit`. If you do not, the next deploy uses the bad one. If it is `API_KEY`, save it in GitHub again, put it back in the API secrets and [deploy the API](deploy-api.md).

3. Get a hint again.

   **If it does not work:** a workflow started a new image after your deploy, and the rollback removed only that image. Deploy again with the old value.

## Problems

| You see | Do this |
| --- | --- |
| `rollback` in the output | The new secret stopped Socrates, and Docker put the old one back. Read the logs, correct the secret, and deploy again. |
| `SENTRY_ENVIRONMENT must be set` | The secrets file has no value for that name. Add it. |
| `redis reconnecting` in the logs | Redis on that server is down. `/health` shows `ok`, but `/health/ready` answers `503` from a task on that server. Do not deploy until it runs. See [Socrates and Redis](../guides/swarm.md#socrates-and-redis). |
| `could not be accessed on a registry` | Log Docker in to the registry: [Set up your laptop](../guides/laptop-setup.md#log-in-to-the-registry). |

Read the logs:

```bash
docker --context vultr service logs --since 15m stg-socrates_svc-socrates-alpha
```

Read the version that runs:

```bash
curl https://socrates.freecodecamp.org/health/version
```
