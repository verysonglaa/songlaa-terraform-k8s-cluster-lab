#!/usr/bin/env bash
# Destroy the training cluster and clean up leftover DNS records. Runs on the runner VM.
#
# Usage: ./destroy.sh [-y]      -y: no confirmation prompt
set -euo pipefail
cd "$(dirname "$0")"

LAB_ENV=${LAB_ENV:-$HOME/.config/songlaa/lab.env}
KUBECONFIG_FILE=${KUBECONFIG_FILE:-$HOME/.kube/training-cluster-config}

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[[ ${1:-} == "-y" ]] && YES=true || YES=false
# shellcheck source=/dev/null
[[ -f $LAB_ENV ]] && { set -a; . "$LAB_ENV"; set +a; }
[[ -f prod.tfvars ]] || die "prod.tfvars missing"

servers=$(terraform state list 2>/dev/null | grep -c 'hcloud_server\.' || true)
((servers > 0)) || echo "No servers in the Terraform state (already destroyed?)."
if ! $YES; then
  read -r -p "DESTROY the training cluster ($servers servers)? (y/N): " answer
  [[ $answer == [yY] ]] || { echo "Canceled."; exit 1; }
fi

step "backing up the wildcard certificate"
KUBECONFIG=$KUBECONFIG_FILE timeout 60 ./cert-backup.sh save || echo "    WARNING: no certificate backup (cluster not reachable?), a rebuild may request a new one"

step "terraform destroy"
if ! terraform destroy -input=false -auto-approve -var-file prod.tfvars; then
  # Usually the Kubernetes API is already gone or hangs (e.g. Argo CD finalizers). The in-cluster
  # objects disappear with the servers anyway, so forget them and destroy the infrastructure.
  step "retry without in-cluster resources"
  k8s=$(terraform state list | grep -E '(helm_release|kubernetes_[a-z_]+)\.' || true)
  [[ -z $k8s ]] || terraform state rm $k8s
  terraform destroy -input=false -auto-approve -var-file prod.tfvars
fi

step "cleaning up DNS records left by external-dns / cert-manager"
./scripts-4-student-communication/cleanup-dns.sh

rm -f "$KUBECONFIG_FILE"
echo
echo "Cluster destroyed. Remove the laptop context with: deliver/runner/kubeconfig.sh --remove"
