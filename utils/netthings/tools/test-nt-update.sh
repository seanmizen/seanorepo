#!/bin/bash
# test-nt-update.sh: test initramfs/nt-update on the PC, with no tablet
# (REQ-NETTHINGS-014 to REQ-NETTHINGS-018).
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
	rm -f "$T/nand/"* "$T/rebooted"
	echo old-a > "$T/nand/kernel-a"; echo env > "$T/nand/env"; echo env > "$T/nand/env-redund"
}
nt() { env -i PATH="$T/bin:/usr/bin:/bin" NT_ROOT="$T/root" NT_NAND="$T/nand.sh" NT_SIG="$T/sig/bin/nt-sig" NT_REBOOT="$T/bin/reboot" NT_CLOCK="$T/bin/nt-clock" "$BB" sh "$N/initramfs/nt-update" "$@"; }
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

echo "test-nt-update: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || { echo "keep: $T"; exit 1; }
