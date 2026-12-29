#!/usr/bin/env bash
# Run on your laptop: tear down the training environment created by setup-training.sh.
#   1. backs up the certificates (deliver/backup-certs.sh)
#   2. runs destroy.sh on the runner (cluster and DNS records)
#   3. destroys the runner and removes the kubectl context and the local account files
#
# Usage: deliver/teardown-training.sh [--keep-runner]
# Env: RUNNER_KEY (SSH key), RUNNER_IP (bypass local DNS)
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=lib/ssh-agent.sh
. "$ROOT/deliver/lib/ssh-agent.sh"
ensure_ssh_agent "" "$@"
LAB_ENV=${LAB_ENV:-$HOME/.config/songlaa/lab.env}
HOST=runner.training.cluster.songlaa.com
KEEP_RUNNER=false
[[ ${1:-} == "--keep-runner" ]] && KEEP_RUNNER=true

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[[ -f $LAB_ENV ]] || die "$LAB_ENV missing"
set -a
# shellcheck source=/dev/null
. "$LAB_ENV"
set +a

cd "$ROOT/deliver/runner"
terraform init -input=false >/dev/null
runner_ip=${RUNNER_IP:-$(terraform output -raw ipv4 2>/dev/null || true)}
[[ -n $runner_ip ]] || die "no runner in the Terraform state of deliver/runner"
export RUNNER_IP=$runner_ip

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $runner_ip:443 2>/dev/null"
  -o ServerAliveInterval=30 -o ConnectTimeout=15)
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)
rssh() { ssh "${ssh_opts[@]}" "runner@$HOST" "$@"; }

echo "This destroys the training cluster$($KEEP_RUNNER || echo " and the runner") ($runner_ip)."
read -r -p "Continue? (y/N): " answer
[[ $answer == [yY] ]] || { echo "Canceled."; exit 1; }

step "cluster: destroy.sh on the runner (backs up the wildcard certificate first)"
rssh 'cd ~/lab/deliver/deploy && ./destroy.sh -y'

step "laptop: certificate backups"
"$ROOT/deliver/backup-certs.sh"

if ! $KEEP_RUNNER; then
  step "runner: terraform destroy"
  terraform destroy -input=false -auto-approve >/dev/null
  ssh-keygen -R "$HOST" >/dev/null 2>&1 || true
  echo "    runner destroyed"
fi

step "laptop: kubectl context and account files"
"$ROOT/deliver/runner/kubeconfig.sh" --remove
rm -rf "$ROOT/deliver/deploy/current_instance"
echo
echo "Done. Certificate backups for the next setup: ${CERT_DIR:-$HOME/.config/songlaa/certs}"
