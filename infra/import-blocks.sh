#!/usr/bin/env bash
# Writes the import blocks for the resources of a stack that have none.
# infra-apply.yml runs it after an apply on release, then opens a PR with
# the blocks. See check-imports.sh for why each resource needs a block.
#
# Two steps, because the job that reads the state has the Cloudflare token,
# and the job that opens the PR must not have it:
#
#   infra/import-blocks.sh ids <state.json>
#     Reads the output of `tofu show -json`. Prints one line for each
#     resource: <address> TAB <import ID>. The ID is empty when this script
#     does not know the ID format of the resource type.
#
#   infra/import-blocks.sh add <stack> <ids.tsv>
#     Adds a block to infra/<stack>/imports.tf for each resource in the code
#     that has no block. Prints the addresses that have no known ID format.
#     A person must add those blocks.
#
# The ID formats are in the Import section of each resource's docs:
# https://registry.terraform.io/providers/cloudflare/cloudflare/latest/docs
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

ids() {
  jq -r '
    def join_all: if any(.[]; . == null or . == "") then "" else join("/") end;
    .values.root_module.resources[]?
    | select(.mode == "managed")
    | . as $r | .values as $v
    | (if $r.type == "cloudflare_zone" then [$v.id]
       elif $r.type == "cloudflare_dns_record" then [$v.zone_id, $v.id]
       elif $r.type == "cloudflare_zone_setting" then [$v.zone_id, $v.setting_id]
       elif $r.type == "cloudflare_r2_bucket" then [$v.account_id, $v.name, $v.jurisdiction]
       elif $r.type == "cloudflare_zero_trust_tunnel_cloudflared" then [$v.account_id, $v.id]
       elif $r.type == "cloudflare_zero_trust_access_policy" then [$v.account_id, $v.id]
       elif $r.type == "cloudflare_zero_trust_access_application" then
         (if ($v.account_id // "") != "" then ["accounts", $v.account_id, $v.id]
          else ["zones", $v.zone_id, $v.id] end)
       else [null] end) as $parts
    | "\($r.address)\t\($parts | join_all)"
  ' "$1"
}

add() {
  local stack="$1" tsv="$2" dir="$here/$1" addr id header=0
  [ -f "$dir/versions.tf" ] || { echo "import-blocks: infra/$stack is not a stack" >&2; exit 2; }
  while IFS=$'\t' read -r addr id; do
    [ -n "$addr" ] || continue
    # Only resources in the code, and only those with no block.
    grep -qE "^resource \"${addr%%.*}\" \"${addr#*.}\"" "$dir"/*.tf || continue
    grep -qE "^[[:space:]]*to[[:space:]]*=[[:space:]]*${addr//./\\.}[[:space:]]*$" "$dir"/*.tf && continue
    if [ -z "$id" ]; then
      echo "$addr"
      continue
    fi
    if [ "$header" = 0 ]; then
      printf '\n# Written by infra/import-blocks.sh from the state after an apply.\n' >>"$dir/imports.tf"
      header=1
    fi
    printf '\nimport {\n  to = %s\n  id = "%s"\n}\n' "$addr" "$id" >>"$dir/imports.tf"
  done <"$tsv"
}

case "${1:-}" in
  ids) [ $# -eq 2 ] || { echo "usage: infra/import-blocks.sh ids <state.json>" >&2; exit 2; }; ids "$2" ;;
  add) [ $# -eq 3 ] || { echo "usage: infra/import-blocks.sh add <stack> <ids.tsv>" >&2; exit 2; }; add "$2" "$3" ;;
  *) echo "usage: infra/import-blocks.sh ids <state.json> | add <stack> <ids.tsv>" >&2; exit 2 ;;
esac
