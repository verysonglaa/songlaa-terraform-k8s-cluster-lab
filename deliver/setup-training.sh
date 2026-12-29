#!/usr/bin/env bash
# Run on your laptop: set up a complete training environment in one go.
#   1. asks for the number of trainees, the location and the kind of training
#   2. creates (or updates) the runner VM and copies lab.env to it
#   3. writes prod.tfvars and emails.txt on the runner and runs deploy.sh there
#   4. copies the account files to deliver/deploy/current_instance/ and adds the kubectl context
#   5. prints the accounts, websites, Argo CD password and the teacher access
# Certificates from ~/.config/songlaa/certs (deliver/backup-certs.sh) are reused, see README.
#
# Usage: deliver/setup-training.sh
# Answers can be preset with env vars (no prompt then):
#   TRAINEES=<n> LOCATION=sin|de TRAINING=standard|security
#   (standard: container + Kubernetes training, security: container security + Kubernetes security;
#    the webshell always has Docker/dind, rootless for the security training)
#   EMAILS=<file with one trainee e-mail per line, optional> WORKERS=<n> USE_CONTEXT=y|n
#   AI=y|n (shared LLM for the AI labs on an own node, switch the node with deliver/ai-node.sh)
#   CONTROLPLANE_TYPE, WORKER_TYPE, AI_NODE_TYPE: other server types, e.g. when one is sold out
# Requires ~/.config/songlaa/lab.env (TF_VAR_hcloud_api_token, TF_VAR_cloudflare_api_token,
# TF_VAR_cloudflare_zone_id, TF_VAR_allowed_source_ips) and the SSH keys of deliver/runner.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=lib/ssh-agent.sh
. "$ROOT/deliver/lib/ssh-agent.sh"
ensure_ssh_agent "" "$@"
LAB_ENV=${LAB_ENV:-$HOME/.config/songlaa/lab.env}
HOST=runner.training.cluster.songlaa.com
TEACHER_ACCOUNTS=1
SPARE_ACCOUNTS=1
CONTROLPLANE_TYPE=${CONTROLPLANE_TYPE:-cpx32}
WORKER_TYPE=${WORKER_TYPE:-cpx42}
AI_NODE_TYPE=${AI_NODE_TYPE:-cpx62}

die() { echo "ERROR: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }
ask() { # ask <var> <prompt> <default>
  local var=$1 prompt=$2 default=$3 answer
  [[ -n ${!var:-} ]] && return
  read -r -p "$prompt [$default]: " answer
  printf -v "$var" '%s' "${answer:-$default}"
}

# --- preflight ---------------------------------------------------------------------------------
[[ -f $LAB_ENV ]] || die "$LAB_ENV missing (see deliver/runner/README.md)"
set -a
# shellcheck source=/dev/null
. "$LAB_ENV"
set +a
for v in TF_VAR_hcloud_api_token TF_VAR_cloudflare_api_token TF_VAR_cloudflare_zone_id TF_VAR_allowed_source_ips; do
  [[ -n $(printenv "$v") ]] || die "$v is not set in $LAB_ENV"
done
for bin in terraform ssh openssl kubectl jq column; do command -v $bin >/dev/null || die "$bin not installed"; done

# --- questions ---------------------------------------------------------------------------------
echo "songlaa training setup"
echo
ask TRAINEES "Number of trainees (without teacher)" 12
[[ $TRAINEES =~ ^[0-9]+$ ]] && ((TRAINEES >= 1)) || die "invalid number of trainees: $TRAINEES"
ask LOCATION "Location: sin (Singapore) or de (Nuremberg, Germany)" sin
case $LOCATION in
  sin) location=sin networkzone=ap-southeast location_name="Singapore (sin)" ;;
  de | nbg1) location=nbg1 networkzone=eu-central location_name="Nuremberg (nbg1)" ;;
  *) die "unknown location: $LOCATION (sin or de)" ;;
esac
ask TRAINING "Training: standard (container + Kubernetes) or security (container security + Kubernetes security, rootless Docker)" standard
case $TRAINING in
  standard)
    rootless=false container_url=https://container-training.songlaa.com training_url=https://kubernetes-training.songlaa.com
    links="Container training=$container_url,Kubernetes training=$training_url" ;;
  security)
    rootless=true container_url=https://container-security.songlaa.com training_url=https://kubernetes-security.songlaa.com
    links="Container security training=$container_url,Kubernetes security training=$training_url" ;;
  *) die "unknown training: $TRAINING (standard or security)" ;;
esac
per_worker=6
ask EMAILS "File with trainee e-mails, one per line (empty: placeholder names)" ""

emails=()
if [[ -n $EMAILS ]]; then
  [[ -f $EMAILS ]] || die "$EMAILS not found"
  mapfile -t emails < <(grep '@' "$EMAILS" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  ((${#emails[@]} <= TRAINEES)) || die "$EMAILS has ${#emails[@]} e-mails, more than $TRAINEES trainees"
fi
for ((i = ${#emails[@]} + 1; i <= TRAINEES; i++)); do emails+=("trainee.$(printf %02d "$i")@example.invalid"); done

accounts=$((TEACHER_ACCOUNTS + TRAINEES + SPARE_ACCOUNTS))
default_workers=$(((accounts + per_worker - 1) / per_worker))
((default_workers < 2)) && default_workers=2 # Longhorn keeps 2 replicas per volume
ask WORKERS "Worker nodes ($WORKER_TYPE, about $per_worker webshells each)" "$default_workers"
[[ $WORKERS =~ ^[0-9]+$ ]] && ((WORKERS >= 2)) || die "invalid worker count: $WORKERS (minimum 2)"
ask AI "Shared LLM for the AI labs on an own node ($AI_NODE_TYPE)? (y/n)" n
case $AI in
  [yY]) ai=true ai_summary="shared LLM (Ollama) on 1 AI node ($AI_NODE_TYPE), switch it with deliver/ai-node.sh on|off" ;;
  [nN]) ai=false ai_summary="no" ;;
  *) die "invalid answer for AI: $AI (y or n)" ;;
esac

step "Hetzner: can the server types be ordered in $location now?"
types=("$CONTROLPLANE_TYPE" "$WORKER_TYPE")
$ai && types+=("$AI_NODE_TYPE")
"$ROOT/deliver/check-server-types.sh" "$location" "${types[@]}" ||
  die "choose other types, e.g. WORKER_TYPE=<alternative> $0 (or another location)"

cat <<EOF

Summary
  training:   $TRAINING ($container_url, $training_url), rootless Docker: $rootless
  location:   $location_name
  accounts:   $accounts (user1 teacher, $TRAINEES trainees, 1 spare)
  cluster:    3 controlplanes ($CONTROLPLANE_TYPE), $WORKERS workers ($WORKER_TYPE)
  AI:         $ai_summary
  runner:     $HOST (nbg1)
EOF
read -r -p "Create everything now? This takes about 30 minutes. (y/N): " answer
[[ $answer == [yY] ]] || { echo "Canceled."; exit 1; }

# --- runner ------------------------------------------------------------------------------------
step "runner: terraform apply"
cd "$ROOT/deliver/runner"
terraform init -input=false >/dev/null
old_id=$(terraform state show -no-color hcloud_server.runner 2>/dev/null | sed -n 's/^ *id *= *"\(.*\)"/\1/p' || true)
if [[ -z $old_id ]]; then
  runner_type=$(sed -n '/variable "server_type"/,/}/s/.*default *= *"\([^"]*\)".*/\1/p' variables.tf)
  runner_location=$(sed -n '/variable "location"/,/}/s/.*default *= *"\([^"]*\)".*/\1/p' variables.tf)
  "$ROOT/deliver/check-server-types.sh" "$runner_location" "$runner_type" ||
    die "the runner type cannot be ordered, set server_type/location in deliver/runner/variables.tf"
fi
terraform apply -input=false -auto-approve >/dev/null
runner_ip=$(terraform output -raw ipv4)
new_id=$(terraform state show -no-color hcloud_server.runner | sed -n 's/^ *id *= *"\(.*\)"/\1/p')
# a new runner has a new SSH host key; the TLS certificate of the 443 tunnel authenticates the host
[[ $old_id != "$new_id" ]] && ssh-keygen -R "$HOST" >/dev/null 2>&1 || true
echo "    runner $runner_ip (server $new_id)"

ssh_opts=(-o "ProxyCommand=openssl s_client -quiet -verify_return_error -alpn ssh -servername $HOST -connect $runner_ip:443 2>/dev/null"
  -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30 -o ConnectTimeout=15)
[[ -n ${RUNNER_KEY:-} ]] && ssh_opts+=(-i "$RUNNER_KEY" -o IdentitiesOnly=yes)
rssh() { ssh "${ssh_opts[@]}" "runner@$HOST" "$@"; }

step "runner: waiting for cloud-init (certificate, code-server, repository)"
start=$SECONDS
until rssh 'test -f /var/lib/runner-setup.done' 2>/dev/null; do
  ((SECONDS - start < 900)) || die "runner not ready after 15 minutes, see /var/log/runner-setup.log on the runner"
  sleep 20
done
echo "    ok ($((SECONDS - start))s)"

step "runner: lab.env, prod.tfvars and emails.txt"
rssh 'mkdir -p ~/.config/songlaa && umask 077 && cat > ~/.config/songlaa/lab.env' <"$LAB_ENV"
rssh 'cd ~/lab && git pull -q --ff-only'
cert_dir=${CERT_DIR:-$HOME/.config/songlaa/certs}
if [[ -s $cert_dir/wildcard.json ]]; then
  # deploy.sh reuses it for a new cluster if it is still valid for 14 days
  rssh 'mkdir -p ~/lab/deliver/deploy/certs && umask 077 && cat > ~/lab/deliver/deploy/certs/wildcard.json' <"$cert_dir/wildcard.json"
  echo "    copied the wildcard certificate backup to the runner"
fi
rssh 'cat > ~/lab/deliver/deploy/prod.tfvars' <<EOF
# written by deliver/setup-training.sh ($TRAINING, $(date '+%Y-%m-%d'))
user-vms-enabled            = false
user-vms-unattached-count   = 0
user-vms-unattached-enabled = false
worker_count                = $WORKERS
count-students              = $accounts
location                    = "$location"
networkzone                 = "$networkzone"
dind-enabled                = true
dind-rootless               = $rootless
dind-persistence-enabled    = true
controlplane_type           = "$CONTROLPLANE_TYPE"
worker_type                 = "$WORKER_TYPE"
ai_enabled                  = $ai
ai_node                     = $ai
ai_node_type                = "$AI_NODE_TYPE"
EOF
printf '%s\n' "${emails[@]}" | rssh 'umask 077 && cat > ~/lab/deliver/deploy/scripts-4-student-communication/emails.txt'

# --- cluster -----------------------------------------------------------------------------------
step "cluster: deploy.sh on the runner (output follows)"
rssh "cd ~/lab/deliver/deploy && CONTAINER_TRAINING_URL=$container_url KUBERNETES_TRAINING_URL=$training_url TRAINING_LINKS='$links' ./deploy.sh -y"

# --- laptop ------------------------------------------------------------------------------------
step "laptop: certificate backups"
RUNNER_IP=$runner_ip "$ROOT/deliver/backup-certs.sh"

step "laptop: account files and kubectl context"
RUNNER_IP=$runner_ip "$ROOT/deliver/runner/fetch-accounts.sh"
ask USE_CONTEXT "Switch kubectl to context songlaa-training now? (y/n)" y
if [[ $USE_CONTEXT == [yY] ]]; then
  RUNNER_IP=$runner_ip "$ROOT/deliver/runner/kubeconfig.sh" --use
else
  RUNNER_IP=$runner_ip "$ROOT/deliver/runner/kubeconfig.sh"
fi

out=$ROOT/deliver/deploy/current_instance
code_server_password=$(terraform -chdir="$ROOT/deliver/runner" output -raw code_server_password)
{
  echo "# Training environment ($TRAINING, $location_name)"
  echo
  echo "## Accounts"
  echo
  echo '```'
  cut -d, -f1-5 "$out/accounts.csv" | column -s, -t
  echo '```'
  echo
  echo "Webshell: https://<user>:<password>@<user>.training.cluster.songlaa.com (full links in accounts.csv)"
  echo
  echo "## Websites"
  echo
  echo "- Trainings: $container_url/?n=<user> and $training_url/?n=<user>"
  echo "- Runner (code-server): https://$HOST (password: $code_server_password)"
  echo
  echo "## Teacher site access"
  echo
  echo "$container_url/teacher/ and $training_url/teacher/ are protected by Cloudflare Access: log in with your trainer e-mail (one-time PIN)."
  echo
  sed '1,/^Generated/d' "$out/teacher.md"
} >"$out/summary.md"
chmod 600 "$out/summary.md"

echo
cat "$out/summary.md"
cat <<EOF

All files (only readable by you, not in git): $out
  summary.md            this overview
  accounts.csv          all accounts with webshell and training links
  email-templates.txt   one e-mail per trainee
  teacher.md            Argo CD, Headlamp, welcome page
EOF
