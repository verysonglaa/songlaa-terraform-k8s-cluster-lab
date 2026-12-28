# Terraform runner

A small Hetzner VM that runs the lab Terraform (`deliver/deploy`). Use it when your own network blocks SSH and port 6443 or inspects TLS.

Some corporate networks only allow HTTPS and inspect TLS, except for allow-listed domains. If `*.training.cluster.songlaa.com` is such an exception, everything can go over **443** to `runner.training.cluster.songlaa.com`:

* **HAProxy** on port 443 terminates TLS with a Let's Encrypt certificate.
* Clients that send ALPN `ssh` are forwarded to sshd (for desktop VS Code Remote-SSH, scp and port forwarding).
* All other traffic goes to **code-server** (VS Code in the browser).
* Port 22 is not open to the internet.
* Port 443 only accepts the IPs in `allowed_source_ips` (required, set it in `lab.env`). Port 80 is closed too: certbot gets the certificate through a Cloudflare DNS-01 challenge (the token is stored in `/etc/letsencrypt/cloudflare.ini`).
* User `runner` accepts every key in `ssh_public_key_files`: your personal key and a passphrase-less key for the Copilot agent (`~/.ssh/songlaa_runner_agent`). The agent uses its key to rsync the working tree and run Terraform on the runner.

## Deploy

```bash
# Expects TF_VAR_hcloud_api_token, TF_VAR_cloudflare_api_token, TF_VAR_cloudflare_zone_id and
# TF_VAR_allowed_source_ips='["<your egress IP>/32"]'
set -a; . ~/.config/songlaa/lab.env; set +a
terraform init
terraform apply
terraform output ssh_config            # add to ~/.ssh/config
terraform output -raw code_server_password
```

A new runner reuses the Let's Encrypt certificate of the previous one if `~/.config/songlaa/certs/runner-letsencrypt.tgz` exists (`deliver/backup-certs.sh`).

cloud-init takes about 2 minutes. Its log is `/var/log/runner-setup.log`, and `/var/lib/runner-setup.done` exists once it has finished. Changes to `cloudinit.yaml` only take effect after a rebuild: `terraform apply -replace=hcloud_server.runner`. A rebuild wipes the runner.

## Access

* Browser: <https://runner.training.cluster.songlaa.com>
* SSH or VS Code Remote-SSH: `ssh songlaa-runner`, using the `ssh_config` output, which relies on an `openssl s_client` ProxyCommand

## Working on the runner

The runner clones this repository to `~/lab` (`git pull` to update). The Terraform state of the cluster, `prod.tfvars` and `current_instance/` live in `~/lab/deliver/deploy` and are not tracked by git. Run `deploy.sh` / `destroy.sh` there (see the main README).

On the laptop, `kubeconfig.sh --use` adds the cluster as kubectl context `songlaa-training` and `fetch-accounts.sh` copies `current_instance/` (accounts and passwords) to `deliver/deploy/current_instance/`. `sync.sh` copies an uncommitted local working tree to the runner, which is handy while changing the Terraform code.

## Installed tools

terraform, kubectl, helm, hcloud, git and jq.
