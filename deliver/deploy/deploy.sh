#!/usr/bin/env bash
# Create or update the training cluster, wait until it is usable and write the trainee credentials.
# Runs on the runner VM (Terraform state lives there).
#
# Usage: ./deploy.sh [-y]      -y: no confirmation prompt
set -euo pipefail
cd "$(dirname "$0")"

LAB_ENV=${LAB_ENV:-$HOME/.config/songlaa/lab.env}
KUBECONFIG_FILE=${KUBECONFIG_FILE:-$HOME/.kube/training-cluster-config}
EMAIL_LIST=${EMAIL_LIST:-scripts-4-student-communication/emails.txt}
TEACHER_ACCOUNTS=${TEACHER_ACCOUNTS:-1} # user1..userN are teacher accounts, trainees follow
SPARE_ACCOUNTS=${SPARE_ACCOUNTS:-1}     # unassigned accounts at the end (late registrations)
WAIT_TIMEOUT=${WAIT_TIMEOUT:-1500}      # seconds to wait for Argo CD and the webshells

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[[ ${1:-} == "-y" ]] && YES=true || YES=false

# --- preflight ---------------------------------------------------------------------------------
# shellcheck source=/dev/null
[[ -f $LAB_ENV ]] && { set -a; . "$LAB_ENV"; set +a; }
for v in TF_VAR_hcloud_api_token TF_VAR_cloudflare_api_token TF_VAR_cloudflare_zone_id; do
  [[ -n $(printenv "$v") ]] || die "$v is not set (expected in $LAB_ENV)"
done
[[ -f prod.tfvars ]] || die "prod.tfvars missing: cp prod.tfvars.example prod.tfvars and adjust it"
[[ -f $EMAIL_LIST ]] || die "$EMAIL_LIST missing: one trainee e-mail per line (see emails.txt.example)"
for bin in terraform kubectl jq; do command -v $bin >/dev/null || die "$bin not installed"; done

trainees=$(grep -c '@' "$EMAIL_LIST" || true)
needed=$((TEACHER_ACCOUNTS + trainees + SPARE_ACCOUNTS))
configured=$(sed -n 's/^[[:space:]]*count-students[[:space:]]*=[[:space:]]*\([0-9]*\).*/\1/p' prod.tfvars)
[[ -n $configured ]] || die "count-students not set in prod.tfvars"
echo "Trainees in $EMAIL_LIST: $trainees, teacher accounts: $TEACHER_ACCOUNTS, spare: $SPARE_ACCOUNTS -> need $needed accounts"
echo "count-students in prod.tfvars: $configured"
((configured >= needed)) || die "set count-students = $needed (or more) in prod.tfvars"

if ! $YES; then
  read -r -p "Create/update the cluster now? (y/N): " answer
  [[ $answer == [yY] ]] || { echo "Canceled."; exit 1; }
fi

# --- terraform ---------------------------------------------------------------------------------
step "terraform apply"
terraform init -input=false -upgrade >/dev/null

# Reuse the wildcard certificate of the previous cluster (Let's Encrypt rate limits). Only for a new
# cluster: an existing one already has the secret.
RESTORE=module.training-cluster.kubernetes_secret_v1.wildcard_restore[0]
unset TF_VAR_wildcard_tls_backup
if ! terraform state list 2>/dev/null | grep -q 'hcloud_server.controlplane'; then
  if ./cert-backup.sh check 14; then
    TF_VAR_wildcard_tls_backup=$(cat certs/wildcard.json)
    export TF_VAR_wildcard_tls_backup
    echo "    the new cluster reuses the backed up wildcard certificate"
  else
    echo "    cert-manager requests a new wildcard certificate from Let's Encrypt"
  fi
fi
terraform apply -input=false -auto-approve -var-file prod.tfvars
# forget the restored secret, cert-manager owns it now (later runs must not delete it)
if terraform state list 2>/dev/null | grep -qF "$RESTORE"; then
  terraform state rm "$RESTORE" >/dev/null
fi
unset TF_VAR_wildcard_tls_backup

mkdir -p "$(dirname "$KUBECONFIG_FILE")"
(umask 077 && terraform output -raw training-kubeconfig > "$KUBECONFIG_FILE")
export KUBECONFIG=$KUBECONFIG_FILE

# --- wait until the cluster is usable ----------------------------------------------------------
wait_until() { # wait_until <description> <command...>
  local desc=$1; shift
  local start=$SECONDS
  until "$@" >/dev/null 2>&1; do
    ((SECONDS - start < WAIT_TIMEOUT)) || die "timeout waiting for: $desc"
    sleep 15
  done
  echo "    ok: $desc ($((SECONDS - start))s)"
}
apps_ready() {
  local apps
  apps=$(kubectl -n argocd get applications.argoproj.io --no-headers \
    -o custom-columns=S:.status.sync.status,H:.status.health.status) || return 1
  [[ -n $apps ]] && ! grep -qv 'Synced *Healthy' <<<"$apps"
}
webshells_ready() {
  local want ready
  want=$(terraform output -raw count-students)
  ready=$(kubectl get deploy -A -l app.kubernetes.io/name=webshell --no-headers \
    -o custom-columns=R:.status.availableReplicas | grep -c '^1$' || true)
  ((ready >= want))
}

step "waiting for the cluster (timeout ${WAIT_TIMEOUT}s)"
wait_until "Kubernetes API" kubectl get --raw /readyz
wait_until "all Argo CD applications Synced/Healthy" apps_ready
wait_until "wildcard certificate" kubectl -n cert-manager wait certificate/songlaa-wildcard --for=condition=Ready --timeout=5s
wait_until "all webshells available" webshells_ready

step "backing up the wildcard certificate"
./cert-backup.sh save || echo "    WARNING: certificate backup failed"

# --- welcome page links ------------------------------------------------------------------------
CONTAINER_TRAINING_URL=${CONTAINER_TRAINING_URL:-https://container-training.songlaa.com}
KUBERNETES_TRAINING_URL=${KUBERNETES_TRAINING_URL:-https://kubernetes-training.songlaa.com}
TRAINING_LINKS=${TRAINING_LINKS:-"Container training=$CONTAINER_TRAINING_URL,Kubernetes training=$KUBERNETES_TRAINING_URL"}
step "welcome page links: $TRAINING_LINKS"
kubectl -n welcome create configmap welcome-config --from-literal=TRAINING_LINKS="$TRAINING_LINKS" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n welcome rollout restart deployment/welcome >/dev/null
export CONTAINER_TRAINING_URL KUBERNETES_TRAINING_URL

# --- credentials -------------------------------------------------------------------------------
step "writing trainee credentials"
TEACHER_ACCOUNTS=$TEACHER_ACCOUNTS EMAIL_LIST=$EMAIL_LIST ./scripts-4-student-communication/create-user-info.sh

cat <<EOF

Done. Everything you need is in $(pwd)/current_instance/:
  teacher.md            Argo CD admin, Headlamp token, welcome page, kubectl access
  email-templates.txt   one e-mail per trainee
  accounts.csv          all accounts (also spare and teacher accounts)

kubectl on this machine:  export KUBECONFIG=$KUBECONFIG_FILE
kubectl on your laptop:   deliver/runner/kubeconfig.sh --use   (run it on the laptop)
EOF
