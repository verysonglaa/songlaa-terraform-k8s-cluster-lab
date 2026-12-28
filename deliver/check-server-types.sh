#!/usr/bin/env bash
# Check that Hetzner can deliver server types in a location right now. Hetzner Cloud cannot reserve
# capacity, a sold out type fails with resource_unavailable in the middle of terraform apply.
#
# Usage: check-server-types.sh <location> <type>...
# Prints one line per type with available alternatives; exit code 1 if a type cannot be ordered.
# Requires TF_VAR_hcloud_api_token (lab.env).
set -euo pipefail

(($# >= 2)) || { echo "usage: $0 <location> <type>..." >&2; exit 2; }
location=$1
shift
[[ -n ${TF_VAR_hcloud_api_token:-} ]] || { echo "TF_VAR_hcloud_api_token is not set" >&2; exit 2; }

# same architecture with at least the same resources, cheapest first
declare -A ALTERNATIVES=(
  [cpx22]="cpx32 cpx42"
  [cpx32]="cpx42 ccx23"
  [cpx42]="cpx52 ccx33"
  [cpx52]="cpx62 ccx33"
  [cpx62]="ccx33 ccx43"
)

types=$(curl -fsS -H "Authorization: Bearer $TF_VAR_hcloud_api_token" \
  "https://api.hetzner.cloud/v1/server_types?per_page=50") || { echo "Hetzner API not reachable" >&2; exit 2; }

orderable() { # orderable <type>: available in the location and not deprecated there
  jq -e --arg t "$1" --arg l "$location" \
    '.server_types[] | select(.name == $t) | .locations[] | select(.name == $l and .available and .deprecation == null)' \
    <<<"$types" >/dev/null
}

rc=0
for t in "$@"; do
  if orderable "$t"; then
    echo "    ok: $t in $location"
    continue
  fi
  rc=1
  alt=()
  for a in ${ALTERNATIVES[$t]:-}; do orderable "$a" && alt+=("$a"); done
  echo "    NOT AVAILABLE: $t in $location, alternatives: ${alt[*]:-none in $location, try another location}"
done
exit $rc
