# Oncall Stack

Docker Swarm stack configuration for housekeeping and automated maintenance services.

## Overview

The Oncall stack provides automated maintenance and monitoring services including task scheduling and service updates.

## Components

| Service                       | Purpose                                                          |
| ----------------------------- | ---------------------------------------------------------------- |
| **svc-cronjob**               | Swarm cronjob scheduler (manages scheduled tasks)                |
| **svc-update**                | Gantry service updater (auto-updates tagged services)            |
| **svc-webhook**               | Webhook receiver (triggers instant Gantry updates via HTTP)      |
| **svc-chat-relay**            | Posts Gantry notices to Google Chat as one standard card         |
| **svc-dispatch-news-eng**     | Starts the news `deploy-eng.yml` workflow every 3 hours          |
| **svc-dispatch-housekeeping** | Starts the infra `ansible--housekeeping.yml` workflow Wed/Sat    |
| **svc-dispatch-docr-gc**      | Starts the infra `docr--garbage-collection.yml` workflow Wed/Sat |
| **svc-watchdog-news**         | Posts to Google Chat when the English news site is stale         |
| **svc-watchdog-swarm**        | Posts to Google Chat when a service or a node is not healthy     |
| **svc-watchdog-vxlan**        | Posts to Google Chat when a node has a stray overlay device      |

## Architecture

```
Cronjob Scheduler → Scheduled Tasks
Service Updater → Auto-update tagged services
Webhook Receiver → On-demand Gantry updates (via GHA)
Dispatchers → GitHub workflow_dispatch (news deploys, housekeeping, DOCR garbage collection)
Watchdog → news RSS lastBuildDate → Google Chat when stale
Gantry (cron and webhook) → Chat relay → Google Chat
    ↓
All services → json-file logging (local, rotated)
```

## Prerequisites

- Docker Swarm cluster initialized
- Docker credentials at `~/.docker/config.json` on manager node

## Configuration

### Gantry Auto-Update Service

**Authentication Requirements:**

- Uses host Docker credentials from `/home/freecodecamp/.docker/config.json`
- Requires `--with-registry-auth` (set via `GANTRY_UPDATE_OPTIONS`) to propagate credentials to worker nodes
- Credentials must be valid and updated if expired

**Directory Requirements:**

- Mount `/home/freecodecamp/.docker:/root/.docker` as **writable** (buildx needs write access)
- Ensure `/home/freecodecamp/.docker/buildx/` directory exists on manager node

### Environment Variables

Export these 4 variables before `docker stack deploy`. Container logs use the local `json-file` driver (rotated 10m × 3, compressed) — no logging credentials needed.

| Variable                | Used by     | Value                                                                                                          |
| ----------------------- | ----------- | -------------------------------------------------------------------------------------------------------------- |
| `WEBHOOK_SECRET`        | svc-webhook | Shared secret for `/hooks/run-gantry`. Same value as the GHA secret.                                           |
| `DEPLOY_STG_SECRET`     | svc-webhook | Secret for `/hooks/deploy-stg`. Same value as `DEPLOY_HOOK_SECRET` of `stg-api` and `stg-clients`.             |
| `DEPLOY_PRD_SECRET`     | svc-webhook | Secret for `/hooks/deploy-prd`. Same value as `DEPLOY_HOOK_SECRET` of `prd-api` and `prd-clients`.             |
| `GITHUB_DISPATCH_TOKEN` | dispatchers | Fine-grained PAT of the bot account. Actions read/write on `news` and `infra` only.                            |

Use a different value for each of the 3 webhook secrets. A staging secret must not open a production hook.

Anyone with Docker access on the manager can read these values with `docker service inspect`. Rotate a value after you remove such access.

### Chat Webhook Secrets

The Google Chat webhooks are external Docker secrets, not variables. Create them before the first deploy, as in [Deployment](#deployment) step 4.

| Secret               | Swarm name                     | Used by                       | Value                                                                             |
| -------------------- | ------------------------------ | ----------------------------- | --------------------------------------------------------------------------------- |
| `chat_webhook`       | `oncall_chat_webhook_v2`       | dispatchers, watchdogs, relay | Google Chat webhook URL. Same space as the housekeeping reports.                  |
| `chat_webhook_drill` | `oncall_chat_webhook_drill_v2` | no service                    | Webhook URL of the drill space (1Password item `o11y-google-chat-drill-webhook`). |

No service uses `chat_webhook_drill` now. To test a new watchdog beside the production one, give the test service this secret with the target `chat_webhook`, so that it posts to the drill space only.

`scripts/lib.sh` reads the URL from `/run/secrets/chat_webhook`. If the file is missing or empty, the script logs `chat: no webhook in /run/secrets/chat_webhook, message not sent` and posts nothing. `curl` gets the URL on stdin. `svc-watchdog-swarm` and `svc-chat-relay` have no `curl`, so they post with `wget`, and the URL is a `wget` argument while it runs. Anyone who can see the processes on the manager can see it; such a person can also read the secret.

`docker service inspect` does not show a secret value. A service that had `GOOGLE_CHAT_WEBHOOK` before can still show the old value under `PreviousSpec` until its next update.

A Docker secret cannot change. To change a value, see [Rotate a Chat Webhook](#rotate-a-chat-webhook).

### Swarm Config Names

Swarm configs are immutable. When you change `run_gantry.sh`, `deploy_service.sh`, `hooks-relay.json`, a file in `scripts/` or `.github/actions/notify-chat/chat.sh` (the config `scripts_chat`), increase the version suffix of its `name:` in `stack-oncall.yml` (for example `oncall_scripts_lib_v1` → `oncall_scripts_lib_v2`). If you do not, `docker stack deploy` fails. The config `hooks_json` is named `oncall_hooks_json_v2`. When you change `hooks.json`, increase its suffix.

### Dispatchers

GitHub `schedule` triggers start late or do not start at all (observed since 2026-08-26). The dispatchers start the time-critical workflows from this stack. Each dispatcher sends one `POST /repos/<repo>/actions/workflows/<file>/dispatches` request to the GitHub API. It does not retry this request, because a retry can start a second run.

| Service                     | Schedule (UTC)   | Window policy |
| --------------------------- | ---------------- | ------------- |
| `svc-dispatch-news-eng`     | `0 5 */3 * * *`  | `avoid`       |
| `svc-dispatch-housekeeping` | `0 30 1 * * 3,6` | `require`     |
| `svc-dispatch-docr-gc`      | `0 30 3 * * 3,6` | `require`     |

The maintenance window is Wed/Sat 00:00–06:00 UTC. `scripts/lib.sh` defines it once.

- `avoid`: inside the window, the dispatcher starts nothing. If the last completed run on the branch failed or was cancelled, the first skip of the window (00:00–03:00 UTC) posts a warning to Google Chat.
- `require`: outside the window, the dispatcher refuses and posts to Google Chat.

The dispatcher posts to Google Chat when the API refuses the request or when a variable is missing. The housekeeping workflow also checks its own start time. It refuses to run outside the window unless you start it with `window_check=false`.

The DOCR garbage collection workflow makes the registry read-only while it runs. It starts only on Wed/Sat 00:00–05:10 UTC. This leaves at least 55 minutes before the 06:05 news deploy. Past runs took 5–26 minutes. It waits up to 60 minutes for DOCR push and cleanup runs in other repos to finish, then skips. It posts each result to Google Chat. To start it outside the window, use `window_check=false`.

The workflow does not wait for `exam-platform` releases. That repo is private, and the workflow token cannot read its runs. If an `exam-platform` release fails to push during a collection, run the release again after the collection ends.

### Freshness Watchdog

`svc-watchdog-news` runs every hour at minute 50. It reads `<lastBuildDate>` from `https://www.freecodecamp.org/news/rss.xml`.

- Limit: 5 hours. The feed is stale when its build date is older than the limit.
- Posts: the first hour past the limit, then every 6 hours while the feed stays stale.
- Quiet hours: Wed/Sat 00:00–08:00 UTC. The first check after quiet hours posts if the feed is stale.
- The watchdog also posts when it cannot read the feed or the date.

### Swarm Watchdogs

`svc-watchdog-swarm` runs on the manager every 30 minutes. It runs `scripts/swarm-check-next.sh`, mounted as `swarm-check.sh`, reads again after 60 seconds, and posts each finding that stays.

- It finds services below their target, and nodes with 3 or more rejected tasks in the last 15 minutes.
- A service below its target is not a finding while its update or rollback is in progress (`updating` or `rollback_started`) and started less than 15 minutes ago. A rollout of a stack thus does not post.
- A service below its target is a finding when its update is paused, rolled back or completed, when it was never updated, or when its update started 15 or more minutes ago.
- A service at its target is not a finding, whatever its update state.
- It does not check cron services or jobs.
- It posts on each run while the finding stays.
- Each run logs `swarm-check-next: checked <n> services`. See [Querying Logs](#querying-logs).
- Quiet hours: Wed/Sat 00:00–06:00 UTC. Housekeeping restarts nodes in this window, and its [Swarm checks](ansible.md#housekeeping-workflow) report on the run.

`ansible/tasks/verify-swarm-services.yml` runs `scripts/swarm-check.sh`. `ansible/play-swarm--verify.yml` and the housekeeping Swarm checks use this task file. It finds each service below its target, also while its update is in progress.

`svc-watchdog-vxlan` runs on each node at minutes 5 and 35, on the host network. It posts when the node has a [stray overlay device](docker-swarm.md#stray-overlay-device) on two reads, 5 seconds apart. A stray device on `ingress` does not reduce the task count, so `svc-watchdog-swarm` does not find it.

### Google Chat Notifications

Every message from this stack and from the GitHub workflow notifiers is one card (`cardsV2`):

```text
<icon> <source>                 ← header title
<subject>                       ← header subtitle
**<summary>**                   ← section text, in bold
<detail lines>                  ← warn and fail only
[ <label> ]                     ← one button to the link
```

- Icon: ✅ ok, ⚠️ warn, 🔴 fail.
- The link is optional. With no link, the card has no button. The GitHub workflows always link the run.
- Only a GitHub workflow sends detail lines.
- `fallbackText` is `<icon> <source> · <subject> · <summary>`. The phone notification shows it.
- The header is plain text. The section text escapes `&`, `<` and `>`, each detail line starts on a new line, and two spaces in a row stay two spaces.
- If Google Chat rejects the card, the sender posts the same message once more as text: `<icon> *<source>* · <subject> · <summary> · <link|label>`, then the detail lines of a GitHub workflow. The log shows `chat: Google Chat rejected the card (<reason>), sending text`. If Chat also rejects the text, the log shows `chat: Google Chat rejected the message (<reason>)`, and the script continues. The reason is `HTTP <code>` from `curl`, or `wget exit <n>` from `svc-watchdog-swarm` and `svc-chat-relay`.
- `.github/actions/notify-chat/chat.sh` makes the card. `scripts/chat.sh` is a link to it, and the stack mounts it as the config `scripts_chat`. `scripts/lib.sh` (`chat_notify`) and `.github/actions/notify-chat` use it. Do not post to Google Chat in a different format.

Gantry sends its notifications to `svc-chat-relay` (`http://svc-chat-relay:9000/hooks/gantry`). The relay makes the standard card and posts it to the webhook in the secret `chat_webhook`. The subject is `hourly` for the cron run and `webhook` for a run from `/hooks/run-gantry`. Gantry posts only when it updates a service or when an update fails (`GANTRY_NOTIFICATION_CONDITION=on-change`). The `fallbackText` of two relay cards:

```text
✅ gantry · webhook · 1 service(s) updated: prd-news_svc-eng
🔴 gantry · hourly · 1 service(s) update failed: prd-news_svc-eng; 1 service(s) rollback failed: prd-news_svc-eng
```

`svc-chat-relay` publishes no port. Only services on the `oncall_default` network can reach it.

### Tests

```bash
sh docker/swarm/stacks/oncall/scripts/test.sh
```

`test.sh` runs the scripts against fake `docker` commands. Before you merge a change to `deploy_service.sh`, also run `swarm-test.sh`. It starts a throwaway `docker:dind` swarm with one service. The service has the update and rollback settings of the live API services and a shorter healthcheck. The test runs `deploy_service.sh` through a rollout, a repeat request and a rollback. It takes about 5 minutes and needs Docker on your machine.

```bash
bash docker/swarm/stacks/oncall/scripts/swarm-test.sh
```

If you change the update or rollback settings in `stack-api.yml`, change them in `swarm-test.sh` too. If you upgrade Docker on the Swarm nodes, change the `docker:dind` tag in `swarm-test.sh` to the same version.

### Webhook Configuration

- Set `WEBHOOK_SECRET` env var to a strong random string (shared with GHA secrets)
- Port 9889 is exposed on the host; reverse proxy with Nginx (out of scope)
- Hook endpoints: `/hooks/run-gantry`, and `/hooks/deploy-stg` and `/hooks/deploy-prd` (see [Deploy Hooks](#deploy-hooks))

### Logging Configuration

All services log to the local Docker `json-file` driver, rotated per node:

- **Rotation**: `max-size=10m`, `max-file=3`, `compress=true`
- **Scope**: logs stay on the node running the task; inspect with `docker service logs oncall_<svc>`. Fluent Bit also sends the container logs of the manager to VictoriaLogs; see [Querying Logs](#querying-logs).

## Deployment

**Who:** an operator with the `infra-secrets` age key, 1Password access and Tailscale access to the manager. The commands need `sops` and `op`, so an agent cannot run them.

**When:** after a change to a file in this directory. No workflow deploys this stack, so a push does not change the live stack. A first deploy and an update use the same command.

1. Start Tailscale. The manager names resolve only on the tailnet.
2. On a new machine, create the context once:

   ```bash
   docker context create vultr --docker host=ssh://freecodecamp@ops-vm-swarm-mgr-1
   ```

3. If you changed a config file, increase its version first. See [Swarm Config Names](#swarm-config-names).
4. Create the Chat webhook secrets. Do not run this block for a new secret name before `oncall.env.enc` and the 1Password item hold the new URL. The block does not replace a secret that exists. If a secret got an old URL, increase its suffix again (see [Rotate a Chat Webhook](#rotate-a-chat-webhook)). From the repository root, run this block. It creates each secret only when it does not exist, so you can run it before each deploy. The values go from `sops` and `op` straight into `docker secret create`, and the block shows no value. `op` reads the drill webhook from the `freecodecamp.1password.com` account and asks you to approve the read in 1Password.

   ```bash
   (
     set -euo pipefail
     if ! docker --context vultr secret inspect oncall_chat_webhook_v2 >/dev/null 2>&1; then
       sops decrypt --input-type dotenv --output-type dotenv \
         ../infra-secrets/docker/oldeworld/oncall.env.enc |
         sed -n 's/^GOOGLE_CHAT_WEBHOOK=//p' |
         docker --context vultr secret create oncall_chat_webhook_v2 -
     fi
     if ! docker --context vultr secret inspect oncall_chat_webhook_drill_v2 >/dev/null 2>&1; then
       op read --account freecodecamp.1password.com \
         op://Infra-IaC-ESO/o11y-google-chat-drill-webhook/credential |
         docker --context vultr secret create oncall_chat_webhook_drill_v2 -
     fi
   )
   ```

5. From the repository root, run this block. The block decrypts the variables into a subshell, so they are not in your shell after the command. `sops exec-env` cannot read this file, so the loop is necessary. See runbook 04, section 3.

   ```bash
   cd docker/swarm/stacks/oncall
   (
     set -eu
     secrets=$(sops decrypt --input-type dotenv --output-type dotenv \
       ../../../../../infra-secrets/docker/oldeworld/oncall.env.enc)
     while IFS= read -r line; do
       case $line in '' | '#'*) continue ;; esac
       export "$line"
     done <<< "$secrets"
     docker --context vultr stack deploy -c stack-oncall.yml oncall
   )
   ```

6. Check the services. `svc-webhook`, `svc-chat-relay` and `svc-cronjob` show `1/1`:

   ```bash
   docker --context vultr service ls --filter name=oncall_
   ```

7. Check the scheduler. Each scheduled service has an `Add cronjob` line: `svc-dispatch-docr-gc`, `svc-dispatch-housekeeping`, `svc-dispatch-news-eng`, `svc-update`, `svc-watchdog-news`, `svc-watchdog-swarm` and `svc-watchdog-vxlan`:

   ```bash
   docker --context vultr service logs --raw oncall_svc-cronjob
   ```

`svc-watchdog-vxlan` is global and runs once at deploy, on each node. It does not retry, so a rejected task waits for its next scheduled run.

Do not add a scheduled image prune to this stack. With the containerd image store, a prune breaks the image pulls that run at the same time ([moby#53321](https://github.com/moby/moby/issues/53321)). Gantry removes the old images of the services it updates with `docker image rm`. The Wednesday and Saturday housekeeping run removes the other old images the same way, one node at a time in each group, in `play-any--update.yml`.

If the manager reports a permission error on `/home/freecodecamp/.docker`, run this on the manager (`ssh freecodecamp@ops-vm-swarm-mgr-1`):

```bash
sudo chown -R freecodecamp:freecodecamp /home/freecodecamp/.docker
sudo chmod -R u+w /home/freecodecamp/.docker
```

**Note:** The update service runs on the manager node via cronjob scheduling (managed by `svc-cronjob`).

### Rotate a Chat Webhook

1. In each Google Chat space, add one new incoming webhook for each holder below, with a dated name (for example `oncall-2026-11`). The name shows in Chat which holder posts. Keep the old webhooks until the last step.
2. Put each new URL in its holder. Copy the URL in Chat and paste it into an editor or a prompt, never into a command line:
   - Oncall stack: `GOOGLE_CHAT_WEBHOOK` in `oncall.env.enc`. Run `sops edit --input-type dotenv --output-type dotenv ../infra-secrets/docker/oldeworld/oncall.env.enc`, then commit the file in `infra-secrets`. It becomes the secret `chat_webhook`.
   - GitHub workflows: the GitHub Actions secret `GOOGLE_CHAT_WEBHOOK` of this repository. Run `gh secret set GOOGLE_CHAT_WEBHOOK -R freeCodeCamp/infra` and paste the URL at its prompt.
   - Deploy workflows: the GitHub Actions secret `GOOGLE_CHAT_WEBHOOK` of `freeCodeCamp/freeCodeCamp`. Run `gh secret set GOOGLE_CHAT_WEBHOOK -R freeCodeCamp/freeCodeCamp` and paste the URL at its prompt.
   - Alertmanager: the 1Password item `o11y-google-chat-webhook` (account `freecodecamp.1password.com`, vault `Infra-IaC-ESO`). Edit it in the 1Password app. calert reads it as `endpoint`.
   - Drill: the 1Password item `o11y-google-chat-drill-webhook` (same account and vault). Edit it in the 1Password app. calert reads it as `endpoint_drill`, and it becomes the secret `chat_webhook_drill`.
3. Make External Secrets read the 1Password items now. Then restart calert, as in runbook 19. Do not restart calert before `refreshTime` shows a time after the `annotate` command:

   ```bash
   kubectl --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml -n o11y annotate externalsecret calert-google-chat force-sync="$(date +%s)" --overwrite
   kubectl --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml -n o11y get externalsecret calert-google-chat -o jsonpath='{.status.refreshTime}{"\n"}'
   ```

4. In `stack-oncall.yml`, increase the version suffix of both secret names (for example `oncall_chat_webhook_v2` → `oncall_chat_webhook_v3`). Use the same names in the block of [Deployment](#deployment) step 4.
5. Run steps 4 and 5 of [Deployment](#deployment).
6. Remove the secrets with the previous suffix, and make sure that only the new ones stay. For example, after a move from `_v1` to `_v2`:

   ```bash
   docker --context vultr secret rm oncall_chat_webhook_v1 oncall_chat_webhook_drill_v1
   docker --context vultr secret ls --filter name=oncall_chat_webhook
   ```

7. Make each holder post under its new name:
   - Drill: send the test alerts of runbook 19.
   - Oncall stack: the chat relay posts after the next news rollout, every 3 hours.
   - GitHub workflows: the next housekeeping report, Wed/Sat 01:30 UTC.
   - Deploy workflows: the result card of the next API or client deploy, in staging or production.
   - Alertmanager: the next alert without the `drill` label.
8. Delete the old webhooks in Google Chat. The old URLs stop working. After a leak, do not wait longer than the next housekeeping report.

## GHA Integration

Trigger an on-demand Gantry update from a GitHub Actions workflow using an ephemeral Tailscale connection:

```yaml
- name: Setup and connect to Tailscale network
  uses: tailscale/github-action@064b10558093f38325e838ddea35486bdc6b1d5c # v4.4.0
  with:
    oauth-client-id: ${{ vars.TS_WIF_CLIENT_ID }}
    audience: ${{ vars.TS_WIF_AUDIENCE }}
    hostname: gha-${{ env.STACK_NAME }}-deploy-${{ github.run_id }}
    tags: tag:ci
    version: latest

- name: Wait for Tailscale Network Readiness
  run: |
    echo "Waiting for Tailscale network to be ready..."
    max_wait=60
    elapsed=0
    while [ $elapsed -lt $max_wait ]; do
      if tailscale status --json | jq -e '.BackendState == "Running"' > /dev/null 2>&1; then
        echo "Tailscale network is ready"
        break
      fi
      sleep 2
      elapsed=$((elapsed + 2))
    done
    if [ $elapsed -ge $max_wait ]; then
      echo "Tailscale network not ready after ${max_wait}s"
      exit 1
    fi

- name: Trigger deployment
  run: |
    curl --fail-with-body -sS --max-time 360 -X POST https://${{ secrets.WEBHOOK_HOST }}/hooks/run-gantry \
      -H "Content-Type: application/json" \
      -H "X-Webhook-Secret: ${{ secrets.WEBHOOK_SECRET }}" \
      -d '{"GANTRY_SERVICES_FILTERS":"name=${{ env.STACK_NAME }}_${{ env.SERVICE_NAME }}"}'
```

The hook waits for Gantry and returns its real result. The Gantry job runs with `--restart-condition none`, and `run_gantry.sh` polls its task state every 5 s (`GANTRY_JOB_POLL`). It answers 200 when the task is `Complete`, and 500 with the Gantry log when the task is `Failed`, `Rejected` or `Shutdown`. After 330 s (`GANTRY_JOB_DEADLINE`) it answers 500 with `Gantry still running after 330 s; result unknown` and leaves the job running; the job name is in the output. A wrong secret gets 403. The curl in the deploy job waits up to 360 s, so the job needs a `timeout-minutes` above 6. Roll out the callers with `--max-time 360` first (they are harmless against the old hook), then redeploy the oncall stack with the new hook; the reverse order makes every deploy job fail with curl exit 28.

**Required GHA settings:**

- The job permission `id-token: write`.
- The GitHub environment variables `TS_WIF_CLIENT_ID` and `TS_WIF_AUDIENCE`. They come from a Tailscale OIDC trust credential with the tag `tag:ci`.
- The secrets `WEBHOOK_HOST` (Tailscale hostname: `swarm-wh-vultr.<tailnet>.ts.net`) and `WEBHOOK_SECRET`.

## Deploy Hooks

The hooks `/hooks/deploy-stg` and `/hooks/deploy-prd` are for the deploy workflows of `freeCodeCamp/freeCodeCamp`. Each call updates one API or client service to an exact image digest. `deploy_service.sh` runs `docker service update` on the manager, so the workflows need no SSH.

Each hook takes its environment from `hooks.json`, not from the request. The header `X-Webhook-Secret` must match `DEPLOY_STG_SECRET` or `DEPLOY_PRD_SECRET`. The JSON body has these fields:

| Field            | API service                         | Client service                             |
| ---------------- | ----------------------------------- | ------------------------------------------ |
| `service`        | `<env>-api_svc-api-alpha` or `bravo` | `<env>-client-<lang>_web`                  |
| `image`          | `<repository>@sha256:<digest>`      | `<repository>@sha256:<digest>`             |
| `version`        | The image tag, for example `abc1234-20261216-1200` | The image tag                 |
| `log_level`      | `debug`, `info` or `warn`           | Empty                                      |
| `release`        | Empty                               | `<env>-release-<run>-<attempt>`            |
| `release_sha256` | Empty                               | The sha256 of the release archive          |

The script refuses a service of the other environment, and an image from a repository other than the one that the service runs. It refuses each value that does not match its pattern. It sets only `DEPLOYMENT_VERSION`, plus `FCC_API_LOG_LEVEL` for the API, or `CLIENT_RELEASE` and `CLIENT_RELEASE_SHA256` for a client. The other variables of the service stay as they are.

The hook answers:

- 200 when the update completes, or when the service already runs the request.
- 500 with the reason when the script refuses the request, the update rolls back or pauses, or the service does not exist. A missing service needs a stack deploy from the CLI: see [API](docker-swarm-api.md#change-a-secret-or-the-stack-file) and [Clients](docker-swarm.md#deploy-a-client-stack-from-the-cli).
- 500 with `result unknown after 1500 s` when the update runs longer than `DEPLOY_DEADLINE` (1500 s). The update continues. Read its state with `docker service inspect <service>`.
- 500 with `a rollout of this request still runs` when an earlier call for the same request has not finished.
- 403 when the secret is wrong.

A workflow that calls a hook sends the secret from the GitHub secret `DEPLOY_HOOK_SECRET` of its environment. A call to a client service can take up to 1500 s, so set the curl `--max-time` and the job `timeout-minutes` above that.

## Testing Webhook

Run from the manager node (`ssh freecodecamp@ops-vm-swarm-mgr-1`). `read -rs` takes the secret without echo, so it stays out of the shell history. The secret goes to `curl` as a header file, not as an argument, and it is not in the shell after the block:

```bash
# Trigger update for a specific service
(
  printf 'Webhook secret: '
  read -rs WEBHOOK_SECRET; echo
  curl -X POST http://localhost:9889/hooks/run-gantry \
    -H "Content-Type: application/json" \
    -H @<(printf 'X-Webhook-Secret: %s\n' "$WEBHOOK_SECRET") \
    -d '{"GANTRY_SERVICES_FILTERS":"name=<stack>_<service>"}'
)

# Invalid request (no secret — should return "Hook rules were not satisfied")
curl -X POST http://localhost:9889/hooks/run-gantry \
  -H "Content-Type: application/json" \
  -d '{}'

# Check webhook logs
docker service logs oncall_svc-webhook
```

Do not send an empty `GANTRY_SERVICES_FILTERS`. Gantry reads an empty filter as no filter and updates every service in the swarm, `stg-news` included. Always name the service.

## Querying Logs

Run these commands on the manager node. Each command shows the logs of one service:

```bash
docker service logs --since 2h oncall_svc-cronjob
docker service logs --since 2h oncall_svc-update
docker service logs --since 2h oncall_svc-webhook
docker service logs --since 2h oncall_svc-chat-relay
docker service logs --since 3h oncall_svc-dispatch-news-eng
docker service logs --since 96h oncall_svc-dispatch-housekeeping
docker service logs --since 96h oncall_svc-dispatch-docr-gc
docker service logs --since 2h oncall_svc-watchdog-news
docker service logs --since 2h oncall_svc-watchdog-swarm
```

The container logs of the manager are also in VictoriaLogs. For example, to see each run of `svc-watchdog-swarm`, run this query in the VictoriaLogs UI:

```text
_time:24h host:ops-vm-swarm-mgr-1 "swarm-check-next: checked"
```

## Maintenance

- Docker credentials must be kept current at `~/.docker/config.json`
- Update service runs on manager node (placement constraint enforced)
- Read the service logs to make sure that the scheduled tasks run
