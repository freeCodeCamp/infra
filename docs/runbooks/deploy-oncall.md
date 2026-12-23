# Deploy the oncall stack

Change a scheduled job, a deploy hook or a secret of the oncall stack, then deploy it.

One stack serves staging and production, so there is no staging step. No workflow deploys it: a merge changes nothing live.

**[Change](#1-change)** → **[Review](#2-review)** → **[Deploy](#3-deploy)** · **[Rollback](#rollback)** · **[First deploy](#first-deploy)** · **[Problems](#problems)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] No API, client, News or Socrates deploy is in progress. They all call this stack.
- [ ] You are in the root of `infra`.

To change a Chat webhook, use [Rotate credentials](rotate-credentials.md#chat-webhooks).

## 1. Change

Do the row that you need.

| To change | Do this |
| --- | --- |
| A schedule or an image | Edit `docker/swarm/stacks/oncall/stack-oncall.yml`. A schedule has 6 fields, seconds first, in UTC. |
| A script or a hook file | Edit the file. Then increase the suffix of its `name:` under `configs:` in `stack-oncall.yml`, for example `_v2` to `_v3`. |
| A secret | Run the first command below. Then change the [other copy](../guides/oncall.md#secrets) of the value. |

```bash
sops edit ../infra-secrets/docker/oldeworld/oncall.enc.env
```

If you changed a script or a hook file, test it:

```bash
sh docker/swarm/stacks/oncall/scripts/test.sh
```

**You see:** `all checks passed`.

## 2. Review

> [!IMPORTANT]
> Stop here. The next step changes the jobs and the deploy hooks of staging and production together.

- [ ] Each script or hook file that you changed has a new suffix.
- [ ] If you changed `deploy_service.sh`, the [Swarm test](../guides/oncall.md#test-a-script) passes.
- [ ] Your change is on `main`, and your checkout has it. The deploy reads your files.

## 3. Deploy

> [!WARNING]
> This changes the live stack.

1. Deploy. Do not add `--detach=false` here: `svc-watchdog-vxlan` runs once and stops, so the command can wait forever.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/oncall.enc.env 'docker --context vultr stack deploy --with-registry-auth -c docker/swarm/stacks/oncall/stack-oncall.yml oncall'
   ```

2. Check the services.

   ```bash
   docker --context vultr service ls --filter name=oncall_
   ```

   **You see:** `1/1` for `svc-webhook`, `svc-chat-relay` and `svc-cronjob`.\
   **If not:** wait a minute and look again, then go to [Problems](#problems).

3. If you deleted a service from the stack file, remove it. A stack deploy does not remove it.

   ```bash
   docker --context vultr service rm oncall_<service>
   ```

4. If you changed a schedule, check that the scheduler has it.

   ```bash
   docker --context vultr service logs --raw oncall_svc-cronjob
   ```

   **You see:** an `Add cronjob` line for each scheduled job.

5. **If an old `GITHUB_DISPATCH_TOKEN` leaked,** revoke it in GitHub.
6. If you changed a secret, commit and push the file in `infra-secrets`.

## Rollback

1. Put the last good files back in your checkout. Put an old secret back with `sops edit`.
2. Do [Deploy](#3-deploy) again.

If the deploy hooks are down and you cannot wait, roll back that service first.

> [!CAUTION]
> Run this command once. A second rollback brings the bad version back. Do not use it for a scheduled job.

```bash
docker --context vultr service rollback oncall_svc-webhook
```

## First deploy

A new Swarm does not have the two Chat secrets that the stack needs. Create both, then do [Deploy](#3-deploy). Use the names under `secrets:` in `stack-oncall.yml`.

```bash
sops exec-env ../infra-secrets/docker/oldeworld/oncall.enc.env 'printf %s "$GOOGLE_CHAT_WEBHOOK" | docker --context vultr secret create oncall_chat_webhook_v2 -'
```

```bash
op read --account freecodecamp.1password.com op://Infra-IaC-ESO/o11y-google-chat-drill-webhook/credential | docker --context vultr secret create oncall_chat_webhook_drill_v2 -
```

## Problems

| You see | Do this |
| --- | --- |
| The deploy stops at a config | You changed a file and kept its name. Increase the suffix in `stack-oncall.yml`. |
| The deploy stops at a variable, such as `DEPLOY_STG_SECRET` | The secrets file has no value for that name. Add it. |
| The deploy stops at a secret | Create it: [First deploy](#first-deploy). |
| A service stays at `0/1` | Read its error: `docker --context vultr service ps --no-trunc oncall_svc-webhook`, then `docker --context vultr service logs --since 15m oncall_svc-webhook` |
| A deploy workflow gets `403` | The hook and GitHub have different values: [Secrets](../guides/oncall.md#secrets). |
| A permission error on `/home/freecodecamp/.docker` | Run the two commands below. |

```bash
ssh freecodecamp@ops-vm-swarm-mgr-1 sudo chown -R freecodecamp:freecodecamp /home/freecodecamp/.docker
ssh freecodecamp@ops-vm-swarm-mgr-1 sudo chmod -R u+w /home/freecodecamp/.docker
```
