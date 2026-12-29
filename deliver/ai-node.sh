#!/usr/bin/env bash
# Run on your laptop: create or delete the AI node of the shared LLM (trainings set up with AI=y).
# Hetzner bills stopped servers too, so "off" deletes the node; "on" creates it again, Ollama then
# downloads the model again (a few minutes). Everything else in the cluster stays as it is.
#
# Usage: deliver/ai-node.sh on|off|status
# Env: RUNNER_KEY (SSH key, default: ssh agent / ~/.ssh config), RUNNER_IP (bypass local DNS)
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
LAB_ENV=${LAB_ENV:-$HOME/.config/songlaa/lab.env}
HOST=runner.training.cluster.songlaa.com
CONNECT=${RUNNER_IP:-$HOST}
TARGETS="-target=module.training-cluster.hcloud_server.ai -target=module.training-cluster.null_resource.cleanup-ai-node-before-destroy"

die() { echo "ERROR: $*" >&2; exit 1; }
action=${1:-}
[[ $action =~ ^(on|off|status)$ ]] || die "usage: $0 on|off|status"
# shellcheck source=lib/ssh-agent.sh
. "$ROOT/deliver/lib/ssh-agent.sh"
ensure_ssh_agent "" "$@"

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $CONNECT:443 2>/dev/null"
  -o ServerAliveInterval=30 -o ConnectTimeout=15)
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)
rssh() { ssh "${ssh_opts[@]}" "runner@$HOST" "$@"; }

tfvars=$(rssh 'cat ~/lab/deliver/deploy/prod.tfvars') || die "no prod.tfvars on the runner (cluster not deployed?)"
setting() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"\{0,1\}\([^\"[:space:]]*\).*/\1/p" <<<"$tfvars"; }
[[ $(setting ai_enabled) == true ]] || die "this training was set up without AI (setup-training.sh with AI=y)"

status() {
  rssh 'export KUBECONFIG=~/.kube/training-cluster-config
    kubectl get nodes -l songlaa.com/ai=true --no-headers 2>/dev/null | grep . || echo "no AI node"
    kubectl -n ai get pods -l app.kubernetes.io/name=ollama --no-headers 2>/dev/null || true'
}

case $action in
  status)
    status
    exit 0 ;;
  on)
    location=$(setting location)
    type=$(setting ai_node_type)
    set -a
    # shellcheck source=/dev/null
    . "$LAB_ENV"
    set +a
    "$ROOT/deliver/check-server-types.sh" "${location:-sin}" "${type:-cpx62}" ||
      die "set ai_node_type in ~/lab/deliver/deploy/prod.tfvars on the runner to an alternative"
    value=true ;;
  off) value=false ;;
esac

echo "==> AI node $action (terraform on the runner)"
rssh "set -o pipefail; cd ~/lab/deliver/deploy && sed -i 's/^ai_node[[:space:]]*=.*/ai_node                     = $value/' prod.tfvars &&
  set -a && . ~/.config/songlaa/lab.env && set +a &&
  terraform apply -input=false -auto-approve -var-file prod.tfvars $TARGETS | grep -E '^(Apply complete|Error|module\\..*(Creat|Destr).*complete)' || exit 1"

if [[ $action == on ]]; then
  echo "==> waiting for the node and the model (about 5 minutes)"
  rssh 'export KUBECONFIG=~/.kube/training-cluster-config
    for i in $(seq 1 60); do kubectl get nodes -l songlaa.com/ai=true --no-headers 2>/dev/null | grep -q " Ready" && break; sleep 10; done
    kubectl -n ai rollout status deploy/ollama --timeout=15m'
fi
status
