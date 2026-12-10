#!/usr/bin/env bash
# privacy-check.sh: find home details in new text before it goes public.
#
# Usage:
#   scripts/privacy-check.sh                  # the added lines of the staged diff (pre-commit)
#   scripts/privacy-check.sh --range A...B    # the added lines of a diff range (CI)
#   scripts/privacy-check.sh --stdin          # each line of stdin (an issue or PR body)
#   scripts/privacy-check.sh --all            # each line of each tracked file
#   scripts/privacy-check.sh --no-denylist    # do not read the private list (CI)
#
# The generic patterns are public:
#   - a MAC address, except a dummy one (see is_dummy_mac)
#   - a network interface name with a MAC in it (enx + 12 hex digits),
#     except a dummy one
#   - a coordinate with 3 or more decimals after a lat or lon key, or a
#     lat,lon pair with 4 or more decimals
#   - "flat <number>"
# The private list (~/.config/seanorepo/privacy-denylist, outside git) gives
# more patterns: one ERE on each line. A line that starts with "#" is a
# comment. All matching ignores case.
#
# The report gives path:line only (for stdin: the line number). It never
# shows the matched text, because the report can go to a public CI log.
# A line that contains "privacy-ok:" is not checked. Give the reason after it.
#
# Exit 0: no match. Exit 1: a match. Exit 2: a usage error.

set -euo pipefail

mode=staged
range=
use_denylist=1
denylist="${PRIVACY_DENYLIST:-$HOME/.config/seanorepo/privacy-denylist}"

while [ $# -gt 0 ]; do
  case "$1" in
    --range)
      mode=range
      range="${2:?--range needs a value, for example origin/main...HEAD}"
      shift 2
      ;;
    --stdin) mode=stdin; shift ;;
    --all) mode=all; shift ;;
    --no-denylist) use_denylist=0; shift ;;
    -h | --help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "privacy-check: unknown argument: $1" >&2; exit 2 ;;
  esac
done

mac_re='([0-9a-f]{2}[:-]){5}[0-9a-f]{2}'
enx_re='enx[0-9a-f]{12}'
# A lat or lon key, then a number with 3 or more decimals.
coord_key_re='(lat|lon|lng|latitude|longitude)[a-z_]*["'"'"']?[[:space:]]*[:=][[:space:]]*-?[0-9]{1,3}\.[0-9]{3,}'
# A lat,lon pair: a 2-digit latitude, a comma, a longitude. Both have 4 or
# more decimals: with 3, shader constants and car lengths also match.
coord_pair_re='(^|[^0-9.])-?[1-8][0-9]\.[0-9]{4,}[[:space:]]*,[[:space:]]*-?[0-9]{1,3}\.[0-9]{4,}'
flat_re='flat[[:space:]]+[0-9]+'

patterns=("$mac_re" "$enx_re" "$coord_key_re" "$coord_pair_re" "$flat_re")
if [ "$use_denylist" = 1 ] && [ -f "$denylist" ]; then
  while IFS= read -r p || [ -n "$p" ]; do
    p="${p%$'\r'}"
    case "$p" in '' | '#'*) continue ;; esac
    patterns+=("$p")
  done < "$denylist"
fi

# A dummy MAC: zeros at the start, a well-known example, broadcast, or an
# address set by software (the locally administered bit) that ends in
# 00:00:0N. None of these identifies hardware.
is_dummy_mac() {
  local m
  m="$(printf '%s' "$1" | tr 'A-F-' 'a-f:')"
  case "$m" in
    00:00:00:* | 02:00:00:* | aa:bb:cc:* | 11:22:33:* | ff:ff:ff:ff:ff:ff) return 0 ;;
    ?[26ae]:??:??:00:00:0?) return 0 ;;
  esac
  return 1
}

# Each input line is "place:N:text". The place is a path, or the word
# "line" for stdin.
added_lines() {
  awk '
    /^diff --git / { hunk = 0; next }
    !hunk && /^\+\+\+ / { path = substr($0, 5); sub(/^b\//, "", path); next }
    /^@@ / {
      hunk = 1
      split($3, a, ","); line = substr(a[1], 2) + 0
      next
    }
    hunk && /^\+/ { print path ":" line ":" substr($0, 2); line++; next }
  '
}

case "$mode" in
  staged) input="$(git diff --cached -U0 --no-color --no-ext-diff | added_lines)" ;;
  range) input="$(git diff "$range" -U0 --no-color --no-ext-diff | added_lines)" ;;
  stdin) input="$(awk '{ print "line:" NR ":" $0 }')" ;;
  all)
    # Only the lines that can match go through the full check.
    args=()
    for p in "${patterns[@]}"; do args+=(-e "$p"); done
    input="$(git grep -n -I -i -E "${args[@]}" -- . || true)"
    ;;
esac
[ -n "$input" ] || exit 0

# Split each line into its place and its text. Line N of $locs and line N
# of $text come from the same input line.
locs="$(printf '%s\n' "$input" | awk '{ match($0, /:[0-9]+:/); print substr($0, 1, RSTART + RLENGTH - 2) }')"
text="$(printf '%s\n' "$input" | awk '{ match($0, /:[0-9]+:/); print substr($0, RSTART + RLENGTH) }')"

hits=""
for p in "${patterns[@]}"; do
  if [ "$p" = "$mac_re" ] || [ "$p" = "$enx_re" ]; then
    while IFS=: read -r n m; do
      # enxAABBCCDDEEFF names the MAC aa:bb:cc:dd:ee:ff.
      case "$m" in [eE][nN][xX]*) m="$(printf '%s' "${m:3}" | sed 's/../&:/g; s/:$//')" ;; esac
      is_dummy_mac "$m" || hits="$hits$n"$'\n'
    done < <(grep -n -o -i -E -- "$p" <<< "$text" || true)
  else
    hits="$hits$(grep -n -i -E -- "$p" <<< "$text" | cut -d: -f1 || true)"$'\n'
  fi
done
skip="$(grep -n -F 'privacy-ok:' <<< "$text" | cut -d: -f1 || true)"

found=""
for n in $(printf '%s' "$hits" | sort -n -u); do
  if ! grep -q -x -F -- "$n" <<< "$skip"; then found="$found $n"; fi
done
[ -n "$found" ] || exit 0

echo "privacy-check: possible home details at these places (the text is not shown):" >&2
for n in $found; do
  echo "  $(sed -n "${n}p" <<< "$locs")" >&2
done
echo "Remove the detail, or add 'privacy-ok: <reason>' to the line." >&2
exit 1
