#!/bin/bash
# test-nt-panel.sh: test initramfs/nt-panel on the PC, with no tablet
# (REQ-NETTHINGS-024, REQ-NETTHINGS-026).
#
# It runs "nt-panel run" and "nt-panel watch" with busybox sh. A fake
# panel (a busybox sh script) writes the heartbeat line, or stops writing
# it, or exits, as the file "mode" tells it. A stub pidof gives the pid of
# the fake panel. The watchdog reads each 0.2 s, and stops the panel after
# 5 reads with no change (1 s), in place of 10 s and 60 s.
#
# Needs: busybox. Exit 0 when each case passes.
set -euo pipefail
N=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d -t nt-panel-test.XXXXXX)
echo "test-nt-panel: files in $T"
PASS=0 FAIL=0
ok() { echo "  ok: $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $*"; FAIL=$((FAIL + 1)); }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; tail -n 5 "$T/panel.log" 2>/dev/null || true; fi; }

BB=$(command -v busybox)
mkdir -p "$T/bin"
for a in sh cat head tr cut date sleep kill rm grep seq; do ln -s "$BB" "$T/bin/$a"; done
# pidof: the pid of the fake panel while it runs.
cat > "$T/bin/pidof" <<EOF
#!$BB sh
p=\$(cat "$T/panel.pid" 2>/dev/null) || exit 1
[ -n "\$p" ] && $BB kill -0 "\$p" 2>/dev/null && echo "\$p"
EOF
# The fake panel. mode "beat": a new counter each 0.1 s. "hang": one
# line with the step fetch-dashboard, then nothing. "silent": no line.
# "exit": exit 3. "segv": SIGSEGV to itself.
cat > "$T/bin/fake-panel" <<EOF
#!$BB sh
echo \$\$ > "$T/panel.pid"
n=0
while true; do
	case \$(cat "$T/mode") in
	beat) n=\$((n + 1)); echo "\$\$ \$n draw" > "$T/alive.tmp"; mv -f "$T/alive.tmp" "$T/alive" ;;
	hang) echo "\$\$ \$n fetch-dashboard" > "$T/alive"; exec sleep 1000 ;;
	silent) exec sleep 1000 ;;
	exit) exit 3 ;;
	segv) kill -SEGV \$\$ ;;
	esac
	sleep 0.1
done
EOF
ln -s "$BB" "$T/bin/mv"
chmod +x "$T/bin/pidof" "$T/bin/fake-panel"

export PATH="$T/bin"
export NT_PANEL_ALIVE="$T/alive" NT_PANEL_RESTARTS="$T/restarts" NT_PANEL_WHY="$T/why" \
	NT_PANEL_KILLED="$T/killed" NT_PANEL_LOG="$T/panel.log" NT_PANEL_EVERY_S=0.2 NT_PANEL_READS=5 NT_PANEL_PAUSE_S=0.2
echo beat > "$T/mode"
"$BB" sh "$N/initramfs/nt-panel" run "$T/bin/fake-panel" &
RUN=$!
"$BB" sh "$N/initramfs/nt-panel" watch fake-panel &
WATCH=$!
trap 'kill $RUN $WATCH 2>/dev/null; kill "$(cat "$T/panel.pid" 2>/dev/null)" 2>/dev/null; true' EXIT

restarts() { cat "$T/restarts" 2>/dev/null || echo 0; }
why() { cat "$T/why" 2>/dev/null; }
# wait_for COND: at most 5 s.
wait_for() { for _ in $("$BB" seq 50); do eval "$1" && return 0; "$BB" sleep 0.1; done; return 1; }

echo "a panel that draws"
"$BB" sleep 2
expect "a counter that goes up: no restart" '[ "$(restarts)" = 0 ]'

echo "a panel that hangs in a fetch"
echo hang > "$T/mode"
expect "the watchdog stops it, and run starts it again" "wait_for '[ \"\$(restarts)\" = 1 ]'"
expect "the reason is hang-fetch-dashboard" '[ "$(why)" = hang-fetch-dashboard ]'
expect "one log line with the time and the last step" \
	'[ "$(grep -c "no heartbeat in 5 reads, each 0.2 s apart (last step: fetch-dashboard): SIGKILL" "$T/panel.log")" = 1 ] && grep -q "^20[0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9:]* nt-panel: no heartbeat" "$T/panel.log"'
echo beat > "$T/mode"
"$BB" sleep 2
expect "the new panel draws: no more restarts" '[ "$(restarts)" = 1 ]'

echo "a panel that stops before its first heartbeat"
echo silent > "$T/mode"
kill -9 "$(cat "$T/panel.pid")"
expect "the restart after the kill is counted" "wait_for '[ \"\$(restarts)\" = 2 ]'"
expect "the reason of a SIGKILL from an other program is signal-9" '[ "$(why)" = signal-9 ]'
expect "the watchdog stops the new panel too" "wait_for '[ \"\$(restarts)\" = 3 ]'"
expect "the reason is hang-start" '[ "$(why)" = hang-start ]'

echo "a panel that exits"
echo exit > "$T/mode"
expect "exit 3 is counted" "wait_for '[ \"\$(restarts)\" -ge 4 ]'"
expect "the reason is exit-3" '[ "$(why)" = exit-3 ]'
echo segv > "$T/mode"
expect "a crash is counted" "wait_for '[ \"\$(why)\" = signal-11 ]'"
echo beat > "$T/mode"
"$BB" sleep 1
n=$(restarts)
"$BB" sleep 2
expect "a panel that draws again: no more restarts" '[ "$(restarts)" = "$n" ]'

echo "a clock step does not matter"
# The watchdog counts its reads. A date that jumps 5 hours changes only
# the time in the log.
rm -f "$T/bin/date"
cat > "$T/bin/date" <<EOF
#!$BB sh
exec $BB date -d @\$(( \$($BB date +%s) + 18000 )) "\$@"
EOF
"$BB" chmod +x "$T/bin/date"
"$BB" sleep 2
expect "a panel that draws: no restart after the clock step" '[ "$(restarts)" = "$n" ]'
echo hang > "$T/mode"
expect "a hang after the clock step: one restart" "wait_for '[ \"\$(restarts)\" = $((n + 1)) ]'"

echo "test-nt-panel: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
