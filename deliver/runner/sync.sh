#!/bin/bash
# Sync the local working tree to ~/lab on the runner (state, tfvars and .terraform stay on the runner).
# Usage: deliver/runner/sync.sh [ssh-key]   (default key: ~/.ssh/songlaa_runner_agent)
set -euo pipefail

HOST=runner.training.cluster.songlaa.com
KEY=${1:-$HOME/.ssh/songlaa_runner_agent}
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
# RUNNER_IP bypasses local DNS (e.g. stale negative cache right after a rebuild); SNI stays the hostname.
CONNECT=${RUNNER_IP:-$HOST}
# shellcheck source=SCRIPTDIR/../lib/ssh-agent.sh
. "$(dirname "$0")/../lib/ssh-agent.sh"
ensure_ssh_agent "$KEY" "$@"

rsync -az --delete \
  --exclude .git --exclude '.terraform/' --exclude '.terraform.lock.hcl' \
  --exclude 'terraform.tfstate*' --exclude '*.tfvars' --exclude 'current_instance/' \
  --exclude 'deliver/runner/' \
  -e "ssh -i $KEY -o IdentitiesOnly=yes -o ProxyCommand='openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $CONNECT:443 2>/dev/null'" \
  "$REPO/" "runner@$HOST:lab/"
echo "synced $REPO -> runner:~/lab"
