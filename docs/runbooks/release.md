# Release the API or a client

Ship new code from `main` to staging, check it, then ship the same code to production.

To change a secret or a stack file, use [API](deploy-api.md) or [client](deploy-client.md).

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Hotfix](#hotfix)** · **[Problems](#problems)**

```mermaid
flowchart LR
  main["main"] --> stg["prod-staging"] --> bs["Build"] --> s["Staging"]
  stg -->|"after your review"| prd["prod-current"] --> bp["Build"] --> ok{"Approval"} --> p["Production"]
```

## Before you start

- [ ] You are in a clone of [`freeCodeCamp/freeCodeCamp`](https://github.com/freeCodeCamp/freeCodeCamp), and `upstream` is the name of that remote.
- [ ] You can push to `prod-staging` and `prod-current`.
- [ ] For a client: it is not Wednesday or Saturday, 00:00 to 06:00 UTC. Client deploys stop in that window.

If only the API or only the clients changed, start only that workflow.

## 1. Staging

1. Get the newest `main`.

   ```bash
   git fetch upstream
   ```

2. Move staging to it.

   ```bash
   git push upstream upstream/main:prod-staging
   ```

3. Start the API release.

   ```bash
   gh workflow run deploy-api.yml -R freeCodeCamp/freeCodeCamp --ref prod-staging
   ```

4. Start the client release, for all languages.

   ```bash
   gh workflow run deploy-client.yml -R freeCodeCamp/freeCodeCamp --ref prod-staging
   ```

   **You see:** the cards `Deployed` and `Deployed 12 of 12 languages` in Google Chat, after about 20 minutes.\
   **If not:** go to [Problems](#problems).

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when each box is true.

- [ ] <https://www.freecodecamp.dev/status/version> shows the new commit for each part that you released.
- [ ] You can sign in on <https://www.freecodecamp.dev/learn> and submit a challenge.
- [ ] The change that you ship works.

## 3. Production

> [!WARNING]
> This changes the live site.

1. Get the commit that you tested.

   ```bash
   git fetch upstream
   ```

2. Move production to it.

   ```bash
   git push upstream upstream/prod-staging:prod-current
   ```

3. Start the API release.

   ```bash
   gh workflow run deploy-api.yml -R freeCodeCamp/freeCodeCamp --ref prod-current
   ```

4. Start the client release.

   ```bash
   gh workflow run deploy-client.yml -R freeCodeCamp/freeCodeCamp --ref prod-current
   ```

5. Wait for the card `WAITING: approve the deploy`. A member of `dev-team` opens the run, clicks **Review deployments**, selects the environment, and clicks **Approve and deploy**. Approve the API before the clients.

   **You see:** the cards `Deployed` and `Deployed 12 of 12 languages`.\
   **If not:** go to [Problems](#problems).

6. Open <https://www.freecodecamp.org/status/version>, then sign in and submit a challenge.

   **If it does not work:** do the [Rollback](#rollback).

## Rollback

> [!CAUTION]
> Run each command once. A second rollback brings the bad release back.

This goes back one deploy. An update that fails rolls back without you.

1. Roll back the part that is bad. For staging, use `stg` in place of `prd`.

   The API:

   ```bash
   docker --context vultr service rollback prd-api_svc-api-alpha
   docker --context vultr service rollback prd-api_svc-api-bravo
   ```

   The English client:

   ```bash
   docker --context vultr service rollback prd-client-eng_web
   ```

2. Open <https://www.freecodecamp.org/status/version>.

   **You see:** the old version.\
   **If not:** the last deploy was not the bad release. Revert the change on `main` and release again.

3. Revert the bad change on `main`. If you do not, the next release ships it again.

<details>
<summary>Roll back the other 11 client languages</summary>

```bash
docker --context vultr service rollback prd-client-chn_web
docker --context vultr service rollback prd-client-cnt_web
docker --context vultr service rollback prd-client-esp_web
docker --context vultr service rollback prd-client-ger_web
docker --context vultr service rollback prd-client-ita_web
docker --context vultr service rollback prd-client-jpn_web
docker --context vultr service rollback prd-client-por_web
docker --context vultr service rollback prd-client-ukr_web
docker --context vultr service rollback prd-client-swa_web
docker --context vultr service rollback prd-client-kor_web
docker --context vultr service rollback prd-client-ara_web
```

</details>

**How long an old release stays:** the registry cleanup keeps the last 10 images of each app, and each image from the last 7 days. R2 deletes a client release after 60 days.

## Hotfix

Use this when `main` has changes that are not ready for production.

1. Make a branch from `prod-current`, with only the fix.
2. Merge it into `prod-staging`. Do [Staging](#1-staging) from step 3, then the [Review](#2-review).
3. Merge it into `prod-current`. Do [Production](#3-production) from step 3.
4. Merge the fix into `main`.

You cannot deploy from the hotfix branch: staging accepts only `prod-staging` and `main`, and production accepts only `prod-current`.

## Problems

| You see | Do this |
| --- | --- |
| `non-fast-forward` after `git push` | The branch has a commit that is not in yours, such as a hotfix. Merge that commit into `main`, then push again. Do not force the push. |
| `housekeeping window` | Click **Re-run failed jobs** after 06:00 UTC. The build is saved. |
| `unknown, the rollout may still run` | Read the state with the command below. When it is not `updating`, click **Re-run failed jobs**. |
| `not found; run the stack deploy runbook` | The stack does not exist. [Create the client stack](deploy-client.md#create-a-stack), or [deploy the API](deploy-api.md). |
| Fewer than 12 languages | The card names each language that failed. The others are live. Release that language again. |
| A re-run finds no release artifact | GitHub keeps it for 7 days. Start a new run. |
| `does not have a previous spec` | The service has nothing to go back to. Revert the change on `main` and release again. |

Read the state of an update:

```bash
docker --context vultr service inspect --format '{{json .UpdateStatus}}' prd-client-eng_web
```

<details>
<summary>Workflow options</summary>

Add an option to the end of the `gh workflow run` command.

| Option | Workflow | Default | Use |
| --- | --- | --- | --- |
| `-f target_language=espanol` | Client | `all` | Release one language. The names are in [Languages](deploy-client.md#languages). |
| `-f api_log_lvl=info` | API | `debug` | Set the log level: `debug`, `info` or `warn`. |
| `-f show_upcoming_changes=true` | Both | `false` | Show certifications and challenges that are not public. |

</details>
