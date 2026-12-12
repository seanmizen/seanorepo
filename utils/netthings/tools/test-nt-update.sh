#!/bin/bash
# test-nt-update.sh: test initramfs/nt-update on the PC, with no tablet
# (REQ-NETTHINGS-014 to REQ-NETTHINGS-018, REQ-NETTHINGS-023,
# REQ-NETTHINGS-027).
#
# It runs nt-update with busybox sh in a fake root, with stub NAND
# functions (files in place of partitions), a local HTTP server for the
# manifest and the image, and a test key that it makes for this run only.
# The release key is not used.
#
# Needs: busybox, zig, openssl, python3. Exit 0 when each case passes.
#
# To test the programs of a built image (with qemu-arm in binfmt_misc),
# give the directory of an unpacked initrd:
#   NT_TEST_IMAGE=/path/to/initrd-root tools/test-nt-update.sh
set -euo pipefail
N=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d -t nt-update-test.XXXXXX)
echo "test-nt-update: files in $T"
PASS=0 FAIL=0
ok() { echo "  ok: $*"; PASS=$((PASS + 1)); }
bad() { echo "  FAIL: $*"; FAIL=$((FAIL + 1)); }
expect() { if eval "$2"; then ok "$1"; else bad "$1"; [ -z "${NT_TEST_DEBUG:-}" ] || nt status; fi; }

# ---- the programs: nt-sig for this PC, busybox applets ----------------------
BB=$(command -v busybox)
if [ -n "${NT_TEST_IMAGE:-}" ]; then
	BB=$NT_TEST_IMAGE/bin/busybox
	mkdir -p "$T/sig/bin" && cp "$NT_TEST_IMAGE/bin/nt-sig" "$T/sig/bin/"
	echo "test-nt-update: busybox and nt-sig of $NT_TEST_IMAGE"
else
	(cd "$N/nt-sig" && zig build -Dtarget=native -p "$T/sig") >/dev/null
fi
mkdir -p "$T/bin"
for a in wget sha256sum hexdump sed grep stat cut wc head tr date mkdir rm cat sync kill sleep printf seq; do
	ln -s "$BB" "$T/bin/$a"
done
for a in flash_erase nandwrite nanddump; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$a"; chmod +x "$T/bin/$a"; done
printf '#!/bin/sh\necho reboot >> "%s/rebooted"\n' "$T" > "$T/bin/reboot"; chmod +x "$T/bin/reboot"
# The clock program (nt-clock): a stub that records each run.
printf '#!/bin/sh\necho clock >> "%s/clock"\n' "$T" > "$T/bin/nt-clock"; chmod +x "$T/bin/nt-clock"

# ---- the stub NAND: one file for each partition ---------------------------
mkdir -p "$T/nand"
cat > "$T/nand.sh" <<EOF
D=$T/nand
layout_ok() { return 0; }
wr() { [ -e "\$D/fail-wr" ] && return 1; cp "\$2" "\$D/\$1"; echo "wr \$1" >> "\$D/log"; }
erase() { rm -f "\$D/\$1"; echo "erase \$1" >> "\$D/log"; }
fit_size() { [ -s "\$D/\$1" ] && [ "\$(hexdump -n 4 -e '4/1 "%02x"' "\$D/\$1")" = d00dfeed ] && stat -c %s "\$D/\$1"; }
EOF

# ---- keys, images, the server ------------------------------------------------
openssl genpkey -algorithm ed25519 -out "$T/test.key" 2>/dev/null
openssl genpkey -algorithm ed25519 -out "$T/other.key" 2>/dev/null
pub() { openssl pkey -in "$1" -pubout -outform DER | tail -c 32 | base64 -w0; }
mkdir -p "$T/srv/api/house/netthings"
{ printf '\xd0\x0d\xfe\xed'; head -c 200000 /dev/urandom; } > "$T/srv/kernel.itb"
{ printf '\xd0\x0d\xfe\xed'; head -c 200000 /dev/urandom; } > "$T/srv/other.itb"
PORT=$((20000 + RANDOM % 20000))
python3 -m http.server --bind 127.0.0.1 --directory "$T/srv" "$PORT" >"$T/http.log" 2>&1 &
HTTP=$!
trap 'kill $HTTP 2>/dev/null' EXIT
for _ in $(seq 50); do busybox wget -q -O /dev/null "http://127.0.0.1:$PORT/kernel.itb" 2>/dev/null && break; sleep 0.1; done

# manifest VERSION [KEY] [IMAGE]: a manifest for srv/kernel.itb, signed by
# KEY (default the test key). IMAGE: the file that the URL gives.
# URGENT=KEY adds an urgent-sig line, signed by that key. URGENT=junk adds
# a line that is not base64.
manifest() {
	local v=$1 key=${2:-$T/test.key} img=${3:-kernel.itb} size sha
	size=$(stat -c %s "$T/srv/kernel.itb")
	sha=$(sha256sum "$T/srv/kernel.itb" | cut -d' ' -f1)
	printf 'netthings-update 1\nversion %s\nsize %s\nsha256 %s\n' "$v" "$size" "$sha" > "$T/statement"
	{
		echo "version $v"
		echo "url http://127.0.0.1:$PORT/$img"
		echo "size $size"
		echo "sha256 $sha"
		echo "sig $(openssl pkeyutl -sign -inkey "$key" -rawin -in "$T/statement" | base64 -w0)"
		if [ "${URGENT:-}" = junk ]; then
			echo "urgent-sig not-a-signature"
		elif [ -n "${URGENT:-}" ]; then
			{ cat "$T/statement"; echo "urgent 1"; } > "$T/statement-urgent"
			echo "urgent-sig $(openssl pkeyutl -sign -inkey "$URGENT" -rawin -in "$T/statement-urgent" | base64 -w0)"
		fi
	} > "$T/srv/api/house/netthings/latest"
}

# fresh [CMDLINE]: a new fake root for a tablet that runs v0.1.4+1.
fresh() {
	local r=$T/root
	[ ! -d "$r" ] || mv "$r" "$T/old-root.$RANDOM$RANDOM"
	mkdir -p "$r/etc" "$r/cfg" "$r/tmp" "$r/proc"
	echo "netthings v0.1.4+1 2026-12-04T22:07Z kernel 6.12.118-bootmap" > "$r/etc/netthings-version"
	echo netthings-aaaa > "$r/etc/hostname"
	echo "http://127.0.0.1:$PORT" > "$r/etc/panel-url"
	pub "$T/test.key" > "$r/etc/netthings-update.pub"
	echo "console=tty0 rdinit=/init ${1:-nt.boot=nand}" > "$r/proc/cmdline"
	echo "ubi0:cfg /cfg ubifs rw 0 0" > "$r/proc/mounts"
	# nt-clock set the clock from the network in this start.
	: > "$r/tmp/clock-ok"
	rm -f "$T/nand/"* "$T/rebooted"
	echo old-a > "$T/nand/kernel-a"; echo env > "$T/nand/env"; echo env > "$T/nand/env-redund"
}
# The time of each check: NOW (epoch seconds), default 03:00 UTC on
# 2026-12-10 (GMT), in the night window.
utc() { date -u -d "$1" +%s; }
NIGHT=$(utc 2026-12-10T03:00:00Z)
nt() { env -i PATH="$T/bin:/usr/bin:/bin" NT_NOW="${NOW:-$NIGHT}" NT_ROOT="$T/root" NT_NAND="$T/nand.sh" NT_SIG="$T/sig/bin/nt-sig" NT_REBOOT="$T/bin/reboot" NT_CLOCK="$T/bin/nt-clock" "$BB" sh "$N/initramfs/nt-update" "$@"; }
# out ARGS: the output of nt-update. Its exit code does not count (pipefail).
out() { nt "$@" 2>&1 || true; }
no_write() { [ ! -e "$T/nand/kernel-b" ] && [ ! -e "$T/nand/log" ] && [ ! -e "$T/rebooted" ] && [ ! -e "$T/root/cfg/update-pending" ]; }

echo "selftest"
fresh
expect "a good key passes" 'nt selftest >/dev/null'
echo "not a key" > "$T/root/etc/netthings-update.pub"
expect "a bad key fails" '! nt selftest >/dev/null'
rm "$T/root/etc/netthings-update.pub"
expect "no key passes (updates are off)" 'nt selftest >/dev/null'

echo "no update"
fresh; echo "version none" > "$T/srv/api/house/netthings/latest"
expect "no release: no write" 'nt check >/dev/null && no_write'
rm -f "$T/clock"; out check >/dev/null
expect "each check runs nt-clock (REQ-NETTHINGS-022)" '[ "$(cat "$T/clock" 2>/dev/null)" = clock ]'
fresh; manifest v0.1.3
expect "an older version: no write" 'out check | grep -q "not newer" && no_write'
fresh; manifest v0.1.4
expect "the same version (v0.1.4 for v0.1.4+1): no write" 'out check | grep -q "not newer" && no_write'
fresh nt.boot=try; manifest v0.1.5
expect "a trial boot: no check, no write" 'out check | grep -q "no check" && no_write'
fresh nt.boot=try; manifest v0.1.5; : > "$T/root/tmp/nt-promoted"
expect "a trial boot that nt-promote made kernel-a: it updates" 'out check | grep -q "restart for its trial"'
fresh; manifest v0.1.5; touch "$T/root/cfg/update-off"
expect "/cfg/update-off: no write" 'out check | grep -q update-off && no_write'
fresh; manifest v0.1.5; : > "$T/root/proc/mounts"
expect "no /cfg: no write" 'out check | grep -q "no /cfg" && no_write'
fresh; manifest v0.1.5; rm "$T/root/etc/netthings-update.pub"
expect "no key in the image: no write" 'out check | grep -q "no update key" && no_write'
fresh; manifest v0.1.5; sleep 300 & SL=$!; mkdir "$T/root/tmp/nt-update.lock"; echo $SL > "$T/root/tmp/nt-update.lock/pid"
expect "the lock of a live process: no write" '! nt check >/dev/null && no_write'
kill $SL 2>/dev/null; wait $SL 2>/dev/null || true
expect "the lock of a stopped process is free again" 'out check | grep -q "restart for its trial"'

echo "bad image"
fresh; manifest v0.1.5 "$T/other.key"
: > "$T/http.log"
expect "a bad signature: no download, no write" 'out check | grep -q "signature of v0.1.5 is bad" && no_write && ! grep -q "GET /kernel.itb" "$T/http.log"'
fresh; manifest v0.1.5 "$T/test.key" other.itb
expect "an image that is not the signed one: no write" 'out check | grep -q "not the signed image" && no_write'
fresh; manifest v0.1.5; sed -i 's/^version v0.1.5/version v0.1.6/' "$T/srv/api/house/netthings/latest"
expect "a version that the signature does not cover: no write" 'out check | grep -q "signature of v0.1.6 is bad" && no_write'
fresh; manifest v0.1.5; sed -i 's/^size .*/size 99999999999/' "$T/srv/api/house/netthings/latest"
expect "a bad size: no write" 'out check | grep -q "bad size" && no_write'
fresh; manifest v0.1.5; touch "$T/nand/fail-wr"
nt check >/dev/null || true
expect "a failed write: kernel-b erased, no pending, no restart" '[ ! -e "$T/nand/kernel-b" ] && grep -q "erase kernel-b" "$T/nand/log" && [ ! -e "$T/rebooted" ] && [ ! -e "$T/root/cfg/update-pending" ] && [ -e "$T/nand/env" ]'

echo "update"
fresh; manifest v0.1.5
expect "a newer signed version: check passes" 'out check | grep -q "v0.1.5 is in kernel-b"'
expect "kernel-b holds the image" 'cmp -s "$T/nand/kernel-b" "$T/srv/kernel.itb"'
expect "env and env-redund are erased" '[ ! -e "$T/nand/env" ] && [ ! -e "$T/nand/env-redund" ]'
expect "kernel-a does not change" '[ "$(cat "$T/nand/kernel-a")" = old-a ]'
expect "/cfg/update-pending is v0.1.5" '[ "$(cat "$T/root/cfg/update-pending")" = v0.1.5 ]'
expect "the tablet restarts" '[ -e "$T/rebooted" ]'

echo "after the trial"
# The trial failed: boot.cmd booted kernel-a (v0.1.4+1) again.
rm -f "$T/rebooted" "$T/nand/log"
nt record >/dev/null
expect "a failed trial: v0.1.5 is in /cfg/update-failed" 'grep -qx v0.1.5 "$T/root/cfg/update-failed"'
expect "a failed trial: kernel-b is erased, no pending" '[ ! -e "$T/nand/kernel-b" ] && [ ! -e "$T/root/cfg/update-pending" ]'
rm -f "$T/nand/log"
expect "a failed version is not installed again" 'out check | grep -q "failed its trial boot before" && no_write'
manifest v0.1.6
expect "a newer version after a failed one installs" 'out check | grep -q "v0.1.6 is in kernel-b"'
# The trial passed: nt-promote made v0.1.6 kernel-a.
echo "netthings v0.1.6 2026-12-06T10:00Z kernel 6.12.118-bootmap" > "$T/root/etc/netthings-version"
nt record >/dev/null
expect "a passed trial: no pending, v0.1.6 is not in the failed list" '[ ! -e "$T/root/cfg/update-pending" ] && ! grep -qx v0.1.6 "$T/root/cfg/update-failed"'
expect "status shows the version and the failed list" 'out status | grep -q "failed: v0.1.5"'

echo "check-in"
fresh; manifest v0.1.4; : > "$T/http.log"
nt check >/dev/null || true
expect "the check sends the id and the version" 'grep -q "GET /api/house/netthings/latest?format=text&id=aaaa&version=v0.1.4%2B1 " "$T/http.log"'
fresh; manifest v0.1.4; echo localhost > "$T/root/etc/hostname"; : > "$T/http.log"
nt check >/dev/null || true
expect "a name with no id: only the version" 'grep -q "GET /api/house/netthings/latest?format=text&version=v0.1.4%2B1 " "$T/http.log"'
fresh; manifest v0.1.4; echo "netthings v0.1.4+1&x=y 2026" > "$T/root/etc/netthings-version"; : > "$T/http.log"
nt check >/dev/null || true
expect "a version with other characters: they are not sent" 'grep -q "GET /api/house/netthings/latest?format=text&id=aaaa&version=v0.1.4%2B1xy " "$T/http.log"'

echo "health report (REQ-NETTHINGS-025)"
fresh; manifest v0.1.4; echo "93784.52 180000.10" > "$T/root/proc/uptime"; : > "$T/http.log"
nt check >/dev/null || true
expect "no panel restart: the uptime and pr=0, no why" 'grep -q "GET /api/house/netthings/latest?format=text&id=aaaa&version=v0.1.4%2B1&up=93784&pr=0 " "$T/http.log"'
fresh; manifest v0.1.4; echo "93784.52 180000.10" > "$T/root/proc/uptime"
echo 3 > "$T/root/tmp/panel-restarts"; echo hang-fetch-dashboard > "$T/root/tmp/panel-last-restart"; : > "$T/http.log"
nt check >/dev/null || true
expect "3 restarts: the count and the last reason" 'grep -q "&up=93784&pr=3&why=hang-fetch-dashboard " "$T/http.log"'
fresh; manifest v0.1.4; echo "60.00 60.00" > "$T/root/proc/uptime"
echo "2x" > "$T/root/tmp/panel-restarts"; echo "Hang &x=y $(printf "a%.0s" $(seq 60))" > "$T/root/tmp/panel-last-restart"; : > "$T/http.log"
nt check >/dev/null || true
expect "a bad count is 0, and a reason has only [a-z0-9_-], 40 at most" "grep -q \"&up=60&pr=0&why=angxy$(printf "a%.0s" $(seq 35)) \" \"\$T/http.log\""

echo "UK time (REQ-NETTHINGS-023)"
# uk_is UTC HOUR: nt-update gives the UK hour HOUR at the UTC time.
uk_is() { [ "$(nt uk-hour "$(utc "$1")")" = "$2" ]; }
expect "winter: 03:00 UTC is 03:00 GMT" 'uk_is 2026-12-10T03:00:00Z 3'
expect "summer: 03:00 UTC is 04:00 BST" 'uk_is 2026-07-01T03:00:00Z 4'
expect "BST starts 2026-03-29 01:00 UTC: 00:59:59 UTC is 00 GMT" 'uk_is 2026-03-29T00:59:59Z 0'
expect "BST starts 2026-03-29 01:00 UTC: 01:00 UTC is 02 BST" 'uk_is 2026-03-29T01:00:00Z 2'
expect "the Sunday before (2026-03-22) is GMT" 'uk_is 2026-03-22T03:00:00Z 3'
expect "BST stops 2026-10-25 01:00 UTC: 00:59:59 UTC is 01 BST" 'uk_is 2026-10-25T00:59:59Z 1'
expect "BST stops 2026-10-25 01:00 UTC: 01:00 UTC is 01 GMT" 'uk_is 2026-10-25T01:00:00Z 1'
expect "the Saturday before (2026-10-24) is BST" 'uk_is 2026-10-24T03:00:00Z 4'
expect "2027: BST starts 03-28, stops 10-31" 'uk_is 2027-03-28T00:59:00Z 0 && uk_is 2027-03-28T01:00:00Z 2 && uk_is 2027-10-31T00:59:00Z 1 && uk_is 2027-10-31T01:00:00Z 1'
expect "2028 (a leap year): BST starts 03-26, stops 10-29" 'uk_is 2028-03-26T01:00:00Z 2 && uk_is 2028-03-25T01:00:00Z 1 && uk_is 2028-10-29T01:00:00Z 1 && uk_is 2028-10-28T23:00:00Z 0'
expect "new year: 2026-12-31 23:59:59 UTC is 23" 'uk_is 2026-12-31T23:59:59Z 23 && uk_is 2027-01-01T00:00:00Z 0'

echo "the night window (REQ-NETTHINGS-023)"
# window UTC: the result of one check of v0.1.5 at the UTC time.
window() { fresh; manifest v0.1.5; NOW=$(utc "$1") out check; }
expect "GMT 01:59: it waits, no download" 'window 2026-12-10T01:59:00Z | grep -q "v0.1.5 waits for the night" && no_write'
expect "GMT 02:00: it installs" 'window 2026-12-10T02:00:00Z | grep -q "v0.1.5 is in kernel-b"'
expect "GMT 04:59: it installs" 'window 2026-12-10T04:59:00Z | grep -q "v0.1.5 is in kernel-b"'
expect "GMT 05:00: it waits" 'window 2026-12-10T05:00:00Z | grep -q "waits for the night" && no_write'
expect "GMT 14:00: it waits" 'window 2026-12-10T14:00:00Z | grep -q "waits for the night" && no_write'
expect "BST 00:59 UTC (01:59 BST): it waits" 'window 2026-07-01T00:59:00Z | grep -q "waits for the night" && no_write'
expect "BST 01:00 UTC (02:00 BST): it installs" 'window 2026-07-01T01:00:00Z | grep -q "v0.1.5 is in kernel-b"'
expect "BST 03:59 UTC (04:59 BST): it installs" 'window 2026-07-01T03:59:00Z | grep -q "v0.1.5 is in kernel-b"'
expect "BST 04:00 UTC (05:00 BST): it waits" 'window 2026-07-01T04:00:00Z | grep -q "waits for the night" && no_write'
expect "BST start day, 01:00 UTC (02:00 BST): it installs" 'window 2026-03-29T01:00:00Z | grep -q "is in kernel-b"'
expect "BST start day, 04:00 UTC (05:00 BST): it waits" 'window 2026-03-29T04:00:00Z | grep -q "waits for the night" && no_write'
expect "BST stop day, 01:30 UTC (01:30 GMT): it waits" 'window 2026-10-25T01:30:00Z | grep -q "waits for the night" && no_write'
expect "BST stop day, 04:30 UTC (04:30 GMT): it installs" 'window 2026-10-25T04:30:00Z | grep -q "is in kernel-b"'
fresh; manifest v0.1.5; : > "$T/http.log"
NOW=$(utc 2026-12-10T14:00:00Z) out check >/dev/null
expect "a release that waits is not downloaded" '! grep -q "GET /kernel.itb" "$T/http.log"'
manifest v0.1.6
expect "in the window it installs the newest release" 'out check | grep -q "v0.1.6 is in kernel-b"'
fresh; manifest v0.1.5; rm "$T/root/tmp/clock-ok"
expect "no clock from the network in this start: it waits in the window" 'out check | grep -q "clock was not set from the network" && no_write'
fresh; manifest v0.1.5
expect "check now: it installs at 14:00" 'NOW=$(utc 2026-12-10T14:00:00Z) out check now | grep -q "v0.1.5 is in kernel-b"'

echo "urgent (REQ-NETTHINGS-023)"
DAY=$(utc 2026-12-10T14:00:00Z)
fresh; URGENT=$T/test.key manifest v0.1.5
expect "urgent: it installs at 14:00" 'NOW=$DAY out check > "$T/out" && grep -q "v0.1.5 is urgent" "$T/out" && grep -q "v0.1.5 is in kernel-b" "$T/out"'
fresh; URGENT=$T/test.key manifest v0.1.5; rm "$T/root/tmp/clock-ok"
expect "urgent: it installs with no clock from the network" 'NOW=$DAY out check | grep -q "v0.1.5 is in kernel-b"'
fresh; URGENT=$T/other.key manifest v0.1.5
expect "an urgent-sig by another key: not urgent, it waits" 'NOW=$DAY out check | grep -q "urgent signature of v0.1.5 is bad" && no_write'
fresh; URGENT=junk manifest v0.1.5
expect "an urgent-sig that is not base64: not urgent, it waits" 'NOW=$DAY out check | grep -q "waits for the night" && no_write'
fresh; manifest v0.1.5; sig=$(sed -n 's/^sig //p' "$T/srv/api/house/netthings/latest"); echo "urgent-sig $sig" >> "$T/srv/api/house/netthings/latest"
expect "the normal sig as the urgent-sig: not urgent, it waits" 'NOW=$DAY out check | grep -q "waits for the night" && no_write'
fresh; URGENT=$T/test.key manifest v0.1.5 "$T/other.key"
expect "urgent with a bad normal sig: no download" 'NOW=$DAY out check | grep -q "signature of v0.1.5 is bad" && no_write'
fresh; URGENT=$T/test.key manifest v0.1.5; echo "v0.1.5" > "$T/root/cfg/update-failed"
expect "urgent, but it failed its trial before: no write" 'NOW=$DAY out check | grep -q "failed its trial boot before" && no_write'

echo "the times of the checks (REQ-NETTHINGS-027)"
# The slots of id aaaa (0xaaaa = 43690): minute 43690 mod 15 = 10, second
# 43690 / 15 mod 60 = 32. Of id bbbb (48059): minute 14, second 23.
fresh
expect "aaaa after 03:00:00: 03:10:32" '[ "$(nt next-slot "$NIGHT")" = $((NIGHT + 632)) ]'
expect "aaaa at a slot: the next slot, 15 min later" '[ "$(nt next-slot $((NIGHT + 632)))" = $((NIGHT + 1532)) ]'
expect "aaaa after 03:55:40: 04:10:32" '[ "$(nt next-slot $((NIGHT + 3340)))" = $((NIGHT + 4232)) ]'
echo netthings-bbbb > "$T/root/etc/hostname"
expect "bbbb after 03:00:00: 03:14:23" '[ "$(nt next-slot "$NIGHT")" = $((NIGHT + 863)) ]'
expect "bbbb at 03:44:23: 03:59:23" '[ "$(nt next-slot $((NIGHT + 2663)))" = $((NIGHT + 3563)) ]'
echo localhost > "$T/root/etc/hostname"
expect "no id: 7 min 30 s into each 15 min" '[ "$(nt next-slot "$NIGHT")" = $((NIGHT + 450)) ]'

# The daemon with a fake clock. The sleep program adds its seconds to the
# file "now", and stops the daemon at the time in "end". At the time in
# "step-at", the clock moves by "step-by" seconds (as nt-clock can do).
# The stub nt-clock writes the time of each check to "checks". When the
# file "clock-at" has N, the stub makes clock-ok at check N. When the file
# "check-s" has S, each check takes S seconds.
cat > "$T/bin/fake-sleep" <<SLEEP
#!$BB sh
n=\$(cat "$T/now"); m=\$((n + \$1))
if [ -s "$T/step-at" ] && [ "\$n" -lt "\$(cat "$T/step-at")" ] && [ "\$m" -ge "\$(cat "$T/step-at")" ]; then
	m=\$((m + \$(cat "$T/step-by"))); rm -f "$T/step-at"
fi
echo "\$m" > "$T/now"
[ "\$m" -lt "\$(cat "$T/end")" ] || kill -TERM \$PPID
SLEEP
cat > "$T/bin/fake-clock" <<CLOCK
#!$BB sh
cat "$T/now" >> "$T/checks"
[ -s "$T/check-s" ] && echo \$((\$(cat "$T/now") + \$(cat "$T/check-s"))) > "$T/now"
[ -s "$T/clock-at" ] && [ "\$($BB wc -l < "$T/checks")" -ge "\$(cat "$T/clock-at")" ] && : > "$T/root/tmp/clock-ok"
exit 0
CLOCK
chmod +x "$T/bin/fake-sleep" "$T/bin/fake-clock"
# daemon_run START END [ID] [noclock]: run the daemon from START to END
# (epoch seconds) for the tablet ID (default aaaa).
daemon_run() {
	fresh
	echo "version none" > "$T/srv/api/house/netthings/latest"
	echo "netthings-${3:-aaaa}" > "$T/root/etc/hostname"
	: > "$T/root/tmp/hello-ok"
	[ "${4:-}" = noclock ] && rm -f "$T/root/tmp/clock-ok"
	echo "$1" > "$T/now"
	echo "$2" > "$T/end"
	rm -f "$T/checks"
	# The fake sleep ends the daemon with SIGTERM. The subshell keeps the
	# "Terminated" line of bash out of the output.
	(env -i PATH="$T/bin:/usr/bin:/bin" NT_NOW_FILE="$T/now" NT_SLEEP="$T/bin/fake-sleep" NT_ROOT="$T/root" NT_NAND="$T/nand.sh" \
		NT_SIG="$T/sig/bin/nt-sig" NT_REBOOT="$T/bin/reboot" NT_CLOCK="$T/bin/fake-clock" "$BB" sh "$N/initramfs/nt-update" daemon >/dev/null 2>&1 || true) 2>/dev/null
}
# slots FROM PHASE: 0 when each check from line FROM is at PHASE in its
# 15 min.
slots() { tail -n +"$1" "$T/checks" | awk -v p="$2" '($1 - p) % 900 != 0 { b = 1 } END { exit b }'; }
# gaps: the seconds between the checks after the first, each value once.
gaps() { tail -n +2 "$T/checks" | awk 'NR > 1 { print $1 - l } { l = $1 }' | sort -un | tr '\n' ' '; }
# first_after S: the first check at or after S - 60.
first_after() { awk -v s="$1" '$1 >= s - 60 { print; exit }' "$T/checks"; }
DAY0=$(utc 2026-12-10T10:00:00Z)

daemon_run "$DAY0" $((DAY0 + 86400))
expect "aaaa: the first check 2 min after the server answers" '[ "$(head -n 1 "$T/checks")" = $((DAY0 + 120)) ]'
expect "aaaa: then the slots, from 10:10:32" '[ "$(sed -n 2p "$T/checks")" = $((DAY0 + 632)) ] && slots 2 632'
expect "aaaa: 24 h gives 96 slot checks, each 900 s apart (no drift)" '[ "$(wc -l < "$T/checks")" = 97 ] && [ "$(gaps)" = "900 " ]'
daemon_run "$DAY0" $((DAY0 + 4 * 3600)) bbbb
expect "bbbb: the slots, from 10:14:23, each 900 s apart" '[ "$(sed -n 2p "$T/checks")" = $((DAY0 + 863)) ] && slots 2 863 && [ "$(gaps)" = "900 " ]'

echo $((DAY0 + 3600 + 100)) > "$T/step-at"
echo 18000 > "$T/step-by"
daemon_run "$DAY0" $((DAY0 + 10 * 3600))
expect "a clock step of +5 h: the checks stay at the slots, with no burst" 'slots 2 632 && [ "$(gaps | cut -d" " -f1)" = 900 ]'
expect "a clock step of +5 h: the next check is at the first slot after the new time" '[ "$(first_after $((DAY0 + 3600 + 100 + 18000)))" = $((DAY0 + 6 * 3600 + 632)) ]'
echo $((DAY0 + 3600 + 100)) > "$T/step-at"
echo -10800 > "$T/step-by"
daemon_run "$DAY0" $((DAY0 + 3 * 3600))
expect "a clock step of -3 h: the checks stay at the slots" 'slots 2 632'
expect "a clock step of -3 h: the next check is at the first slot after the new time" 'grep -qx $((DAY0 - 2 * 3600 + 632)) "$T/checks"'

# A check that takes 20 min: the next check is at the first slot after
# its end, and no check catches up.
echo 1200 > "$T/check-s"
daemon_run "$DAY0" $((DAY0 + 6 * 3600))
rm -f "$T/check-s"
expect "checks of 20 min: each at a slot, 30 min apart, no burst" 'slots 2 632 && [ "$(gaps)" = "1800 " ]'

# No clock-ok: the boot check, then a check each hour, until a check sets
# the clock (here the second check). Then the slots.
echo 2 > "$T/clock-at"
daemon_run "$DAY0" $((DAY0 + 4 * 3600)) aaaa noclock
rm -f "$T/clock-at"
expect "no clock: the boot check at 2 min, then one 1 h later" '[ "$(sed -n 1p "$T/checks")" = $((DAY0 + 120)) ] && [ "$(sed -n 2p "$T/checks")" = $((DAY0 + 120 + 3600)) ]'
expect "that check sets the clock: then the slots" '[ "$(sed -n 3p "$T/checks")" = $((DAY0 + 3600 + 632)) ] && slots 3 632'

echo "test-nt-update: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || { echo "keep: $T"; exit 1; }
