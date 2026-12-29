#!/usr/bin/env bash
# Run on your laptop: copy the Let's Encrypt certificates of the training environment to
# ~/.config/songlaa/certs/, so rebuilt runners and clusters reuse them (rate limits).
#   runner-letsencrypt.tgz   certbot state of the runner (runner.training.cluster.songlaa.com)
#   wildcard.json            wildcard certificate of the cluster (*.training.cluster.songlaa.com)
#
# Usage: deliver/backup-certs.sh
# Env: RUNNER_KEY (SSH key), RUNNER_IP (bypass local DNS), CERT_DIR (default ~/.config/songlaa/certs)
set -euo pipefail

HOST=runner.training.cluster.songlaa.com
CONNECT=${RUNNER_IP:-$HOST}
CERT_DIR=${CERT_DIR:-$HOME/.config/songlaa/certs}
# shellcheck source=lib/ssh-agent.sh
. "$(dirname "$0")/lib/ssh-agent.sh"
ensure_ssh_agent "" "$@"

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $CONNECT:443 2>/dev/null"
  -o ConnectTimeout=15)
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)
rssh() { ssh "${ssh_opts[@]}" "runner@$HOST" "$@"; }

umask 077
mkdir -p "$CERT_DIR"
chmod 700 "$CERT_DIR"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

expiry_pem() { openssl x509 -noout -enddate | cut -d= -f2; }

if rssh "sudo test -d /etc/letsencrypt/live/$HOST" &&
  rssh 'sudo tar czf - -C /etc/letsencrypt accounts archive live renewal' >"$tmp/runner.tgz" && [[ -s $tmp/runner.tgz ]]; then
  install -m 600 "$tmp/runner.tgz" "$CERT_DIR/runner-letsencrypt.tgz"
  echo "runner certificate: $CERT_DIR/runner-letsencrypt.tgz (valid until $(rssh "sudo cat /etc/letsencrypt/live/$HOST/cert.pem" | expiry_pem))"
else
  echo "runner certificate: not available, backup not changed"
fi

if rssh 'cat ~/lab/deliver/deploy/certs/wildcard.json 2>/dev/null' >"$tmp/wildcard.json" && [[ -s $tmp/wildcard.json ]]; then
  new_end=$(jq -r '.data["tls.crt"]' "$tmp/wildcard.json" | base64 -d | expiry_pem)
  if [[ -s $CERT_DIR/wildcard.json ]]; then
    old_end=$(jq -r '.data["tls.crt"]' "$CERT_DIR/wildcard.json" | base64 -d | expiry_pem)
    # never replace a backup with an older certificate
    if (($(date -d "$new_end" +%s) < $(date -d "$old_end" +%s))); then
      echo "wildcard certificate: runner copy is older than the local backup (valid until $old_end), kept the local one"
      exit 0
    fi
  fi
  install -m 600 "$tmp/wildcard.json" "$CERT_DIR/wildcard.json"
  echo "wildcard certificate: $CERT_DIR/wildcard.json (valid until $new_end)"
else
  echo "wildcard certificate: no backup on the runner yet, backup not changed"
fi
