# API Stack

Docker Swarm stack configuration for the freeCodeCamp API backend services.

## Overview

The API stack provides backend services for the freeCodeCamp platform. Service configuration is environment-specific and managed through environment variables.

## Components

| Service           | Purpose                |
| ----------------- | ---------------------- |
| **svc-api-alpha** | Backend API, port 2345 |
| **svc-api-bravo** | Backend API, port 2346 |

## Deployment

Name stacks per environment (`prd-api`, `stg-api`). Deploy a new image with the workflow `deploy-api.yml` in `freeCodeCamp/freeCodeCamp`. Run it on the branch `prod-current` for `prd-api`, or `prod-staging` for `stg-api`.

The workflow builds the image. Then it deploys the image in one of two ways:

- A workflow that calls the [deploy hook](docker-swarm-oncall.md#deploy-hooks) sends the image digest once for each service. The hook sets the image digest, `DEPLOYMENT_VERSION` and `FCC_API_LOG_LEVEL`. The other variables of the service stay as they are. This workflow cannot create a stack.
- A workflow that has no hook call connects to the manager over Tailscale SSH. It runs `docker stack deploy` with `stack-api.yml` from the manager's `~/infra` checkout. The variables come from the age-encrypted secret `AGE_ENCRYPTED_ASC_SECRETS` of the GitHub environment `<env>-api`.

### Change a Secret or the Stack File

The hook does not change secrets or the stack file. For these changes, deploy the stack from the CLI. The variables are in `infra-secrets/docker/oldeworld/api-prd.env.enc` and `api-stg.env.enc`. Each file holds the same variables as the decrypted `AGE_ENCRYPTED_ASC_SECRETS` of `<env>-api`. Do not leave out `HOME_LOCATION` and `API_LOCATION`: `stack-api.yml` gives them the production URLs as defaults. The block sets `DEPLOYMENT_ENV` and `DEPLOYMENT_TLD` from `env`. It reads `DEPLOYMENT_VERSION` and `FCC_API_LOG_LEVEL` from the running service, so the deploy keeps the running image.

If one of these files does not exist yet, use the workflow that deploys over SSH.

Start Tailscale. Log Docker in to the registry once, as for [Socrates](docker-swarm-socrates.md#deployment):

```bash
doctl --context primary registry login --read-only --never-expire
```

Then run the block from the repository root. Use `stg` or `prd` in `env`. Deploy `stg` first.

```bash
env=stg
cd docker/swarm/stacks/api
(
  set -eu
  secrets=$(sops decrypt --input-type dotenv --output-type dotenv \
    "../../../../../infra-secrets/docker/oldeworld/api-$env.env.enc")
  running=$(docker --context vultr service inspect "$env-api_svc-api-alpha" \
    --format '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' |
    grep -E '^(DEPLOYMENT_VERSION|FCC_API_LOG_LEVEL)=')
  while IFS= read -r line; do
    case $line in '' | '#'*) continue ;; esac
    export "$line"
  done <<< "$secrets
$running"
  case $env in
    stg) export DEPLOYMENT_ENV=staging DEPLOYMENT_TLD=dev ;;
    prd) export DEPLOYMENT_ENV=production DEPLOYMENT_TLD=org ;;
  esac
  docker --context vultr stack deploy --with-registry-auth \
    -c stack-api.yml "$env-api"
)
cd -
```

If the GitHub environment `<env>-api` has the secret `AGE_ENCRYPTED_ASC_SECRETS`, update it with the same values. If you do not, a workflow deploy that uses that secret restores the old values.

If the stack does not exist, for example on a new manager, the `running=` command fails. Replace it with `running=$(printf 'DEPLOYMENT_VERSION=%s\nFCC_API_LOG_LEVEL=info' <tag>)`. Use the newest tag that `doctl --context primary registry repository list-tags <org|dev>/learn-api` shows.

## Notes

- Environment-specific naming helps manage multiple API instances
