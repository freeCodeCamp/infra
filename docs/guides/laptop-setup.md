# Set up your laptop

Do this once. After it, each runbook works from your laptop.

The commands are for macOS with [Homebrew](https://brew.sh).

**[Access](#ask-for-access)** · **[Tools](#install-the-tools)** · **[Repositories](#get-the-repositories)** · **[Swarm](#connect-to-the-swarm)** · **[Registry](#log-in-to-the-registry)** · **[Ansible](#install-the-ansible-tools)** · **[Clusters](#get-the-cluster-files)**

## Ask for access

- [ ] The GitHub repositories `freeCodeCamp/infra` and `freeCodeCamp/infra-secrets`
- [ ] The tailnet, as an admin
- [ ] The 1Password account `freecodecamp.1password.com`
- [ ] The Vultr, Cloudflare and Sentry accounts
- [ ] The main DigitalOcean team
- [ ] The Google Chat spaces for alerts and for drills
- [ ] Your SSH key on the servers, for the user `freecodecamp`

## Install the tools

1. Install the command-line tools. The last two commands install `flux`, for the app clusters, and `cf`, the Cloudflare tool.

   ```bash
   brew install sops age direnv uv gh doctl vultr-cli kubernetes-cli helm opentofu yq jq node
   brew install fluxcd/tap/flux
   npm install --global cf@latest
   ```

2. Install the apps. If you have Docker already, remove `docker-desktop`.

   ```bash
   brew install --cask docker-desktop tailscale-app 1password-cli
   ```

3. Add the [direnv hook](https://direnv.net/docs/hook.html) to your shell.
4. Open Tailscale and sign in.
5. In the 1Password app, turn on the [connection to the command line](https://developer.1password.com/docs/cli/app-integration/). This command must show the vault `Service-Automation`:

   ```bash
   op vault list --account freecodecamp.1password.com
   ```

6. Sign in to GitHub and to Cloudflare. Each command opens your browser.

   ```bash
   gh auth login
   cf auth login
   ```

`vultr-cli` needs no sign-in: `direnv` gives it the key.

## Get the repositories

1. Clone both repositories into the same folder. The commands use the path `../infra-secrets`.

   ```bash
   git clone git@github.com:freeCodeCamp/infra.git
   git clone git@github.com:freeCodeCamp/infra-secrets.git
   ```

2. Make your `age` key, and send only its public key to a team member: [Add a team member](https://github.com/freeCodeCamp/infra-secrets#add-a-team-member).

3. When the team member has added your key, pull `infra-secrets`. Then permit `direnv` in `infra`.

   ```bash
   direnv allow
   ```

   **You see:** no `sops` error.\
   **If not:** your key is not in the correct file, or it is not added yet. See the [`infra-secrets` setup](https://github.com/freeCodeCamp/infra-secrets#setup).

4. Permit `direnv` in each folder that has its own keys, such as `terraform/stg-vultr`. The folders `ansible`, `terraform/*` and `k3s/*` each ask for this once.

   ```bash
   direnv allow terraform/stg-vultr
   ```

5. Prepare OpenTofu in the same folder.

   ```bash
   direnv exec terraform/stg-vultr tofu -chdir=terraform/stg-vultr init
   ```

   **You see:** `OpenTofu has been successfully initialized!`\
   **If not:** `direnv` did not load the keys. Do step 4 again for that folder.

6. Do steps 4 and 5 again for `terraform/prd-vultr`, `terraform/ops-swarm-vultr`, `terraform/ops-o11y-vultr`, `terraform/tst-vultr`, `terraform/tst-k3s-vultr`, `terraform/stg-k3s-vultr` and `terraform/prd-k3s-vultr`.

## Connect to the Swarm

1. Make the Docker context `vultr`.

   ```bash
   docker context create vultr --docker host=ssh://freecodecamp@ops-vm-swarm-mgr-1
   ```

2. Test it.

   ```bash
   docker --context vultr node ls
   ```

   **You see:** the list of servers.\
   **If not:** make sure that Tailscale is on, and that `ssh freecodecamp@ops-vm-swarm-mgr-1` works.

## Log in to the registry

A stack deploy sends this login to the servers, so that they can pull the images.

1. Save a DigitalOcean token of the main team as `primary`. `doctl` asks for the token.

   ```bash
   doctl auth init --context primary
   ```

2. Log Docker in.

   ```bash
   doctl --context primary registry login --read-only --never-expire
   ```

> [!IMPORTANT]
> Keep `--never-expire`. Without it, the login that the servers use stops after 30 days.

## Install the Ansible tools

Do this in each new clone or worktree, and after a pull that changes `pyproject.toml`, `uv.lock` or `requirements.yml`.

1. Install the Python packages, then the Ansible collections.

   ```bash
   cd ansible
   uv sync --locked
   .venv/bin/ansible-galaxy install -r requirements.yml
   ```

2. Leave the folder and enter it again. `direnv` then finds the `ansible-*` commands.

3. Test it.

   ```bash
   ansible-inventory -i inventory/vultr.yml -i inventory/constructed.yml --graph
   ```

   **You see:** the groups and their hosts.\
   **If you see `401: Unauthorized`:** `direnv` did not load the Vultr key. Run `direnv allow`.

## Get the cluster files

Each file gives full access to a cluster. Git ignores both. Run these commands from the root of `infra`.

First, make each new file private to you. This holds until you close the shell.

```bash
umask 077
```

**`ops-backoffice-tools`**

Write the file, and test it.

```bash
sops decrypt --input-type yaml --output-type yaml --output k3s/ops-backoffice-tools/.kubeconfig.yaml ../infra-secrets/k3s/ops-backoffice-tools/kubeconfig.yaml.enc
kubectl --kubeconfig k3s/ops-backoffice-tools/.kubeconfig.yaml get nodes
```

**`ops-o11y-vultr`**

Copy the file from a server, point it at the server, and test it.

```bash
ssh freecodecamp@ops-vm-o11y-1 sudo cat /etc/rancher/k3s/k3s.yaml > k3s/ops-o11y-vultr/.kubeconfig.yaml
kubectl config set-cluster default --server=https://ops-vm-o11y-1:6443 --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml
kubectl --kubeconfig k3s/ops-o11y-vultr/.kubeconfig.yaml get nodes
```

**You see:** three nodes for each cluster, with the status `Ready`.\
**If not:** make sure that Tailscale is on.
