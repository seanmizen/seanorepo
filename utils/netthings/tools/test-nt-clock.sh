#!/bin/bash
# test-nt-clock.sh: test initramfs/nt-clock on the PC, with no tablet
# (REQ-NETTHINGS-022).
#
# It runs nt-clock with busybox sh. Stub programs take the place of the
# clock: "date -s" and "hwclock -w" only write to a log, and "date +%s"
# gives the time of the test case. A stub wget gives the Date header of
# each case. One case uses the real busybox wget with a local HTTP server.
#
# Needs: busybox, python3. Exit 0 when each case passes.
set -euo pipefail
N=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d -t nt-clock-test.XXXXXX)
echo "test-nt-clock: files in $T"
PASS=0 FAIL=0
ok() { echo "  ok: $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $*"; FAIL=$((FAIL + 1)); }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; cat "$T/log" 2>/dev/null || true; fi; }

BB=$(command -v busybox)
mkdir -p "$T/bin" "$T/stub"
for a in sed grep head tr cat; do ln -s "$BB" "$T/bin/$a"; done
# date: "-s" writes to the log. "+%s" with no -D gives NOW. Else busybox date.
cat > "$T/bin/date" <<EOF
#!$BB sh
for a in "\$@"; do [ "\$a" = -s ] && { echo "date \$*" >> "$T/log"; exit 0; }; done
case " \$* " in *" -D "*) ;; *" +%s "*) echo "\$NOW"; exit 0 ;; esac
exec $BB date "\$@"
EOF
printf '#!%s sh\necho "hwclock $*" >> "%s/log"\n' "$BB" "$T" > "$T/bin/hwclock"
# The stub wget: the headers of busybox wget -S, with the Date line DATE.
printf '#!%s sh\necho "  HTTP/1.1 200 OK" >&2\n[ -n "$DATE" ] && echo "  Date: $DATE" >&2\necho "  Content-Type: text/html" >&2\n' "$BB" > "$T/stub/wget"
chmod +x "$T/bin/date" "$T/bin/hwclock" "$T/stub/wget"

# run NOW DATE [real]: run nt-clock. The clock gives NOW (epoch seconds),
# and the server gives the Date header DATE.
run() {
	rm -f "$T/log" "$T/clock-ok"
	local p="$T/stub:$T/bin"
	[ "${3:-}" = real ] && { ln -sf "$BB" "$T/bin/wget"; p="$T/bin"; }
	env -i PATH="$p" NOW="$1" DATE="$2" NT_CLOCK_URL="${URL:-http://127.0.0.1:1/}" NT_CLOCK_OK="$T/clock-ok" "$BB" sh "$N/initramfs/nt-clock" >/dev/null 2>&1 || true
	rm -f "$T/bin/wget"
}
set_to() { grep -qF "date -u -D %d %b %Y %H:%M:%S GMT -s $1" "$T/log" && grep -q '^hwclock -w' "$T/log" && [ -e "$T/clock-ok" ]; }
# no_set: no change. A good header writes clock-ok (REQ-NETTHINGS-023).
no_set() { [ ! -e "$T/log" ] && [ -e "$T/clock-ok" ]; }
no_header() { [ ! -e "$T/log" ] && [ ! -e "$T/clock-ok" ]; }

H='10 Dec 2026 12:00:00 GMT'
S=$("$BB" date -u -D '%d %b %Y %H:%M:%S GMT' -d "$H" +%s)

echo "the clock is wrong"
run $((S + 86400)) "Thu, $H"
expect "1 day fast: set, and written to the RTC, clock-ok" "set_to '$H'"
run $((S - 86400)) "Thu, $H"
expect "1 day slow: set, and written to the RTC" "set_to '$H'"
run $((S + 61)) "Thu, $H"
expect "61 s fast: set" "set_to '$H'"
run $((S - 3 * 365 * 86400)) "Thu, $H"
expect "a year before 2026: set" "set_to '$H'"

echo "the clock is correct"
run "$S" "Thu, $H"
expect "0 s off: no change, clock-ok" no_set
run $((S + 60)) "Thu, $H"
expect "60 s fast: no change" no_set
run $((S - 60)) "Thu, $H"
expect "60 s slow: no change" no_set

echo "a missing or bad header"
run $((S + 86400)) ""
expect "no Date header: no change" no_header
run $((S + 86400)) "Thu, 99 Dec 2026 12:00:00 GMT"
expect "day 99: no change" no_header
run $((S + 86400)) "Thu, 10 Foo 2026 12:00:00 GMT"
expect "a bad month: no change" no_header
run $((S + 86400)) "Thu, 10 Dec 2026 12:00 GMT"
expect "no seconds: no change" no_header
run $((S + 86400)) "Thu, 10 Dec 2026 12:00:00 UTC"
expect "not GMT: no change" no_header
run $((S + 86400)) "Thu, 10 Dec 2026 12:00:00 GMT; rm -rf /"
expect "extra text: no change" no_header
run $((S + 86400)) "Thu, 10 Dec 2025 12:00:00 GMT"
expect "a time before 2026: no change" no_header
run $((S + 86400)) "garbage"
expect "no day name: no change" no_header

echo "the real busybox wget"
PORT=$((20000 + RANDOM % 20000))
mkdir -p "$T/srv" && echo hi > "$T/srv/index.html"
python3 -m http.server --bind 127.0.0.1 --directory "$T/srv" "$PORT" >"$T/http.log" 2>&1 &
HTTP=$!
trap 'kill $HTTP 2>/dev/null' EXIT
for _ in $(seq 50); do "$BB" wget -q -O /dev/null "http://127.0.0.1:$PORT/" 2>/dev/null && break; sleep 0.1; done
URL="http://127.0.0.1:$PORT/" run $(($(date -u +%s) + 86400)) "" real
expect "1 day fast: set from the server's Date header" "grep -q '^date -u -D .* -s [0-3][0-9] [A-Z][a-z][a-z] 20[0-9][0-9] ' '$T/log' && grep -q '^hwclock -w' '$T/log'"
URL="http://127.0.0.1:$PORT/" run "$(date -u +%s)" "" real
expect "correct: no change" no_set
URL="http://127.0.0.1:1/" run $(($(date -u +%s) + 86400)) "" real
expect "no server: no change, no clock-ok" no_header

echo "test-nt-clock: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
