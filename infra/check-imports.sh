#!/usr/bin/env bash
# Checks that every resource in every stack has an import block, and that
# every import block names a resource.
#
# Why: the state is a local cache, not in git. With one import block for
#      each resource, one apply rebuilds a lost or old state. A resource
#      without a block makes the next apply from an empty state try to
#      create it again.
# When: CI (infra-check.yml), and after each apply (infra-apply.yml).
#
# The ID of a new resource exists only after the apply on release. So with
# a base ref, a resource that is not on the base needs no block yet, and the
# check does not fail for it. After the apply, infra-apply.yml opens a PR
# with its block. A resource that is on the base must have a block.
#
# Usage: infra/check-imports.sh [--base <ref>] [<stack>...]
#   --base <ref>  Or IMPORTS_BASE=<ref>. The PR check gives
#                 origin/<base branch>. With no base, every resource must
#                 have a block. The apply job uses no base.
#   <stack>       Check only these stacks. Default: all stacks.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(git -C "$here" rev-parse --show-toplevel)"
base="${IMPORTS_BASE:-}"
stacks=()
while [ $# -gt 0 ]; do
  case "$1" in
    --base) base="${2:?--base needs a ref}"; shift 2 ;;
    --base=*) base="${1#--base=}"; shift ;;
    -*) echo "check-imports: unknown option $1" >&2; exit 2 ;;
    *) stacks+=("$1"); shift ;;
  esac
done
if [ ${#stacks[@]} -eq 0 ]; then
  for dir in "$here"/*/; do
    [ -f "$dir/versions.tf" ] && stacks+=("$(basename "$dir")")
  done
fi
if [ -n "$base" ] && ! git -C "$repo" rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
  echo "check-imports: the base ref $base does not exist. Fetch it (git fetch origin), or give no base." >&2
  exit 2
fi

# The resource addresses in the .tf text on stdin.
resource_addrs() {
  sed -nE 's/^resource "([^"]+)" "([^"]+)".*/\1.\2/p' | sort -u
}

status=0
for stack in "${stacks[@]}"; do
  dir="$here/$stack"
  [ -f "$dir/versions.tf" ] || { echo "check-imports: infra/$stack is not a stack" >&2; exit 2; }
  resources="$(cat "$dir"/*.tf | resource_addrs)"
  # Only the `to` of an import block. A moved block also has a `to`.
  imports="$(awk '/^import[[:space:]]*\{/ { b = 1 } /^}/ { b = 0 }
    b && match($0, /^[[:space:]]*to[[:space:]]*=[[:space:]]*[A-Za-z0-9_.-]+/) {
      s = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*to[[:space:]]*=[[:space:]]*/, "", s); print s
    }' "$dir"/*.tf | sort)"
  missing="$(comm -23 <(echo "$resources") <(echo "$imports"))"
  orphans="$(comm -13 <(echo "$resources") <(echo "$imports"))"
  new=""
  if [ -n "$base" ] && [ -n "$missing" ]; then
    rel="${dir#"$repo"/}"
    on_base="$(git -C "$repo" ls-tree --name-only "$base" -- "$rel/" | { grep '\.tf$' || true; } |
      while read -r f; do git -C "$repo" show "$base:$f"; done | resource_addrs)"
    new="$(comm -23 <(echo "$missing") <(echo "$on_base"))"
    missing="$(comm -12 <(echo "$missing") <(echo "$on_base"))"
  fi
  for r in $new; do
    echo "infra/$stack: resource $r is not on $base. It needs no import block yet. After the apply, the Infra apply workflow opens a PR with its block."
  done
  for r in $missing; do
    echo "infra/$stack: resource $r has no import block. Add one to imports.tf with the ID from ./tofu state show $r." >&2
    status=1
  done
  for r in $orphans; do
    echo "infra/$stack: import block for $r has no resource. Remove the block." >&2
    status=1
  done
  [ -n "$missing$orphans$new" ] || echo "infra/$stack: $(echo "$resources" | grep -c .) resources, each with an import block"
done
exit "$status"
