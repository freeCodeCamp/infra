# Change a client secret or stack file

Give the client a new secret or a new `stack-client.yml`. The client code stays the same.

To ship new code, use [Release](release.md).

**[Staging](#1-staging)** → **[Review](#2-review)** → **[Production](#3-production)** · **[Rollback](#rollback)** · **[Problems](#problems)**\
**[Languages](#languages)** · **[Create a stack](#create-a-stack)** · **[Add a language](#add-a-language)**

## Before you start

- [ ] Your laptop is [set up](../guides/laptop-setup.md), Tailscale is on, and the 1Password app is unlocked.
- [ ] No [client release](https://github.com/freeCodeCamp/freeCodeCamp/actions/workflows/deploy-client.yml) is in progress.
- [ ] You are in the root of `infra`.
- [ ] For a new secret: it is in 1Password. The only client secret is the R2 read token. [Rotate credentials](rotate-credentials.md) makes a new one.

Each language is its own stack. Do English first, then each other [language](#languages).

## 1. Staging

1. Read what runs now. Keep the `grep`: it hides the R2 token.

   ```bash
   docker --context vultr service inspect stg-client-eng_web --format '{{println .Spec.TaskTemplate.ContainerSpec.Image}}{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' | grep -E '^(registry|DEPLOYMENT|CLIENT)'
   ```

   **You see:** the image, `DEPLOYMENT_VERSION`, `CLIENT_RELEASE` and `CLIENT_RELEASE_SHA256`.\
   **If not:** the stack does not exist. [Create it](#create-a-stack).

2. Deploy the same release again. Replace `<registry>`, `<version>`, `<release>` and `<sha256>`. The registry name comes after `registry.digitalocean.com/` in the image.

   ```bash
   CLIENT_LANG=eng CLIENT_PORT=5001 DEPLOYMENT_VERSION=<version> CLIENT_RELEASE=<release> CLIENT_RELEASE_SHA256=<sha256> DOCKER_REGISTRY=registry.digitalocean.com/<registry> DEPLOYMENT_TLD=dev CLIENT_ENV=stg CLIENT_BUCKET=stg-client-releases CLIENT_R2_ENDPOINT='op://Service-Automation/R2-User-Token-Stg-Client-Releases-Read/Endpoint' CLIENT_R2_ACCESS_KEY_ID='op://Service-Automation/R2-User-Token-Stg-Client-Releases-Read/Access Key ID' CLIENT_R2_SECRET_ACCESS_KEY='op://Service-Automation/R2-User-Token-Stg-Client-Releases-Read/Secret Access Key' op run --account freecodecamp.1password.com -- docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/client/stack-client.yml stg-client-eng
   ```

   **You see:** `converged`, after some minutes.\
   **If not:** go to [Problems](#problems).

3. Do steps 1 and 2 for each other language. Change each `eng`, and `CLIENT_PORT`.

## 2. Review

> [!IMPORTANT]
> Stop here. Start production only when both boxes are true.

- [ ] You can open <https://www.freecodecamp.dev/learn> and submit a challenge.
- [ ] The page of each other language opens, such as <https://www.freecodecamp.dev/espanol/>.

## 3. Production

> [!WARNING]
> This changes the live site.

1. Read what runs now. It is not the staging release.

   ```bash
   docker --context vultr service inspect prd-client-eng_web --format '{{println .Spec.TaskTemplate.ContainerSpec.Image}}{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' | grep -E '^(registry|DEPLOYMENT|CLIENT)'
   ```

2. Deploy the same release again. Replace the four values.

   ```bash
   CLIENT_LANG=eng CLIENT_PORT=5001 DEPLOYMENT_VERSION=<version> CLIENT_RELEASE=<release> CLIENT_RELEASE_SHA256=<sha256> DOCKER_REGISTRY=registry.digitalocean.com/<registry> DEPLOYMENT_TLD=org CLIENT_ENV=prd CLIENT_BUCKET=prd-client-releases CLIENT_R2_ENDPOINT='op://Service-Automation/R2-User-Token-Prd-Client-Releases-Read/Endpoint' CLIENT_R2_ACCESS_KEY_ID='op://Service-Automation/R2-User-Token-Prd-Client-Releases-Read/Access Key ID' CLIENT_R2_SECRET_ACCESS_KEY='op://Service-Automation/R2-User-Token-Prd-Client-Releases-Read/Secret Access Key' op run --account freecodecamp.1password.com -- docker --context vultr stack deploy --detach=false --with-registry-auth -c docker/swarm/stacks/client/stack-client.yml prd-client-eng
   ```

   **You see:** `converged`.\
   **If not:** go to [Problems](#problems).

3. Open <https://www.freecodecamp.org/learn>.

   **If it does not work:** do the [Rollback](#rollback).

4. Do steps 1 to 3 for each other language, with its own page.

## Rollback

> [!CAUTION]
> Run the command once for each language. A second rollback brings the bad change back.

1. Roll back the language. For staging, use `stg`.

   ```bash
   docker --context vultr service rollback prd-client-eng_web
   ```

2. Put the old value back in 1Password, or revert the stack file. If you do not, the next deploy from this page uses the bad one.

The rollback uses the old R2 token. Do not delete that token before each language works with the new one.

## Problems

| You see | Do this |
| --- | --- |
| `rollback` in the output | The new tasks did not start, and Docker put the old ones back. Read the logs. |
| `could not fetch` in the logs | The R2 token is wrong, or R2 deleted the release after 60 days. Correct the token, or do a [release](release.md). |
| `does not match CLIENT_RELEASE_SHA256` in the logs | The release and the sha256 are not from the same language and run. Read them again. |
| `could not be accessed on a registry` | Log Docker in to the registry: [Set up your laptop](../guides/laptop-setup.md#log-in-to-the-registry). If you are logged in, the image is deleted. Do a [release](release.md). |

Read the logs:

```bash
docker --context vultr service logs --since 15m stg-client-eng_web
```

## Languages

The addresses are the same on `.dev` and `.org`.

| Language | Code | `CLIENT_PORT` | Address |
| --- | --- | --- | --- |
| english | `eng` | 5001 | `/` |
| chinese | `chn` | 5002 | `/chinese/` |
| chinese-traditional | `cnt` | 5003 | `/chinese-traditional/` |
| espanol | `esp` | 5004 | `/espanol/` |
| german | `ger` | 5005 | `/german/` |
| italian | `ita` | 5006 | `/italian/` |
| japanese | `jpn` | 5007 | `/japanese/` |
| portuguese | `por` | 5008 | `/portuguese/` |
| ukrainian | `ukr` | 5009 | `/ukrainian/` |
| swahili | `swa` | 5010 | `/swahili/` |
| korean | `kor` | 5011 | `/korean/` |
| arabic | `ara` | 5012 | `/arabic/` |

## Create a stack

Use this for a new language, or on a new Swarm manager. A release cannot create a stack.

1. Read the registry name.

   ```bash
   doctl --context primary registry get
   ```

2. Read the newest image tag. This is `<version>`. For production, use `org`.

   ```bash
   doctl --context primary registry repository list-tags dev/learn-client
   ```

3. Open the last [client release](https://github.com/freeCodeCamp/freeCodeCamp/actions/workflows/deploy-client.yml) of the environment. Its summary has an `R2 release` part for each language.
   - `<release>` is the file name in the `object` line, without `.tar.gz`. Example: `stg-release-<run id>-<attempt>`.
   - `<sha256>` is in the `sha256` line.
4. Run the deploy command of [Staging](#1-staging) or [Production](#3-production) with these values.

## Add a language

1. Add its code and port to `vultr_maps_web_ports` in `ansible/vars/vultr-maps.yml`, and to [Languages](#languages).
2. Render and apply the upstream map: [Set up a Vultr host](set-up-vultr-host.md).
3. In `freeCodeCamp/nginx-config`, add a location for the language.
4. In `deploy-client.yml` of `freeCodeCamp/freeCodeCamp`, add the language to `languageMap` and to the `target_language` options. Merge it to `main`, then move [`prod-staging`](release.md#1-staging) to it.
5. Start a [staging release](release.md#1-staging) with `-f target_language=<language>`. The build saves the release in R2. The deploy fails, because the stack does not exist yet.
6. [Create the staging stack](#create-a-stack), then open the page of the language.
7. For production, do steps 5 and 6 again on `prod-current`. When the run waits for approval, reject it.
