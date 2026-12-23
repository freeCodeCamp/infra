# Oncall stack

The Docker stack that starts scheduled jobs, deploys new images and watches the Swarm. It runs on the manager. Only `svc-watchdog-vxlan` runs on each node.

```mermaid
flowchart LR
  gha["Deploy workflows"] --> hook["svc-webhook"]
  hook -->|"API and clients"| swarm["Swarm services"]
  hook -->|"News and Socrates"| gantry["Gantry"]
  gantry --> swarm
  gantry --> relay["svc-chat-relay"] --> chat["Google Chat"]
  cron["svc-cronjob"] --> disp["Dispatchers"] --> gh["GitHub workflows"]
  cron --> wd["Watchdogs"]
  disp -.->|"on a problem"| chat
  wd -.->|"on a problem"| chat
```

**[Services](#services)** · **[Watchdogs](#watchdogs)** · **[Deploy hooks](#deploy-hooks)** · **[Secrets](#secrets)** · **[Chat messages](#chat-messages)** · **[Logs](#logs)** · **[Test a script](#test-a-script)** · **[Limits](#limits)**

| Task | Go to |
| --- | --- |
| Change a job, a hook or a secret | [Deploy the oncall stack](../runbooks/deploy-oncall.md) |
| Replace a Chat webhook | [Rotate credentials](../runbooks/rotate-credentials.md#chat-webhooks) |

## Services

All times are UTC. The stack file is [`stack-oncall.yml`](../../docker/swarm/stacks/oncall/stack-oncall.yml).

| Service | What it does | When |
| --- | --- | --- |
| `svc-cronjob` | Starts the scheduled jobs | Always on |
| `svc-webhook` | Receives the [deploy hooks](#deploy-hooks) | Always on |
| `svc-chat-relay` | Posts the Gantry results to Chat | Always on |
| `svc-dispatch-news-eng` | Starts the English News deploy | Every 3 hours, minute 5 |
| `svc-dispatch-housekeeping` | Starts the [housekeeping](ansible.md) workflow | Wed and Sat, 01:30 |
| `svc-dispatch-docr-gc` | Starts the registry cleanup workflow | Wed and Sat, 03:30 |
| `svc-watchdog-news` | Reports old English News | Each hour, minute 50 |
| `svc-watchdog-swarm` | Reports a service or a node that is not healthy | Every 30 minutes |
| `svc-watchdog-vxlan` | Reports a stray overlay device | Each hour, minutes 5 and 35 |

### Maintenance window

The window is Wed and Sat, 00:00 to 06:00 UTC.

- **News** does not start in the window. If the last News run failed, the dispatcher posts a warning.
- **Housekeeping and registry cleanup** start only in the window. To run one at another time, start its workflow in GitHub with `window_check` off.
- **The registry** is read-only during its cleanup. The cleanup waits up to 60 minutes for pushes to finish, then skips. It cannot see `exam-platform`: if a release there fails to push, run the release again later.

A dispatcher sends its request once. If GitHub refuses it, the dispatcher posts to Chat and does not try again.

## Watchdogs

| Watchdog | Posts when | Repeats | Quiet on Wed and Sat |
| --- | --- | --- | --- |
| `svc-watchdog-news` | The [News feed](https://www.freecodecamp.org/news/rss.xml) is more than 5 hours old | Every 6 hours | 00:00 to 08:00 |
| `svc-watchdog-news` | It cannot read the feed | Each hour | 00:00 to 08:00 |
| `svc-watchdog-swarm` | A service is below its target, or a node rejected 3 or more tasks in 15 minutes | Every 30 minutes | 00:00 to 06:00 |
| `svc-watchdog-vxlan` | A node has a stray overlay device: [Fix a host](../runbooks/fix-host.md) | Every 30 minutes | Never quiet |

`svc-watchdog-swarm` does not report a service while its update or rollback is less than 25 minutes old. This is the time limit of a deploy hook. It does not check the scheduled jobs.

## Deploy hooks

The address is `https://swarm-wh-vultr.<tailnet>.ts.net`. Each call sends its secret in the header `X-Webhook-Secret`.

| Hook | Used by | What it does | Time limit |
| --- | --- | --- | --- |
| `/hooks/deploy-stg`, `/hooks/deploy-prd` | API and client workflows | Sets one service to one exact image | 1500 s |
| `/hooks/run-gantry` | News and Socrates production workflows | Updates the named services to the newest image of their tag | 330 s |
| `/hooks/run-gantry-stg` | Socrates staging workflow | Updates only Socrates staging. It ignores the body. | 330 s |

A hook does not change a secret or a stack file, and it does not create a service. For those, use the deploy page of the app.

Gantry has no schedule of its own. If a `run-gantry` or `run-gantry-stg` call fails, the old image stays until the next call. Run the workflow again.

| Answer | Meaning | Do this |
| --- | --- | --- |
| `200` | The update is complete, or the service already runs that image | Nothing |
| `403` | The secret is wrong | Compare the [two copies](#secrets) |
| `500`, `refused:` | A field is wrong, or the service is in the other environment | Correct the workflow input |
| `500`, `not found; run the stack deploy runbook` | The service does not exist | Deploy the stack of the app from your laptop |
| `500`, `ended in state` | The update rolled back or paused | Read the logs of the service |
| `500`, `result unknown` or `still runs` | The update can still be in progress | Read its state before you try again |

To read the state: `docker --context vultr service inspect --format '{{json .UpdateStatus}}' <service>`

<details>
<summary>Fields of a <code>deploy-stg</code> or <code>deploy-prd</code> call</summary>

The body is JSON.

| Field | API | Client |
| --- | --- | --- |
| `service` | `<env>-api_svc-api-alpha` or `<env>-api_svc-api-bravo` | `<env>-client-<lang>_web` |
| `image` | `<repository>@sha256:<digest>` | The same |
| `version` | The image tag, for example `abc1234-20261216-1200` | The same |
| `log_level` | `debug`, `info` or `warn` | Empty |
| `release` | Empty | `<env>-release-<run>-<attempt>` |
| `release_sha256` | Empty | The sha256 of the release archive |

The repository must be the one that the service runs now.

</details>

<details>
<summary>Call a hook from a new workflow</summary>

Copy the steps of [`deploy-eng.yml`](https://github.com/freeCodeCamp/news/blob/main/.github/workflows/deploy-eng.yml) in `news`. The job needs:

- The permission `id-token: write`.
- The variables `TS_WIF_CLIENT_ID` and `TS_WIF_AUDIENCE`, from a Tailscale OIDC credential with the tag `tag:ci`.
- The secret `WEBHOOK_HOST`, and `WEBHOOK_SECRET` for `run-gantry` and `run-gantry-stg`, or `DEPLOY_HOOK_SECRET` for `deploy-*`.
- A `curl --max-time` above the time limit of the hook, and a `timeout-minutes` above that.

</details>

<details>
<summary>Call <code>run-gantry</code> by hand</summary>

> [!CAUTION]
> Always name the service. An empty filter updates every service in the Swarm.

1. Connect to the manager.

   ```bash
   ssh freecodecamp@ops-vm-swarm-mgr-1
   ```

2. Run this alone. Then paste the value of `WEBHOOK_SECRET`, and press Enter. The terminal does not show it.

   ```bash
   read -rs WEBHOOK_SECRET
   ```

3. Call the hook.

   ```bash
   curl -X POST http://localhost:9889/hooks/run-gantry -H "Content-Type: application/json" -H @<(printf 'X-Webhook-Secret: %s\n' "$WEBHOOK_SECRET") -d '{"GANTRY_SERVICES_FILTERS":"name=<stack>_<service>"}'
   ```

4. Close the connection. The shell then forgets the secret.

   ```bash
   exit
   ```

</details>

## Secrets

These are in `../infra-secrets/docker/oldeworld/oncall.enc.env`. When you change one, change its other copy too.

| Name | Opens | Other copy |
| --- | --- | --- |
| `DEPLOY_STG_SECRET` | `/hooks/deploy-stg`, `/hooks/run-gantry-stg` | `DEPLOY_HOOK_SECRET` in the environments `stg-api` and `stg-clients` of `freeCodeCamp/freeCodeCamp`. `WEBHOOK_SECRET` in the environment `stg-socrates` of `socrates`. |
| `DEPLOY_PRD_SECRET` | `/hooks/deploy-prd` | `DEPLOY_HOOK_SECRET` in the environments `prd-api` and `prd-clients` |
| `WEBHOOK_SECRET` | `/hooks/run-gantry` | `WEBHOOK_SECRET` in the environments `prd-news` of `news` and `prd-socrates` of `socrates` |
| `GITHUB_DISPATCH_TOKEN` | The scheduled GitHub workflows | None. It is a fine-grained token of the bot account, with Actions read and write on `news` and `infra` only. |
| `GOOGLE_CHAT_WEBHOOK` | The Chat space | The Docker secret `chat_webhook`: [Rotate credentials](../runbooks/rotate-credentials.md#chat-webhooks) |

Use a different value for each secret, so that a staging secret cannot open production.

A person with Docker access on the manager can read all of these. Replace them when you remove that access.

The stack also has the Docker secret `chat_webhook_drill`, for the drill space. No service uses it now. To test a new watchdog, give its test service this secret with the target `chat_webhook`.

## Chat messages

Each message is one card. Its icon is ✅ for ok, ⚠️ for a warning and 🔴 for a failure. [`chat.sh`](../../.github/actions/notify-chat/chat.sh) makes every card, for this stack and for the GitHub workflows. Do not post in another format.

Gantry posts only when it updated a service or failed. The subject is `webhook`.

## Logs

```bash
docker --context vultr service logs --since 3h oncall_svc-watchdog-swarm
```

For a job that runs only on Wed and Sat, use `--since 96h`. The same logs are in VictoriaLogs:

```text
_time:24h host:ops-vm-swarm-mgr-1 "swarm-check-next: checked"
```

| In the log | Meaning |
| --- | --- |
| `swarm-check-next: checked <n> services` | `svc-watchdog-swarm` did a check |
| `chat: no webhook in /run/secrets/chat_webhook, message not sent` | The Docker secret is missing or empty |
| `chat: Google Chat rejected the card` | The sender tried again as text |
| `chat: Google Chat rejected the message` | Nothing arrived in Chat |

## Test a script

Run the second test only if you changed `deploy_service.sh`. It needs Docker on your laptop and takes about 5 minutes.

```bash
sh docker/swarm/stacks/oncall/scripts/test.sh
bash docker/swarm/stacks/oncall/scripts/swarm-test.sh
```

Keep `swarm-test.sh` equal to the live Swarm: the update and rollback settings of `stack-api.yml`, and the Docker version of the nodes.

## Limits

- Gantry uses the registry login in `/home/freecodecamp/.docker/config.json` on the manager. If that login expires, it cannot update private images.
- Do not add a scheduled image prune. It breaks image pulls that run at the same time ([moby#53321](https://github.com/moby/moby/issues/53321)). Gantry and housekeeping remove old images.
