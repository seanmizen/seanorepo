#!/bin/bash
# update.sh HOST [--image FILE] [--no-wait]: put a new image on a running
# netthings tablet over SSH (REQ-NETTHINGS-004).
#
#   ./update.sh netthings-065d.local
#   ./update.sh 10.9.8.155 --image ~/.cache/netthings/out/kernel.itb
#
# It copies the image (kernel.itb from build.sh), checks the copy, writes it
# to kernel-b and reads it back, erases the U-Boot env (the trial count
# starts at 0), and restarts the tablet. The tablet boots the image as a
# trial. When the panel's server answers, nt-promote makes it kernel-a.
# Else, after 2 trials, the tablet boots kernel-a again.
#
# With no --no-wait, it waits for the tablet and shows the result.
# The PC needs SSH access as root (the key that install.sh put on the tablet).
set -euo pipefail

say() { echo "update.sh: $(date +%T) $*"; }
die() { echo "update.sh: $*" >&2; exit 1; }

HOST="" IMAGE="${NT_OUT:-${NT_CACHE:-$HOME/.cache/netthings}/out}/kernel.itb" WAIT=1
while [ $# -gt 0 ]; do
	case $1 in
	--image) IMAGE=$2; shift 2 ;;
	--no-wait) WAIT=""; shift ;;
	-h | --help) sed -n '2,16p' "$0"; exit 0 ;;
	-*) die "unknown option: $1" ;;
	*) [ -z "$HOST" ] || die "give one HOST"; HOST=$1; shift ;;
	esac
done
[ -n "$HOST" ] || die "usage: update.sh HOST [--image FILE] [--no-wait]"
[ -s "$IMAGE" ] || die "no image at $IMAGE (run build.sh)"

# The host key changes only at an install. Keep it out of known_hosts all the
# same: the address of a tablet can change, and the warning stops BatchMode.
t() { ssh -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "root@$HOST" "$@"; }

say "$HOST: $(t 'hostname; cat /etc/netthings-version' | tr '\n' ' ')" || die "cannot SSH to root@$HOST"
t '. /bin/nt-nand; layout_ok' || die "$HOST has a different NAND layout: install it with install.sh"
# A trial boot that nt-promote has made kernel-a is the known-good image:
# an update can go on. A trial boot with no promote yet must finish first.
case $(t 'cat /proc/cmdline') in
*nt.boot=try*)
	t 'grep -q "is now kernel-a" /tmp/initlog' ||
		die "$HOST is in a trial boot now: wait for the promote, then try again"
	;;
esac

say "copy $(basename "$IMAGE") ($(stat -c %s "$IMAGE") bytes)"
t 'cat > /tmp/update.itb' < "$IMAGE"
[ "$(md5sum < "$IMAGE" | cut -d' ' -f1)" = "$(t 'md5sum < /tmp/update.itb' | cut -d' ' -f1)" ] || die "the copy on $HOST is not the same: nothing written"

say "write kernel-b, read it back, erase the env, restart"
# The lock of nt-update (REQ-NETTHINGS-015): the tablet and this script must
# not write kernel-b at the same time. The lock stays until the restart.
t 'mkdir /tmp/nt-update.lock 2>/dev/null && echo update.sh > /tmp/nt-update.lock/pid' ||
	die "$HOST installs an update by itself now: wait, then try again (nt-update status)"
# setsid: the restart must not stop this SSH command before it returns.
t '. /bin/nt-nand; wr kernel-b /tmp/update.itb && erase env && erase env-redund && sync && rm -f /tmp/update.itb &&
	(setsid sh -c "sleep 2; reboot -f" </dev/null >/dev/null 2>&1 &) && echo WRITTEN' | grep -q WRITTEN || {
	t 'rm -f /tmp/nt-update.lock/pid; rmdir /tmp/nt-update.lock' || true
	die "the write to kernel-b failed: kernel-a does not change, the tablet does not restart"
}
[ -n "$WAIT" ] || { say "restarting: the trial boot passes when the server answers"; exit 0; }

say "wait for the trial boot"
sleep 20
for _ in $(seq 1 60); do
	boot=$(t 'grep -o "nt.boot=[a-z]*" /proc/cmdline' 2>/dev/null) && break
	sleep 5
done
[ -n "${boot:-}" ] || die "$HOST does not answer after 5 minutes: look at its screen"
say "$HOST is up: $boot, $(t 'cat /etc/netthings-version')"
[ "$boot" = nt.boot=try ] || die "not a trial boot ($boot): the new image did not load, kernel-a runs"
for _ in $(seq 1 40); do
	r=$(t 'grep -h "nt-promote:\|trial failed" /tmp/initlog' 2>/dev/null || true)
	[ -n "$r" ] && break
	sleep 5
done
echo "$r" | sed 's/^/  /'
case $r in
*"is now kernel-a"*) say "done: the new image is kernel-a" ;;
*) die "no promote yet: the tablet restarts and tries again, then goes back to kernel-a" ;;
esac
