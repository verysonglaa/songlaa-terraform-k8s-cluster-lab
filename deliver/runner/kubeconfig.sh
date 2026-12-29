#!/usr/bin/env bash
# Run on your laptop: fetch the training cluster kubeconfig from the runner (SSH over TLS on 443)
# and add it to your kubeconfig as context "songlaa-training".
#
# Usage: kubeconfig.sh [--use] [--remove]
#   --use     also switch the current context to songlaa-training
#   --remove  delete the songlaa-training context/cluster/user again
# Env: RUNNER_KEY (SSH key, default: ssh agent / ~/.ssh config), RUNNER_IP (bypass local DNS),
#      CONTEXT (default songlaa-training), TARGET (default ~/.kube/config)
set -euo pipefail

HOST=runner.training.cluster.songlaa.com
CONNECT=${RUNNER_IP:-$HOST}
CONTEXT=${CONTEXT:-songlaa-training}
TARGET=${TARGET:-$HOME/.kube/config}
USE=false REMOVE=false
for arg in "$@"; do
  case $arg in
    --use) USE=true ;;
    --remove) REMOVE=true ;;
    *) echo "unknown option: $arg" >&2; exit 1 ;;
  esac
done
for bin in kubectl jq ssh openssl; do command -v $bin >/dev/null || { echo "$bin not installed" >&2; exit 1; }; done
# shellcheck source=SCRIPTDIR/../lib/ssh-agent.sh
. "$(dirname "$0")/../lib/ssh-agent.sh"
$REMOVE || ensure_ssh_agent "" "$@"

remove_entries() {
  [[ -f $TARGET ]] || return 0
  if [[ $(KUBECONFIG=$TARGET kubectl config current-context 2>/dev/null) == "$CONTEXT" ]]; then
    KUBECONFIG=$TARGET kubectl config unset current-context >/dev/null
  fi
  KUBECONFIG=$TARGET kubectl config delete-context "$CONTEXT" >/dev/null 2>&1 || true
  KUBECONFIG=$TARGET kubectl config delete-cluster "$CONTEXT" >/dev/null 2>&1 || true
  KUBECONFIG=$TARGET kubectl config delete-user "$CONTEXT" >/dev/null 2>&1 || true
}

if $REMOVE; then
  remove_entries
  echo "Removed context $CONTEXT from $TARGET."
  exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
chmod 700 "$tmp"

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $CONNECT:443 2>/dev/null")
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)
ssh "${ssh_opts[@]}" "runner@$HOST" 'cat ~/.kube/training-cluster-config' >"$tmp/raw"
grep -q 'client-key-data' "$tmp/raw" || { echo "no kubeconfig on the runner (cluster not deployed?)" >&2; exit 1; }

# Give cluster, user and context the same unique name, so nothing collides with existing entries.
KUBECONFIG=$tmp/raw kubectl config view --raw -o json | jq --arg n "$CONTEXT" '
  .clusters[0].name = $n | .users[0].name = $n
  | .contexts = [{name: $n, context: {cluster: $n, user: $n}}]
  | .["current-context"] = $n' >"$tmp/new.json"

mkdir -p "$(dirname "$TARGET")"
if [[ -f $TARGET ]]; then
  cp -p "$TARGET" "$TARGET.bak"
  remove_entries
  KUBECONFIG=$TARGET:$tmp/new.json kubectl config view --raw --flatten >"$tmp/merged"
else
  KUBECONFIG=$tmp/new.json kubectl config view --raw --flatten >"$tmp/merged"
fi
install -m 600 "$tmp/merged" "$TARGET"

$USE && KUBECONFIG=$TARGET kubectl config use-context "$CONTEXT" >/dev/null
echo "Context $CONTEXT added to $TARGET$([[ -f $TARGET.bak ]] && echo " (backup: $TARGET.bak)")."
$USE && echo "Current context is now $CONTEXT." || echo "Switch with: kubectl config use-context $CONTEXT"
