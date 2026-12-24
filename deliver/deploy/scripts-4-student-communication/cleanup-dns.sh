#!/usr/bin/env bash
# Delete DNS records that external-dns and cert-manager create in Cloudflare for the training
# cluster. They normally clean up themselves, but not when the cluster dies first.
# Records managed by Terraform (api.*) and the runner are left alone.
#
# Usage: cleanup-dns.sh [--dry-run]
set -euo pipefail

LAB_DOMAIN=${LAB_DOMAIN:-training.cluster.songlaa.com}
: "${TF_VAR_cloudflare_api_token:?not set}" "${TF_VAR_cloudflare_zone_id:?not set}"
[[ ${1:-} == "--dry-run" ]] && DRY=true || DRY=false

api="https://api.cloudflare.com/client/v4/zones/$TF_VAR_cloudflare_zone_id/dns_records"
auth="Authorization: Bearer $TF_VAR_cloudflare_api_token"
domain_re=${LAB_DOMAIN//./\\.}

# *.<domain> (ingress wildcard), its external-dns ownership TXT records, ACME challenge records
records=$(curl -sf -H "$auth" "$api?per_page=1000" | jq -r --arg d "$domain_re" '
  .result[]
  | select(.name | test("^(\\*|(a|aaaa|cname)-\\*|_acme-challenge)\\." + $d + "$"))
  | "\(.id) \(.type) \(.name)"')

if [[ -z $records ]]; then
  echo "No leftover records for $LAB_DOMAIN."
  exit 0
fi
while read -r id type name; do
  if $DRY; then
    echo "would delete: $type $name"
  else
    curl -sf -X DELETE -H "$auth" "$api/$id" >/dev/null && echo "deleted: $type $name"
  fi
done <<<"$records"
