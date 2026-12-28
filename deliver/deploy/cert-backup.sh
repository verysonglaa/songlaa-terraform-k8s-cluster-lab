#!/usr/bin/env bash
# Back up and check the Let's Encrypt wildcard certificate of the training cluster, so a rebuilt
# cluster can reuse it instead of requesting a new one (rate limit: 5 identical certificates per week).
#
# Usage (from deliver/deploy, KUBECONFIG pointing to the cluster for "save"):
#   ./cert-backup.sh save            write certs/wildcard.json from the cluster secret
#   ./cert-backup.sh check [days]    exit 0 if certs/wildcard.json is valid for at least <days> (default 14)
set -euo pipefail
cd "$(dirname "$0")"

FILE=${CERT_BACKUP_FILE:-certs/wildcard.json}
DOMAIN=${LAB_DOMAIN:-training.cluster.songlaa.com}

cert_of() { jq -r '.data["tls.crt"]' "$1" | base64 -d; }

valid_for() { # valid_for <file> <days>
  [[ -s $1 ]] || return 1
  cert_of "$1" | openssl x509 -noout -checkend $(($2 * 86400)) >/dev/null 2>&1 || return 1
  cert_of "$1" | openssl x509 -noout -ext subjectAltName 2>/dev/null | grep -q "DNS:\*\.$DOMAIN"
}

expiry() { cert_of "$1" | openssl x509 -noout -enddate | cut -d= -f2; }

case ${1:-} in
  save)
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    kubectl -n cert-manager get secret songlaa-wildcard -o json |
      jq '{apiVersion, kind, type, data,
           metadata: {name: .metadata.name, namespace: .metadata.namespace,
                      annotations: (.metadata.annotations // {}), labels: (.metadata.labels // {})}}' >"$tmp"
    valid_for "$tmp" 1 || { echo "cluster secret songlaa-wildcard has no valid certificate, backup not changed" >&2; exit 1; }
    umask 077
    mkdir -p "$(dirname "$FILE")"
    if [[ -s $FILE ]] && cmp -s <(cert_of "$FILE") <(cert_of "$tmp"); then
      echo "certificate backup is up to date (valid until $(expiry "$FILE"))"
    else
      install -m 600 "$tmp" "$FILE"
      echo "saved certificate backup $FILE (valid until $(expiry "$FILE"))"
    fi
    ;;
  check)
    days=${2:-14}
    if valid_for "$FILE" "$days"; then
      echo "certificate backup valid until $(expiry "$FILE")"
    else
      echo "no certificate backup valid for $days more days" >&2
      exit 1
    fi
    ;;
  *)
    echo "usage: $0 save|check [days]" >&2
    exit 2
    ;;
esac
