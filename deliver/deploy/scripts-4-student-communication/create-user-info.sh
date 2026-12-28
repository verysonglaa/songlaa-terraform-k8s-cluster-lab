#!/usr/bin/env bash
# Write trainee credentials, e-mail templates and the teacher sheet to current_instance/.
# Called by deploy.sh; can be re-run any time (e.g. after editing emails.txt) from deliver/deploy:
#   ./scripts-4-student-communication/create-user-info.sh
set -euo pipefail

EMAIL_LIST=${EMAIL_LIST:-scripts-4-student-communication/emails.txt}
TEACHER_ACCOUNTS=${TEACHER_ACCOUNTS:-1}
OUT_DIR=${OUT_DIR:-current_instance}
KUBECONFIG=${KUBECONFIG:-$HOME/.kube/training-cluster-config}
export KUBECONFIG

LAB_DOMAIN=${LAB_DOMAIN:-training.cluster.songlaa.com}
CONTAINER_TRAINING_URL=${CONTAINER_TRAINING_URL:-https://container-training.songlaa.com}
KUBERNETES_TRAINING_URL=${KUBERNETES_TRAINING_URL:-https://kubernetes-training.songlaa.com}
SLIDES=${SLIDES:-"Container: tbd
Kubernetes: tbd"}
SIGNATURE=${SIGNATURE:-"Gabriel & Philipp"}

die() { echo "ERROR: $*" >&2; exit 1; }
[[ -f $EMAIL_LIST ]] || die "$EMAIL_LIST not found"

count=$(terraform output -raw count-students)
prefix=$(terraform output -raw studentname-prefix)
passwords=$(terraform output -json student-passwords | jq -r '.[].result')
mapfile -t pw <<<"$passwords"
((${#pw[@]} == count)) || die "expected $count passwords from terraform output, got ${#pw[@]}"

headlamp_token=$(kubectl -n headlamp get secret read-only-user-token -o jsonpath='{.data.token}' | base64 -d)
welcome_token=$(kubectl -n welcome get secret token -o jsonpath='{.data.token}' | base64 -d)
teacher_token=$(kubectl -n welcome get secret teacher-token -o jsonpath='{.data.token}' | base64 -d)
viking_key=$(kubectl -n viking get secret viking-link -o jsonpath='{.data.secret}' 2>/dev/null | base64 -d || true)
viking_teacher=$(kubectl -n viking get secret teacher-token -o jsonpath='{.data.token}' 2>/dev/null | base64 -d || true)
viking_link() { # personal link to the viking app, same HMAC as the app and the welcome page
  [[ -n $viking_key ]] || return 0
  local t
  t=$(printf '%s' "$1" | openssl dgst -sha256 -hmac "$viking_key" | awk '{print substr($NF, 1, 20)}')
  echo "https://viking.$LAB_DOMAIN/?u=$1&t=$t"
}
argocd_password=$(terraform output -raw argocd-admin-password)

mapfile -t emails < <(grep '@' "$EMAIL_LIST" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
((TEACHER_ACCOUNTS + ${#emails[@]} <= count)) ||
  die "${#emails[@]} trainees + $TEACHER_ACCOUNTS teacher accounts > count-students ($count)"

capitalize() { local w=$1; echo "${w^}"; }
name_from_email() { # john.doe@x -> John Doe, j-p.de.vries@x -> J-p De Vries
  local local_part=${1%%@*} out="" part
  IFS='.' read -r -a parts <<<"$local_part"
  for part in "${parts[@]}"; do out+="$(capitalize "$part") "; done
  echo "${out% }"
}

umask 077
mkdir -p "$OUT_DIR"
csv=$OUT_DIR/accounts.csv
mails=$OUT_DIR/email-templates.txt
teacher=$OUT_DIR/teacher.md

echo "user,role,name,email,password,webshell,container_training,kubernetes_training,viking" >"$csv"
: >"$mails"

for ((i = 1; i <= count; i++)); do
  user="$prefix$i"
  password=${pw[i - 1]}
  webshell="https://$user:$password@$user.$LAB_DOMAIN"
  container="$CONTAINER_TRAINING_URL?n=$user"
  kubernetes="$KUBERNETES_TRAINING_URL?n=$user"
  viking=$(viking_link "$user")
  email="" name="" role="spare"
  if ((i <= TEACHER_ACCOUNTS)); then
    role="teacher"
  elif ((i - TEACHER_ACCOUNTS <= ${#emails[@]})); then
    role="trainee"
    email=${emails[i - TEACHER_ACCOUNTS - 1]}
    name=$(name_from_email "$email")
  fi
  echo "$user,$role,$name,$email,$password,$webshell,$container,$kubernetes,$viking" >>"$csv"

  [[ $role == trainee ]] || continue
  cat >>"$mails" <<EOF
--------------------------------------------------------------------------------
To: $name <$email>
Subject: Container and Kubernetes Training Information for $name

Hi $name,

Welcome to your Container and Kubernetes Training. You can access your personal course materials at:

Container Training:  $container
Kubernetes Training: $kubernetes
${viking:+
Your viking boat and house, they grow with every lab you finish:
$viking
}
The personalized training environment is pre-configured with all necessary tools:
$webshell
User: $user
Password: $password

Headlamp (Kubernetes UI): https://kubedashboard.$LAB_DOMAIN
You log in with your own token, see the troubleshooting lab.

The slides used during the training are available here:
$SLIDES

We wish you a great training!

$SIGNATURE

EOF
done

cat >"$teacher" <<EOF
# Training cluster $LAB_DOMAIN

Generated $(date '+%Y-%m-%d %H:%M %Z'). Accounts: $count ($TEACHER_ACCOUNTS teacher, ${#emails[@]} trainees, $((count - TEACHER_ACCOUNTS - ${#emails[@]})) spare), see accounts.csv.

## Lab guides and solutions (trainers only, Cloudflare Access)

- $CONTAINER_TRAINING_URL/teacher/
- $KUBERNETES_TRAINING_URL/teacher/

## Argo CD

- https://argocd.$LAB_DOMAIN
- user: admin
- password: $argocd_password

## Headlamp (read-only token for demos, trainees use their own token)

- https://kubedashboard.$LAB_DOMAIN
- token: $headlamp_token

## Welcome page

Teacher view (all accounts including admin accounts, webshell status):
https://welcome.$LAB_DOMAIN/teacher?token=$teacher_token

The trainee view https://welcome.$LAB_DOMAIN/?token=$welcome_token lists ALL accounts with their
passwords, so trainees can pick one. Only share this token if accounts are handed out in the room,
not when trainees receive personal e-mails.

## Vikings (lab progress)

https://viking.$LAB_DOMAIN/teacher?token=$viking_teacher

## kubectl

- runner: export KUBECONFIG=$KUBECONFIG
- laptop: deliver/runner/kubeconfig.sh --use   (context songlaa-training)
EOF

echo "Wrote $csv, $mails ($((${#emails[@]})) e-mails), $teacher"
