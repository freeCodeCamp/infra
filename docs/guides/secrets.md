# Secrets

Each secret is in an encrypted file in the private repository [`infra-secrets`](https://github.com/freeCodeCamp/infra-secrets), or in 1Password. No secret is in this repository.

`sops` encrypts the files with `age` keys. [Set up your laptop](laptop-setup.md) gives you access.

**[Change a secret](#change-a-secret)** · **[Read a secret](#read-a-secret)** · **[Use a secret in a command](#use-a-secret-in-a-command)** · **[Which file](#which-file)** · **[1Password](#1password)** · **[Problems](#problems)**

## Change a secret

> [!WARNING]
> A new value in the file changes nothing that runs. Deploy the app after the edit.

Run each command from the root of `infra`. The file opens in your editor, and `sops` encrypts it when you save.

| File name ends with | Command |
| --- | --- |
| `.enc.env` | `sops edit <file>` |
| `.env.enc` | `sops edit --input-type dotenv --output-type dotenv <file>` |
| `.yaml.enc` | `sops edit --input-type yaml --output-type yaml <file>` |

Then commit and push the file in `infra-secrets`.

To add a file, or to add or remove a person, read the [`infra-secrets` README](https://github.com/freeCodeCamp/infra-secrets#readme).

## Read a secret

Use `sops decrypt` in place of `sops edit`, with the same flags. The `.crt.enc` and `.key.enc` files need no flags.

```bash
sops decrypt ../infra-secrets/docker/oldeworld/api-stg.enc.env
```

The values show in your terminal. Clear it after you read them.

## Use a secret in a command

`direnv` loads the values for Ansible, OpenTofu and the clusters when you enter their folder. For the other files, use one of these.

- **All values of an `.enc.env` file:** put the command in quotes.

  ```bash
  sops exec-env ../infra-secrets/docker/oldeworld/api-stg.enc.env '<command>'
  ```

- **One value of an `.env.enc` file:** `sops exec-env` cannot read these files. Put the value in front of the command.

  ```bash
  DO_API_TOKEN=$(sops decrypt --input-type dotenv --output-type dotenv --extract '["DO_API_TOKEN"]' ../infra-secrets/do-primary/.env.enc) <command>
  ```

Do not `source` a decrypted file. The shell changes a value that has `&`, `$` or a space.

## Which file

The paths start at `../infra-secrets/`.

**Stacks**

| File | Used by |
| --- | --- |
| `docker/oldeworld/api-stg.enc.env`, `api-prd.enc.env` | [API](../runbooks/deploy-api.md) |
| `docker/oldeworld/socrates-stg.enc.env`, `socrates-prd.enc.env` | [Socrates](../runbooks/deploy-socrates.md) |
| `docker/oldeworld/oncall.enc.env` | [Oncall](../runbooks/deploy-oncall.md) |

The [client](../runbooks/deploy-client.md) reads its secret from 1Password. [News](../runbooks/deploy-news.md) has no secret.

**Infrastructure**

| File | Holds | Used by |
| --- | --- | --- |
| `global/.env.enc`, `r2-read/.env.enc` | Operator tokens, and R2 read keys | The root of `infra` |
| `vultr/.env.enc` | The Vultr key, the state passphrase and the VPC range | `ansible/`, `terraform/*`, `terraform-cloudflare` ¹ |
| `tfstate/.env.enc` | R2 keys for the OpenTofu state | `terraform/*`, `terraform-cloudflare` ¹ |
| `cloudflare/.env.enc` | The Cloudflare token and zone IDs | `terraform-cloudflare` ¹ |
| `do-primary/.env.enc` | The DigitalOcean token | `k3s/ops-backoffice-tools/`, and the [DigitalOcean plays](ansible.md) |
| `docker/vultr/pxy-origin-tls.yaml.enc` | TLS files of the NGINX proxies | [Set up a Vultr host](../runbooks/set-up-vultr-host.md) |
| `docker/vultr/pxy-upstreams-stg.yaml.enc`, `pxy-upstreams-prd.yaml.enc` | NGINX upstream maps | [Set up a Vultr host](../runbooks/set-up-vultr-host.md) |
| `k3s/ops-backoffice-tools/kubeconfig.yaml.enc` | Cluster access | [Set up your laptop](laptop-setup.md#get-the-cluster-files) |
| `k3s/ops-backoffice-tools/<app>.secrets.env.enc`, `<app>.tls.crt.enc`, `<app>.tls.key.enc` | Secrets and TLS files of Appsmith and Outline | [Backoffice tools](../runbooks/backoffice.md) |

¹ A private repository.

## 1Password

The account is `freecodecamp.1password.com`. Unlock the app before a command that reads it.

| Vault | Item | Used by |
| --- | --- | --- |
| `Service-Automation` | `R2-User-Token-<Env>-Client-Releases-Read` | [Client](../runbooks/deploy-client.md) |
| `Service-Automation` | `Tailscale-OAuth-Client-server-join` | [The tailnet join of a host](../runbooks/fix-host.md) |
| `Service-Automation` | `R2-User-Token-Infra-O11y-etcd` | [The k3s play](ansible.md#k3s-plays), and [Restore etcd](../runbooks/restore-o11y.md#restore-etcd) |
| `Infra-IaC-ESO` | `o11y-r2-backups` | [Backups of metrics and logs](../runbooks/restore-o11y.md#backups) |
| `Infra-IaC-ESO` | `o11y-grafana-admin`, `o11y-vmauth-logs-reader` | [Sign-in to the monitoring pages](alerting.md#open-the-uis) |
| `Infra-IaC-ESO` | `ops-vultr-private-network`, `o11y-fluent-bit-sender` | [Ansible plays](ansible.md) |
| `Infra-IaC-ESO` | `o11y-google-chat-webhook`, `o11y-google-chat-drill-webhook` | [Rotate credentials](../runbooks/rotate-credentials.md) |
| `tst-apps`, `stg-apps`, `prd-apps` | `flux-github-app`, `google-chat`, `docr`, and one item for each app | [The app clusters](../runbooks/start-flux.md#1-fill-the-vault) |

## Problems

| You see | Do this |
| --- | --- |
| `Could not unmarshal input data` | The type flags are missing. Use the command for that [file name](#change-a-secret). |
| `tofu plan` asks for `var.vpc_cidr` | `TF_VAR_vpc_cidr` is not in your shell. Run `direnv allow` in that folder. If it still asks, the value is missing from `vultr/.env.enc`. |
| A tool has no token in Claude Code | This is correct: `direnv` loads no secret there. Run the command in your own terminal. |
