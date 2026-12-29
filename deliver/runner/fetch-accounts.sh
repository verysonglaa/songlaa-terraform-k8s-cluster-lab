#!/usr/bin/env bash
# Run on your laptop: copy current_instance/ (accounts.csv, email-templates.txt, teacher.md) from the
# runner (SSH over TLS on 443) to deliver/deploy/current_instance/ of this checkout (not tracked by git).
#
# Usage: fetch-accounts.sh
# Env: RUNNER_KEY (SSH key, default: ssh agent / ~/.ssh config), RUNNER_IP (bypass local DNS),
#      DEST (default: <repo>/deliver/deploy/current_instance)
set -euo pipefail

HOST=runner.training.cluster.songlaa.com
CONNECT=${RUNNER_IP:-$HOST}
DEST=${DEST:-$(cd "$(dirname "$0")/../deploy" && pwd)/current_instance}
for bin in ssh openssl tar; do command -v $bin >/dev/null || { echo "$bin not installed" >&2; exit 1; }; done
# shellcheck source=SCRIPTDIR/../lib/ssh-agent.sh
. "$(dirname "$0")/../lib/ssh-agent.sh"
ensure_ssh_agent "" "$@"

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $CONNECT:443 2>/dev/null")
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ssh "${ssh_opts[@]}" "runner@$HOST" \
  'cd ~/lab/deliver/deploy 2>/dev/null && test -f current_instance/accounts.csv && tar cf - current_instance' |
  tar xf - -C "$tmp" ||
  { echo "no current_instance/ on the runner (cluster not deployed or create-user-info.sh not run?)" >&2; exit 1; }

umask 077
mkdir -p "$DEST"
cp "$tmp"/current_instance/* "$DEST"/
chmod 600 "$DEST"/*
echo "Copied $(ls "$DEST" | tr '\n' ' ')to $DEST"
