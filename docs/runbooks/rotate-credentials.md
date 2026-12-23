# Rotate credentials

Replace a token or a webhook, and keep the services running.

| Replace | When |
| --- | --- |
| [Client R2 read token](#client-r2-read-token) | It leaked, its owner leaves the Cloudflare account, or a person with Docker access on the manager leaves |
| [Client R2 write token](#client-r2-write-token) | It leaked, or its owner leaves the Cloudflare account |
| [Chat webhooks](#chat-webhooks) | One leaked |
| [Fluent Bit sender token](#fluent-bit-sender-token) | A host gets `401` |

For a secret of one app, use its deploy page: [API](deploy-api.md), [Socrates](deploy-socrates.md), [oncall](deploy-oncall.md).

The order is always the same: make the new one, move every user to it, then delete the old one.

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), and Tailscale is on.
- [ ] The 1Password app is unlocked.
- [ ] You are in the root of `infra`.

## Client R2 read token

The client services use it to download their release. Do all the steps for staging. Then do them again for production, with `prd` and `Prd`.

> [!CAUTION]
> Do not use **Roll** on the old token. It stops at once, before the services have the new one.

1. In the Cloudflare dashboard, open **R2 object storage**. Under **Account Details**, select **Manage** next to **API Tokens**.
2. Select **Create User API token**, and create it with these values:
   - Name: `R2-User-Token-Stg-Client-Releases-Read-<year>-<month>`
   - Permission: **Object Read only**
   - **Apply to specific buckets only**: `stg-client-releases`
3. Copy the new values to the 1Password item `R2-User-Token-Stg-Client-Releases-Read`, in the vault Service-Automation. Cloudflare shows them once.
4. Deploy each of the 12 languages: [Deploy a client](deploy-client.md). The deploy reads the token from 1Password, and must print `converged` for each language.
5. Find the ID of the old token, then delete it. Wait until you are sure that you do not need a [rollback](release.md#rollback): the version before this deploy uses the old token.

   **If the old token leaked:** do not wait. Delete it on the same day, as soon as every language works. A rollback is then not possible: ship a new release.

   ```bash
   cf user tokens list
   cf user tokens delete <old token id>
   ```

## Client R2 write token

The build jobs use it to upload a release. Do all the steps for staging. Then do them again for production, with `prd` and `Prd`.

1. Create a token as in steps 1 and 2 of the [read token](#client-r2-read-token), with these values:
   - Name: `R2-User-Token-Stg-Client-Releases-Write-Build-<year>-<month>`
   - Permission: **Object Read & Write**
   - **Apply to specific buckets only**: `stg-client-releases`
2. Set the Access Key ID. Paste it when `gh` asks.

   ```bash
   gh secret set CLIENT_R2_ACCESS_KEY_ID --repo freeCodeCamp/freeCodeCamp --env stg-clients-build
   ```

3. Set the Secret Access Key. Paste it when `gh` asks.

   ```bash
   gh secret set CLIENT_R2_SECRET_ACCESS_KEY --repo freeCodeCamp/freeCodeCamp --env stg-clients-build
   ```

4. Run [`deploy-client.yml`](https://github.com/freeCodeCamp/freeCodeCamp/actions/workflows/deploy-client.yml) for one language, on the branch of the environment.

   **You see:** the step `Upload the release to R2` passes. Staging then deploys. Production waits for approval: reject it if you do not want a release.

5. When no build from before step 2 is in progress, delete the old token as in step 5 of the [read token](#client-r2-read-token).

## Chat webhooks

Each place that posts to Google Chat has its own webhook.

| Place | Where the URL is |
| --- | --- |
| Oncall stack | `GOOGLE_CHAT_WEBHOOK` in `../infra-secrets/docker/oldeworld/oncall.enc.env` |
| Workflows of `infra`, `freeCodeCamp` and `news` | GitHub secret `GOOGLE_CHAT_WEBHOOK` of each repository |
| Alerts | 1Password item `o11y-google-chat-webhook`, vault `Infra-IaC-ESO` |
| Drills | 1Password item `o11y-google-chat-drill-webhook`, vault `Infra-IaC-ESO` |

### Make the new webhooks

1. In Google Chat, add one new incoming webhook for each place. Put the year and month in its name, for example `oncall-2026-12`. Keep the old ones.
2. Put the two alert URLs in their 1Password items.
3. Set the GitHub secrets. Paste each URL when `gh` asks.

   ```bash
   gh secret set GOOGLE_CHAT_WEBHOOK --repo freeCodeCamp/infra
   ```

   ```bash
   gh secret set GOOGLE_CHAT_WEBHOOK --repo freeCodeCamp/freeCodeCamp
   ```

   ```bash
   gh secret set GOOGLE_CHAT_WEBHOOK --repo freeCodeCamp/news
   ```

4. Put the oncall URL in its file. Commit and push the file in `infra-secrets`.

   ```bash
   sops edit ../infra-secrets/docker/oldeworld/oncall.enc.env
   ```

### Move the alerts

1. Make the cluster read 1Password now, then check the time of the read. Your shell points at this cluster until you close it.

   ```bash
   export KUBECONFIG=k3s/ops-o11y-vultr/.kubeconfig.yaml
   kubectl -n o11y annotate externalsecret calert-google-chat force-sync="$(date +%s)" --overwrite
   kubectl -n o11y get externalsecret calert-google-chat -o jsonpath='{.status.refreshTime}'
   ```

   **You see:** the time of now, in UTC.\
   **If not:** wait, and run the last command again before you continue.

2. Restart calert, the service that posts the alerts.

   ```bash
   kubectl -n o11y rollout restart deploy/calert
   ```

3. [Send the test alerts](../guides/alerting.md#test-the-alert-path). They arrive in the drill space.

### Move the oncall stack

A Docker secret cannot change, so you make new ones. In this example, `_v2` is live and `_v3` is new.

1. In `docker/swarm/stacks/oncall/stack-oncall.yml`, change the names of both secrets to `_v3`.
2. Create both secrets.

   ```bash
   sops exec-env ../infra-secrets/docker/oldeworld/oncall.enc.env 'printf %s "$GOOGLE_CHAT_WEBHOOK" | docker --context vultr secret create oncall_chat_webhook_v3 -'
   op read --account freecodecamp.1password.com op://Infra-IaC-ESO/o11y-google-chat-drill-webhook/credential | docker --context vultr secret create oncall_chat_webhook_drill_v3 -
   ```

3. [Review and deploy the oncall stack](deploy-oncall.md#2-review).
4. Remove the old secrets.

   ```bash
   docker --context vultr secret rm oncall_chat_webhook_v2 oncall_chat_webhook_drill_v2
   ```

### Delete the old webhooks

> [!IMPORTANT]
> After a leak, do not wait longer than the next housekeeping report.

Delete each old webhook in Google Chat when its place has posted under the new name:

- [ ] Drills: the test alerts.
- [ ] Alerts: the next real alert.
- [ ] Oncall stack: the next News update, every 3 hours.
- [ ] `infra`: the housekeeping report, Wed and Sat after 01:30 UTC.
- [ ] `freeCodeCamp`: the next API or client deploy.
- [ ] `news`: its next message.

## Fluent Bit sender token

Every Vultr host sends its logs and metrics with this one token. It is the field `credential` of the 1Password item `o11y-fluent-bit-sender`, in the vault `Infra-IaC-ESO`. It has letters and digits only.

> [!CAUTION]
> Do not change the 1Password item in place. The cluster takes the new token within 1 hour, then refuses each host that has the old one. The refused logs are not sent again.

This page has no steps to replace the token on all hosts. The steps below repair one host that gets `401`.

1. Check that the cluster has the token.

   ```bash
   kubectl --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml -n o11y get externalsecret/vmauth-fluent-bit-sender vmuser/fluent-bit-sender
   ```

   **You see:** `SecretSynced` and `operational`.

2. From `ansible/`, install the token on the host. Replace `<host>`.

   ```bash
   ansible-playbook -i inventory/vultr.yml -i inventory/constructed.yml play-vultr--fluent-bit.yml -e variable_host=<host>
   ```

3. Read the log of the host.

   ```bash
   ssh freecodecamp@<host> sudo journalctl -u fluent-bit --since -5min --no-pager
   ```

   **You see:** no new `HTTP status=401`.
