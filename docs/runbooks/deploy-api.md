# Change an API secret

Change a secret on staging, check it, then change it on production. The API code stays the same.

To ship new code, use [Release](release.md).

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Problems](#problems)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] No [API release](https://github.com/freeCodeCamp/freeCodeCamp/actions/workflows/deploy-api.yml) is in progress.
- [ ] You are in the root of `infra`.

If you changed `stack-api.yml` and no secret, start at step 2.

## 1. Staging

1. Change the secret.

   ```bash
   sops edit ../infra-secrets/docker/oldeworld/api-stg.enc.env
   ```

2. Read the version that runs now.

   ```bash
   curl https://api.freecodecamp.dev/status/version
   ```

3. Deploy that version again, with the new secret. Replace `<version>`. If your last release set another log level, change `debug` to `info` or `warn`.

   ```bash
   DEPLOYMENT_VERSION=<version> DEPLOYMENT_ENV=staging DEPLOYMENT_TLD=dev FCC_API_LOG_LEVEL=debug sops exec-env ../infra-secrets/docker/oldeworld/api-stg.enc.env 'docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/api/stack-api.yml stg-api'
   ```

   **You see:** `verify: Service <id> converged` for each of the two services, after about 2 minutes.\
   **If not:** go to [Problems](#problems).

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when both boxes are true.

- [ ] You can sign in on <https://www.freecodecamp.dev/learn> and submit a challenge.
- [ ] The feature that uses the secret works.

## 3. Production

> [!WARNING]
> This changes the live site.

1. Change the secret.

   ```bash
   sops edit ../infra-secrets/docker/oldeworld/api-prd.enc.env
   ```

2. Read the version that runs now. It is not the staging version.

   ```bash
   curl https://api.freecodecamp.org/status/version
   ```

3. Deploy. Replace `<version>`, and the log level if yours is different.

   ```bash
   DEPLOYMENT_VERSION=<version> DEPLOYMENT_ENV=production DEPLOYMENT_TLD=org FCC_API_LOG_LEVEL=debug sops exec-env ../infra-secrets/docker/oldeworld/api-prd.enc.env 'docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/api/stack-api.yml prd-api'
   ```

   **You see:** `verify: Service <id> converged` for each of the two services.\
   **If not:** go to [Problems](#problems).

4. Sign in on <https://www.freecodecamp.org/learn> and use the feature.

   **If it does not work:** do the [Rollback](#rollback).

5. **If the old value leaked,** revoke it at its provider. After that, do not roll back to it.
6. Commit and push the secrets files in `infra-secrets`.

## Rollback

> [!CAUTION]
> Run each command once. A second rollback brings the bad secret back.

1. Roll back both services. For staging, use `stg-api`.

   ```bash
   docker --context vultr service rollback prd-api_svc-api-alpha
   docker --context vultr service rollback prd-api_svc-api-bravo
   ```

2. Put the old value back with `sops edit`. If you do not, the next deploy uses the bad one.

## Problems

| You see | Do this |
| --- | --- |
| `rollback` in the output | The new secret stopped the API, and Docker put the old one back. Read the logs, correct the secret, and deploy again. |
| `set HOME_LOCATION`, or another name | The secrets file has no value for that name. Add it. |
| `could not be accessed on a registry` | Log Docker in to the registry: [Set up your laptop](../guides/laptop-setup.md#log-in-to-the-registry). |

Read the logs:

```bash
docker --context vultr service logs --since 15m stg-api_svc-api-alpha
```
