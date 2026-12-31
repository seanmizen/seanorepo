#!/bin/bash
# assert.sh: checks a target machine against the requirements, and exits 0
# only if every check passes.
#
# Where: on the target machine. provision.sh and test-vm.sh send it over SSH
#        (`bash -s`), so it must not read any file beside it.
# When:  twice in each run:
#          1. PHASE=firstboot, before setup-server-environment.sh. It checks only what the
#             installer produced.
#          2. PHASE=provisioned, after setup-server-environment.sh and a reboot. It checks
#             everything.
# Why:   the exit code is the result, so nobody must read a console
#        (REQ-EMU-003). A check that fails in firstboot and passes in
#        provisioned shows a fault that setup-server-environment.sh repaired
#        (REQ-SERVER-004).
#
# Every check is the same on arm64 and amd64. Where a name differs by
# architecture, the check uses a glob.
set -uo pipefail

EXPECT_ARCH="${EXPECT_ARCH:-}"
# No default (REQ-SERVER-014). provision.sh and test-vm.sh always pass it.
EXPECT_HOSTNAME="${EXPECT_HOSTNAME:?EXPECT_HOSTNAME must be set - the name this machine should have}"
DEPLOY_USER="${DEPLOY_USER:-srv}"
PHASE="${PHASE:-provisioned}"
# Must match the default in payload/setup-developer-environment.sh, which clones here, and the
# path services/deploy.sh resolves as the deploy user. A check that depends on
# the checkout and cannot find one SKIPS with the path it looked at printed, so
# a disagreement between the three is visible rather than silent.
REPO_DIR="${REPO_DIR:-/home/$DEPLOY_USER/projects/seanorepo}"
RELEASE_BRANCH="${RELEASE_BRANCH:-release}"

case "$PHASE" in
    firstboot | provisioned) ;;
    *) echo "assert.sh: PHASE must be 'firstboot' or 'provisioned', not '$PHASE'" >&2; exit 2 ;;
esac

pass=0
fail=0
skip=0

ok()   { printf '  \033[32m/\033[0m %s\n' "$1"; pass=$((pass + 1)); }
no()   { printf '  \033[31mX\033[0m %s\n' "$1"; fail=$((fail + 1)); }
sk()   { printf '  \033[33m-\033[0m %s \033[33m(skipped: %s)\033[0m\n' "$1" "$2"; skip=$((skip + 1)); }
# The eval runs in a SUBSHELL. `eval` in the current shell lets a check that
# contains `exit` stop assert.sh itself. The checks after it do not run, the
# summary does not print, and the script exits with the code of that `exit`.
# The run then reports success for checks that did not run. This fault
# occurred once: a wireless check with a bare `exit 0` skipped the whole
# firewall section on real hardware and returned 0. QEMU has no 802.11 device,
# so no VM run reached that branch, and the harness could not catch the fault.
#
# The subshell fixes the whole class of fault, for every check.
check() { if ( eval "$2" ) > /dev/null 2>&1; then ok "$1"; else no "$1"; fi; }

# sshd's OWN value for one keyword, lowercased and printed bare.
#
# `sshd -T` makes sshd parse its own configuration exactly as it will at the
# next connection, with drop-ins, Match blocks and lexical precedence all
# resolved. The result is the EFFECTIVE configuration. A keyword in a drop-in
# that sorts too late, or in a file that sshd never globs, reports the
# compiled-in default here, while `grep` on that file finds the keyword.
#
# This is the logind_handler rule applied to sshd, and it is why there is no
# fall back to a grep of 10-debbie-keys-only.conf. A drop-in that sshd has not
# read is the bug REQ-SERVER-008 exists to catch, so a check that the file
# could satisfy would pass in the failing state.
sshd_effective() {
    # sudo: sshd is in /usr/sbin, off the deploy user's PATH, and needs root
    # to read the host keys.
    sudo -n sshd -T 2> /dev/null | awk -v k="$(printf '%s' "$1" | tr 'A-Z' 'a-z')" \
        'tolower($1) == k { print tolower($2); exit }'
}

# journald's OWN size limit for the persistent journal, as the running daemon
# reported it, e.g. `1.0G`.
#
# journald logs "System Journal (...) is 8.0M, max 1.0G, 990.1M free." each
# time it opens /var/log/journal. The `max` there is the limit it computed
# from its configuration, so it is the effective value. If journald never read
# the drop-in, this line reports the default (10% of the filesystem). This is
# the logind_handler rule applied to journald. The last such line of this boot
# comes from the running daemon.
#
# The match uses the syslog identifier. `-u` is not reliable here, because
# journald does not always tag its reports about its own files with its unit.
# The size is printed as `1.0G` or `1G` depending on the systemd version, so
# both count.
journal_usage_line() {
    sudo -n journalctl -b -t systemd-journald -o cat --no-pager 2> /dev/null |
        grep -E '^System Journal .* max ' | tail -n 1
}
journal_max_use() {
    journal_usage_line | sed -n 's/.* max \([0-9.]*[KMGT]\).*/\1/p' | sed 's/\.0\([KMGT]\)$/\1/'
}

# logind's LIVE view of one of its Handle* properties, printed bare.
#
# `busctl get-property ... HandlePowerKey` answers `s "ignore"`. The answer is
# the running configuration. It does not come from the file. A drop-in that was
# written but never read reports the compiled-in default here. That state took
# the machine down twice, and it is why REQ-SERVER-001 is asserted only after a
# reboot.
#
# The function does not use `loginctl show-session`. The server is headless and
# assert.sh arrives over SSH, so there is no seat and no graphical session to
# query. The manager object exists whether a user is logged in or not.
#
# There is also no fall back to a grep of the drop-in. A file that logind has
# not read is the bug, so a check that the file's contents satisfy would pass
# in the failing state. The functions below apply the same rule to sshd,
# journald and apt.
logind_handler() {
    busctl get-property org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager "$1" 2>/dev/null |
        awk '{print $2}' | tr -d '"'
}

# apt's OWN value for one configuration key, printed bare, or EMPTY if nothing
# under /etc/apt/apt.conf.d sets it.
#
# `apt-config shell` is apt's parser reading apt's own configuration tree.
# unattended-upgrades reads the same tree: it asks python-apt for
# `Unattended-Upgrade::Automatic-Reboot` and gets the value this prints. So
# this is the EFFECTIVE configuration. A key in a file that apt never reads
# reports empty here, while `grep` on that file finds the key. Causes include
# the wrong directory, the wrong name, or an earlier syntax error that made apt
# discard the rest of the file. This is the logind_handler rule applied to apt,
# and it is why there is no fall back to a grep of 50unattended-upgrades.
#
# Empty for an unset key is the whole point for REQ-SERVER-006. The package
# default for Automatic-Reboot is already false, so a check that accepted
# "false or unset" would pass on a machine where nobody had ever considered the
# question - which is precisely the state the requirement forbids.
apt_config_value() {
    local value=
    eval "$(apt-config shell value "$1" 2> /dev/null)"
    printf '%s' "$value"
}

# unattended-upgrades' OWN list of the suites it will upgrade from, expanded.
#
# `--dry-run --debug` prints "Allowed origins are: ..." with ${distro_codename}
# already substituted against the running release. That substitution happens
# nowhere else and is visible nowhere else: apt-config reports the literal
# "${distro_codename}", so a pattern hardcoded to the wrong codename -
# `bookworm-security` on a trixie machine, which is what half the tutorials online
# will hand you - reads as perfectly well-formed there while matching nothing
# at all in reality.
#
# `grep -m1` closes the pipe on the first match, so unattended-upgrade dies of
# SIGPIPE on its next debug line, which is the one immediately after. That is
# deliberate and load-bearing: a --dry-run allowed to finish DOWNLOADS every
# candidate .deb, and an assertion that fetches packages is changing the machine it
# claims to be describing. Measured at about a second, with no Get: lines.
unattended_upgrade_origins() {
    sudo -n unattended-upgrade --dry-run --debug 2> /dev/null |
        grep -m1 '^Allowed origins are: ' |
        sed 's/^Allowed origins are: //'
}

# Stated up front so a pasted log says which of the two runs it came from. The
# same check name means different things in each, which is the entire point.
if [ "$PHASE" = firstboot ]; then
    echo "### PHASE=firstboot - asserting what the INSTALLER produced."
    echo "### setup-server-environment.sh has NOT run. A failure below is an install bug."
else
    echo "### PHASE=provisioned - asserting the provisioned machine."
fi

echo
echo "== system =="
if [ -n "$EXPECT_ARCH" ]; then
    # Catches a harness mix-up: the wrong netboot images for the chosen guest.
    check "architecture is $EXPECT_ARCH" "[ \"\$(dpkg --print-architecture)\" = '$EXPECT_ARCH' ]"
fi
check "Debian 13 (trixie)"        '. /etc/os-release; [ "$VERSION_CODENAME" = trixie ]'
check "timezone is Europe/London" '[ "$(timedatectl show -p Timezone --value)" = Europe/London ]'
check "DNS and routing work"      'getent hosts deb.debian.org'

# REQ-SERVER-004. Asserted in BOTH phases. In `firstboot` only the installer
# has touched the machine, so a pass here means the preseed produced a usable
# identity. A failure here and a pass in `provisioned` means that
# setup-server-environment.sh hid an install fault.
#
# The hostname is checked in three places, because the fault can split them:
# the running hostname, the static one in /etc/hostname, and the 127.0.1.1
# line. The machine that showed the fault had `192` in all three. A machine
# repaired by hostnamectl alone has the first two right and the third stale.
echo
echo "== identity (REQ-SERVER-004) =="
check "hostname is $EXPECT_HOSTNAME" \
    "[ \"\$(hostname)\" = '$EXPECT_HOSTNAME' ]"
check "static hostname is $EXPECT_HOSTNAME" \
    "[ \"\$(hostnamectl --static)\" = '$EXPECT_HOSTNAME' ]"
# Accepts either separator - late_command writes a space, setup-server-environment.sh a tab.
check "127.0.1.1 maps to $EXPECT_HOSTNAME" \
    "grep -qE '^127\.0\.1\.1[[:space:]]+$EXPECT_HOSTNAME([[:space:]]|\$)' /etc/hosts"
check "no leftover 127.0.1.1 line" \
    '[ "$(grep -c "^127\.0\.1\.1" /etc/hosts)" -eq 1 ]'
check "avahi-daemon installed"    'dpkg-query -W -f="\${Status}" avahi-daemon 2>/dev/null | grep -q "^install ok installed"'
check "libnss-mdns installed"     'dpkg-query -W -f="\${Status}" libnss-mdns 2>/dev/null | grep -q "^install ok installed"'
check "nsswitch resolves .local via mdns" 'grep -qE "^hosts:.*mdns" /etc/nsswitch.conf'
check "avahi-daemon enabled"      'systemctl is-enabled avahi-daemon'
check "avahi-daemon active"       'systemctl is-active avahi-daemon'
# The one check that exercises the whole path rather than its parts. nss-mdns
# asks the local avahi-daemon, which answers for the name it publishes, so this
# proves the machine would answer to $EXPECT_HOSTNAME.local - see the README for
# what it does NOT prove, which is that another machine on the LAN can hear it.
check "$EXPECT_HOSTNAME.local resolves" \
    "getent hosts '$EXPECT_HOSTNAME.local' || avahi-resolve -n '$EXPECT_HOSTNAME.local'"

echo
echo "== boot chain =="
# The reason the harness uses pflash rather than -bios: without a writable
# variable store the installer's boot entry is discarded and none of this holds.
check "booted via UEFI"           '[ -d /sys/firmware/efi ]'
check "ESP is mounted"            'findmnt -no TARGET /boot/efi'
# The ESP is vfat mounted umask=0077, so only root can traverse it. Without
# sudo these read as permission denied, which a [ -f ] test cannot tell apart
# from the file genuinely being absent - the machine boots through GRUB either way.
check "grub EFI config present"   'sudo -n test -f /boot/efi/EFI/debian/grub.cfg'
# Globbed on purpose: BOOTAA64.EFI on arm64, BOOTX64.EFI on amd64. The glob has
# to be expanded by root inside sh -c: an unprivileged shell cannot expand it
# against an unreadable directory and would hand ls the literal pattern.
check "removable-path loader"     'sudo -n sh -c "ls /boot/efi/EFI/BOOT/BOOT*.EFI"'
check "fstab mounts by UUID"      'grep -q "^UUID=" /etc/fstab'

echo
echo "== services =="
check "systemd reached a steady state" 'systemctl is-system-running --wait | grep -qE "running|degraded"'
check "ssh enabled"               'systemctl is-enabled ssh'
check "ssh active"                'systemctl is-active ssh'
check "headless (no display manager)" '! systemctl list-unit-files | grep -qE "^(gdm3?|sddm|lightdm)\.service"'

echo
echo "== provisioning =="
# REQ-SERVER-003. The user, its sudo membership and the sudoers drop-in all
# come from the preseed, so they hold in both phases.
check "user $DEPLOY_USER exists"  "id '$DEPLOY_USER'"
check "$DEPLOY_USER in sudo"      "id -nG '$DEPLOY_USER' | tr ' ' '\n' | grep -qx sudo"
check "passwordless sudo works"   'sudo -n true'

if [ "$PHASE" = provisioned ]; then
    # The docker group does not exist at install time - setup-developer-environment.sh installs
    # the engine, whose package creates it. Skipped rather than failed at first
    # boot, because its absence there is correct rather than a regression.
    #
    # This check alone is NOT evidence that Docker works. A group can exist
    # with no daemon behind it. The docker section below checks the daemon.
    check "$DEPLOY_USER in docker" "id -nG '$DEPLOY_USER' | tr ' ' '\n' | grep -qx docker"
    # setup-server-environment.sh adds the group, so the check waits for the
    # provisioned phase. The proof that it works is the README journalctl
    # commands, which run as this user without sudo.
    check "$DEPLOY_USER in systemd-journal" "id -nG '$DEPLOY_USER' | tr ' ' '\n' | grep -qx systemd-journal"

    # REQ-SERVER-001 - asserted after a reboot, which is when the drop-in takes
    # effect. setup-server-environment.sh does not restart logind, on purpose.
    check "lid-close drop-in present" '[ -f /etc/systemd/logind.conf.d/10-debbie-nosleep.conf ]'
    # Asked of the running manager through logind_handler, like the keys
    # below, with no fall back to the text of the drop-in. A file that logind
    # never read is the fault. setup-server-environment.sh sets all three lid
    # handlers, so all three are asserted. On external power or when docked,
    # logind reads the latter two instead of HandleLidSwitch.
    # HandleLidSwitchDocked defaults to `ignore` in systemd, so that check is a
    # regression guard: removing its line does not make it red. The other two
    # default to suspend.
    check "lid close ignored"         '[ "$(logind_handler HandleLidSwitch)" = ignore ]'
    check "lid close on power ignored" '[ "$(logind_handler HandleLidSwitchExternalPower)" = ignore ]'
    check "lid close docked ignored"  '[ "$(logind_handler HandleLidSwitchDocked)" = ignore ]'
    check "sleep.target masked"       '[ "$(systemctl is-enabled sleep.target 2>&1)" = masked ]'
    # REQ-SERVER-001. systemd's default is HandlePowerKey=poweroff, so a brief
    # press shuts the whole machine down cleanly. That took the server down
    # twice in one evening. Asserted against the running manager, so
    # `poweroff` here fails the run.
    check "power key ignored"         '[ "$(logind_handler HandlePowerKey)" = ignore ]'
    # The value is `ignore`. The planned shutdown path is `systemctl poweroff`
    # over SSH. The emergency path is the firmware's own force-off, which holds
    # the rail down and does not consult logind. A value of poweroff would open
    # the hole again for anyone who held the button a moment too long.
    check "long power press ignored"  '[ "$(logind_handler HandlePowerKeyLongPress)" = ignore ]'
    check "suspend key ignored"       '[ "$(logind_handler HandleSuspendKey)" = ignore ]'
    check "hibernate key ignored"     '[ "$(logind_handler HandleHibernateKey)" = ignore ]'

    # REQ-SERVER-007. Read from the running journald. The drop-in is not read.
    check "journald size capped"      '[ "$(journal_max_use)" = 1G ]'
    echo "      journald reports: $(journal_usage_line || true)"

    # REQ-SERVER-008. Asked of sshd. The drop-in is not read, because a file
    # that sshd never read is the fault under test. The value must be exactly
    # `no`, and "no or unset" is not enough. Measured on stock trixie,
    # `sshd -T` reports PasswordAuthentication=yes and
    # PermitRootLogin=without-password, so an unset key IS the failing state
    # for both.
    #
    # KbdInteractiveAuthentication defaults to `no` on trixie, so that check is
    # a regression guard: removing the drop-in does not make it red. Removing
    # the drop-in makes the other two red, and a test run showed this.
    check "sshd config is valid"           'sudo -n sshd -t'
    check "ssh passwords refused"          '[ "$(sshd_effective PasswordAuthentication)" = no ]'
    check "ssh keyboard-interactive refused" '[ "$(sshd_effective KbdInteractiveAuthentication)" = no ]'
    check "ssh root login refused"         '[ "$(sshd_effective PermitRootLogin)" = no ]'
    check "ssh still accepts keys"         '[ "$(sshd_effective PubkeyAuthentication)" = yes ]'
    check "$DEPLOY_USER has an authorized key" \
        "sudo test -s /home/$DEPLOY_USER/.ssh/authorized_keys"
else
    sk "$DEPLOY_USER in docker"   "setup-developer-environment.sh creates the group"
    sk "lid-close drop-in present" "setup-server-environment.sh writes it"
    sk "lid close ignored"         "setup-server-environment.sh writes it"
    sk "lid close on power ignored" "setup-server-environment.sh writes it"
    sk "lid close docked ignored"  "setup-server-environment.sh writes it"
    sk "sleep.target masked"       "setup-server-environment.sh masks it"
    sk "power key ignored"         "setup-server-environment.sh writes it"
    sk "long power press ignored"  "setup-server-environment.sh writes it"
    sk "suspend key ignored"       "setup-server-environment.sh writes it"
    sk "hibernate key ignored"     "setup-server-environment.sh writes it"
    sk "journald size capped"      "setup-server-environment.sh writes the drop-in"
    sk "sshd config is valid"              "setup-server-environment.sh writes the drop-in"
    sk "ssh passwords refused"             "setup-server-environment.sh writes the drop-in"
    sk "ssh keyboard-interactive refused"  "setup-server-environment.sh writes the drop-in"
    sk "ssh root login refused"            "setup-server-environment.sh writes the drop-in"
    sk "ssh still accepts keys"            "setup-server-environment.sh writes the drop-in"
    sk "$DEPLOY_USER has an authorized key" "setup-server-environment.sh writes the drop-in"
fi

# REQ-SERVER-006 - the machine patches itself, from the security suite only, and
# never reboots itself to do it.
#
# TWO INDEPENDENT HALVES, and a machine can have either without the other. The apt
# configuration says what may be upgraded. The systemd timers say whether
# anything ever asks. A perfect 50unattended-upgrades on a host with
# apt-daily-upgrade.timer masked applies no patch after installation and
# reports nothing. cloudflared's self-update once failed in this way: it did
# not keep itself current for sixteen months, and nothing reported it. So the
# timers are asserted against systemd, and a config file is not enough.
#
# Both timers, not just the upgrade one. apt-daily.timer refreshes the package
# lists. apt-daily-upgrade.timer invokes unattended-upgrade. The second can only
# install what the first has told apt about, so a machine with stale lists installs
# the security fixes it heard about last, forever.
echo
echo "== unattended upgrades (REQ-SERVER-006) =="
# Built from the RUNNING release rather than written out, so this file does not
# have to be edited on the day the machine moves to Debian 14 - and so that a machine
# whose pattern was hardcoded to the previous codename goes red here.
EXPECT_SECURITY_ORIGIN="origin=Debian,codename=$(
    . /etc/os-release 2> /dev/null
    printf '%s' "${VERSION_CODENAME:-unknown}"
)-security,label=Debian-Security"
# Asserted in BOTH phases, because this one is the INSTALLER's doing rather
# than setup-server-environment.sh's: the preseed asks for it with apt-setup/services-select,
# and there is no point configuring a security-only upgrade policy on a machine
# whose apt cannot reach the security suite at all. A red here at firstboot is
# an install bug, which is exactly what the phase split is for.
check "the security suite is in apt's sources" \
    'apt-cache policy | grep -q "l=Debian-Security"'
if [ "$PHASE" = provisioned ]; then
    check "unattended-upgrades installed" \
        'dpkg-query -W -f="\${Status}" unattended-upgrades 2>/dev/null | grep -q "^install ok installed"'
    # powermgmt-base is not installed, on purpose. See the note in
    # setup-server-environment.sh. With it present, unattended-upgrades skips
    # every run while the machine is on battery. The server is a laptop, so its
    # battery is always discoverable.
    check "powermgmt-base absent, so a battery cannot pause patching" \
        '! dpkg-query -W -f="\${Status}" powermgmt-base 2>/dev/null | grep -q "^install ok installed"'
    check "apt-daily.timer enabled"          '[ "$(systemctl is-enabled apt-daily.timer 2>/dev/null)" = enabled ]'
    check "apt-daily.timer active"           'systemctl is-active apt-daily.timer'
    check "apt-daily-upgrade.timer enabled"  '[ "$(systemctl is-enabled apt-daily-upgrade.timer 2>/dev/null)" = enabled ]'
    check "apt-daily-upgrade.timer active"   'systemctl is-active apt-daily-upgrade.timer'
    # What turns the timer's daily run into an actual upgrade. 20auto-upgrades
    # sets it. This reads apt's parsed value, so a file apt never read is red.
    check "apt's periodic unattended upgrade is on" \
        '[ "$(apt_config_value APT::Periodic::Unattended-Upgrade)" = 1 ]'

    # Printed before the check, like the firewall section's offenders. A bare
    # red line that says the origins are wrong, but not what they are, is a bad
    # afternoon.
    uu_origins="$(unattended_upgrade_origins)"
    echo "  allowed origins: ${uu_origins:-<none reported>}"
    echo "  expected:        $EXPECT_SECURITY_ORIGIN"
    # EXACT, not "contains -security". Debian's stock configuration enables
    # three patterns and one of them is the whole stable suite with no security
    # label at all, so "at least one security origin is present" is satisfied by
    # the very configuration this requirement exists to replace. An extra origin
    # is a failure, not a curiosity - the same reason the firewall counts ports.
    check "only the security suite is upgraded unattended" \
        "[ \"\$uu_origins\" = '$EXPECT_SECURITY_ORIGIN' ]"

    # THE ONE THAT MATTERS MOST. The server runs unattended. A reboot that
    # does not restore the network is an outage that nobody watches for. The
    # wifi configuration is not settled: REQ-NETWORK-004 has the status
    # proposed.
    #
    # `= false`, not "false or unset". The package default is already false, so
    # accepting unset would pass on a machine where nobody had ever considered the
    # question, and a security-relevant property has to be true on purpose
    # rather than by accident.
    uu_reboot="$(apt_config_value Unattended-Upgrade::Automatic-Reboot)"
    echo "  Unattended-Upgrade::Automatic-Reboot: ${uu_reboot:-<unset>}"
    check "automatic reboot explicitly disabled" '[ "$uu_reboot" = false ]'
else
    sk "unattended-upgrades installed"       "setup-server-environment.sh installs it"
    sk "powermgmt-base absent, so a battery cannot pause patching" \
        "only meaningful once setup-server-environment.sh has installed unattended-upgrades"
    sk "apt-daily.timer enabled"             "setup-server-environment.sh enables it"
    sk "apt-daily.timer active"              "setup-server-environment.sh enables it"
    sk "apt-daily-upgrade.timer enabled"     "setup-server-environment.sh enables it"
    sk "apt-daily-upgrade.timer active"      "setup-server-environment.sh enables it"
    sk "apt's periodic unattended upgrade is on" "setup-server-environment.sh writes 20auto-upgrades"
    sk "only the security suite is upgraded unattended" "setup-server-environment.sh writes the drop-in"
    sk "automatic reboot explicitly disabled"           "setup-server-environment.sh writes the drop-in"
fi

# REQ-DEPLOY-004 - the deploy is `yarn prod:docker`, so the engine has to be
# there and has to be usable by the account the deploy runs as.
#
# The membership check above is not repeated here, because on its own it
# proves nothing: a group can exist with no daemon behind it. `docker info` is
# the check that
# cannot be satisfied by an empty group - it opens /var/run/docker.sock and
# asks the daemon its version.
#
# Run WITHOUT sudo, on purpose. `sudo docker info` would pass on a machine where
# the deploy user has no access at all, which is the failure this is for.
# assert.sh arrives over a fresh SSH connection, so the session carries the
# docker group. A session that predates `usermod -aG` would not, and the right
# answer to that is to log in again rather than to reach for sudo.
echo
echo "== docker (REQ-DEPLOY-004) =="
if [ "$PHASE" = provisioned ]; then
    check "docker-ce installed" \
        'dpkg-query -W -f="\${Status}" docker-ce 2>/dev/null | grep -q "^install ok installed"'
    check "apt keyring present"       '[ -s /etc/apt/keyrings/docker.gpg ]'
    # Idempotency, asserted rather than assumed. setup-server-environment.sh runs more than
    # once on any machine that is ever repaired, and the classic way to write this
    # step is an append, which leaves apt warning about a doubly-configured
    # repository on every update. One line is the whole claim.
    check "exactly one docker apt source" \
        '[ "$(grep -rhsE "^deb .*download\.docker\.com" /etc/apt/sources.list /etc/apt/sources.list.d/ | wc -l)" -eq 1 ]'
    check "docker.service enabled"    'systemctl is-enabled docker'
    check "docker.service active"     'systemctl is-active docker'
    # --format, not a bare `docker info`: it makes the check depend on an
    # answer from the daemon rather than on an exit code, and a client that
    # cannot reach the socket prints its error to stderr and yields nothing.
    check "docker info works as $DEPLOY_USER without sudo" \
        '[ -n "$(docker info --format "{{.ServerVersion}}" 2>/dev/null)" ]'
    # `docker compose`, not `docker-compose`. yarn prod:docker calls the v2
    # plugin, so the v1 python script being present would not help.
    check "docker compose plugin present" 'docker compose version'
else
    sk "docker-ce installed"          "setup-developer-environment.sh installs it"
    sk "apt keyring present"          "setup-developer-environment.sh fetches it"
    sk "exactly one docker apt source" "setup-developer-environment.sh writes it"
    sk "docker.service enabled"       "setup-developer-environment.sh installs it"
    sk "docker.service active"        "setup-developer-environment.sh installs it"
    sk "docker info works as $DEPLOY_USER without sudo" "setup-developer-environment.sh installs it"
    sk "docker compose plugin present" "setup-developer-environment.sh installs it"
fi

# REQ-DEPLOY-001 - the host deploys `release` and no other branch.
#
# Everything here runs as $DEPLOY_USER over a fresh SSH connection and WITHOUT
# sudo, on purpose, because that is the account the deploy runs as. A checkout
# root can read and the deploy user cannot write is the failure being guarded,
# and `sudo git -C ...` would pass straight through it.
#
# The `release` branch is created by `yarn release` from a dev machine, so on a
# machine provisioned before the first release it genuinely does not exist. That is
# a SKIP, not a failure: setup-server-environment.sh is explicitly forbidden from creating
# the branch, because doing so would ship whatever `main` was at provision time
# as though someone had decided to.
echo
echo "== repository checkout (REQ-DEPLOY-001) =="
if [ "$PHASE" = provisioned ]; then
    check "checkout exists at $REPO_DIR" '[ -d "$REPO_DIR/.git" ]'
    # The check reads every file, because a stat of the top directory is not
    # enough: `sudo git clone` into a pre-made srv-owned directory
    # leaves the directory right and everything inside it root-owned, and the
    # next unattended fetch is the thing that finds out.
    check "every file under $REPO_DIR is owned by $DEPLOY_USER" \
        '[ -d "$REPO_DIR" ] && [ -z "$(find "$REPO_DIR" ! -user "$DEPLOY_USER" -print -quit 2>/dev/null)" ]'
    # Idempotency, asserted rather than assumed: a second provisioning run that
    # re-cloned or re-added the remote would show up here. One remote, named
    # origin, pointing at the repository this generation is for.
    check "origin is the only remote, and is seanorepo" \
        '[ "$(git -C "$REPO_DIR" remote | wc -l)" -eq 1 ] \
         && git -C "$REPO_DIR" remote get-url origin | grep -q "seanmizen/seanorepo"'
    # The claim that provisioning needs no credential, made as something that
    # can fail. GIT_TERMINAL_PROMPT=0 so a repository that has become private
    # reports an auth error immediately instead of hanging for a username that
    # no unattended deploy will ever type.
    check "$DEPLOY_USER can reach origin with no credential" \
        'GIT_TERMINAL_PROMPT=0 git -C "$REPO_DIR" ls-remote --quiet origin HEAD'
    if [ ! -d "$REPO_DIR/.git" ]; then
        sk "HEAD is on $RELEASE_BRANCH" "no checkout at $REPO_DIR"
    elif git -C "$REPO_DIR" rev-parse --verify --quiet \
        "refs/remotes/origin/$RELEASE_BRANCH" > /dev/null 2>&1; then
        # symbolic-ref, not `git branch --show-current` or a rev-parse of the
        # SHA: it is false on a detached HEAD, which is a state a deploy can
        # leave behind and which compares equal by SHA while not tracking the
        # branch at all.
        check "HEAD is on $RELEASE_BRANCH" \
            '[ "$(git -C "$REPO_DIR" symbolic-ref --short -q HEAD)" = "$RELEASE_BRANCH" ]'
    else
        sk "HEAD is on $RELEASE_BRANCH" \
            "origin/$RELEASE_BRANCH does not exist yet - 'yarn release' creates it"
    fi
else
    sk "checkout exists at $REPO_DIR" "setup-developer-environment.sh clones it"
    sk "every file under $REPO_DIR is owned by $DEPLOY_USER" "setup-developer-environment.sh clones it"
    sk "origin is the only remote, and is seanorepo" "setup-developer-environment.sh clones it"
    sk "$DEPLOY_USER can reach origin with no credential" "setup-developer-environment.sh clones it"
    sk "HEAD is on $RELEASE_BRANCH" "setup-server-environment.sh checks it out"
fi

# The .deb files in the apt cache that are not a pending upgrade, one per line
# (REQ-DEPLOY-004). apt-daily.service downloads each pending upgrade into the
# cache (`apt-get -d dist-upgrade`), so such a file is not a leftover. A file
# is a pending upgrade when `apt-get -s dist-upgrade` plans to install its
# package at its version. Prints nothing when the cache holds only pending
# upgrades.
apt_cache_leftovers() {
    local plan f pkg ver
    plan="$(apt-get -s -o Debug::NoLocking=1 dist-upgrade 2> /dev/null)"
    for f in /var/cache/apt/archives/*.deb; do
        [ -e "$f" ] || continue
        pkg="$(dpkg-deb -f "$f" Package)"
        ver="$(dpkg-deb -f "$f" Version)"
        # A plan line: `Inst <package> [<old version>] (<new version> <origin> [<arch>])`.
        awk -v p="$pkg" -v v="($ver " '$1 == "Inst" && $2 == p && index($0, v) { found = 1 } END { exit !found }' <<< "$plan" \
            || echo "$f"
    done
}

# REQ-DEPLOY-004 - the other half of `yarn prod:docker`. Docker above proves the
# machine can run the containers. This proves it can get as far as asking.
#
# Everything here runs as $DEPLOY_USER over a fresh SSH connection, WITHOUT
# sudo, on purpose. The failure being guarded is a yarn that only root can
# reach, or one that is on PATH for an interactive login and not for the
# non-interactive shell the deploy timer actually uses.
echo
echo "== node and yarn (REQ-DEPLOY-004) =="
if [ "$PHASE" = provisioned ]; then
    check "node installed"            'node --version | grep -qE "^v[0-9]+\."'
    check "yarnpkg installed" \
        'dpkg-query -W -f="\${Status}" yarnpkg 2>/dev/null | grep -q "^install ok installed"'
    # The repository carries its own Yarn release (yarnPath in .yarnrc.yml),
    # so the system Yarn only starts it. apt owns that system Yarn: the yarn on
    # PATH must resolve to the yarnpkg package, not to a global npm install or
    # a corepack shim. `command -v` takes whichever comes first on PATH, so
    # this also catches a yarn that shadows the apt one.
    check "yarn is apt's yarnpkg" \
        '[ "$(readlink -f "$(command -v yarn)")" = "$(readlink -f /usr/bin/yarnpkg)" ]'
    # corepack itself may be installed: on Debian 13 nodejs depends on it.
    # What must not exist is a corepack shim that a package manager command
    # resolves to.
    check "no corepack shim on PATH" \
        '! for c in yarn yarnpkg pnpm pnpx; do p="$(command -v "$c")" && readlink -f "$p"; done | grep -q corepack'
    # The deploy timer runs /usr/bin/node. A person who deploys from an SSH
    # prompt must get the same Node, so the interactive shell must not put a
    # different Node first. fnm, nvm or a global install would do that.
    # setup-developer-environment.sh installs fnm on dev machines only.
    check "$DEPLOY_USER's interactive zsh runs /usr/bin/node" \
        "[ \"\$(sudo -n -u '$DEPLOY_USER' -i zsh -ic 'command -v node' 2> /dev/null | tail -1)\" = /usr/bin/node ]"
    # No version is written here either. The expected value is read out of the
    # repository's own packageManager field at assertion time, so this check
    # cannot drift from the repo any more than setup-server-environment.sh can - if the repo
    # bumps Yarn, both sides move together and nothing needs editing.
    if [ -f "$REPO_DIR/package.json" ]; then
        check "yarn --version matches the repo's packageManager" \
            'want=$(sed -n "s/.*\"packageManager\"[[:space:]]*:[[:space:]]*\"yarn@\([^\"+]*\).*/\1/p" "$REPO_DIR/package.json" | head -1); [ -n "$want" ] && [ "$(cd "$REPO_DIR" && yarn --version)" = "$want" ]'
    else
        # Reachable only if the checkout section above failed, so this skip is
        # a consequence and not an independent gap. A provisioned machine has
        # the repository, so on a healthy machine this check runs.
        sk "yarn --version matches the repo's packageManager" \
            "no package.json at $REPO_DIR - see the checkout section above"
    fi
    # The tools setup-developer-environment.sh installs for its own sake.
    # shist comes from its GitHub release: brew on macOS, a checksummed
    # tarball on Linux. No machine needs a Go toolchain.
    apt_leftovers="$(apt_cache_leftovers)"
    [ -n "$apt_leftovers" ] && printf '%s\n' "$apt_leftovers" | sed 's/^/  /'
    check "apt cache holds only pending upgrades" '[ -z "$apt_leftovers" ]'
    check "shist installed"           "sudo -n test -x ~$DEPLOY_USER/.local/bin/shist"
    check "shist runs"                "sudo -n -u $DEPLOY_USER ~$DEPLOY_USER/.local/bin/shist --help > /dev/null 2>&1"
    check "git config came from config-anywhere" \
        "sudo -n test -s ~$DEPLOY_USER/.gitconfig"
else
    sk "apt cache holds only pending upgrades" "setup-server-environment.sh clears it"
    sk "shist installed"              "setup-developer-environment.sh installs it"
    sk "shist runs"                   "setup-developer-environment.sh installs it"
    sk "git config came from config-anywhere" "setup-developer-environment.sh applies it"
    sk "node installed"               "setup-developer-environment.sh installs it"
    sk "yarnpkg installed"            "setup-developer-environment.sh installs it"
    sk "yarn is apt's yarnpkg"        "setup-developer-environment.sh links it"
    sk "no corepack shim on PATH"     "setup-developer-environment.sh removes the shims"
    sk "$DEPLOY_USER's interactive zsh runs /usr/bin/node" "setup-developer-environment.sh writes the shell config"
    sk "yarn --version matches the repo's packageManager"  "setup-developer-environment.sh enables it"
fi

# REQ-DEPLOY-002 / -003 / -005 / -006 - the deploy poller.
#
# The timer and the sudoers drop-in are what a machine HAS. The two properties that
# matter most are things deploy.sh DOES, and both are asserted as behaviour or
# as the absence of a thing rather than as the presence of a comment.
echo
echo "== release poller and deploy (REQ-DEPLOY-002) =="
DEPLOY_SCRIPT_REL="utils/debbie/2026-09-17/services/deploy.sh"
DEPLOY_SCRIPT="$REPO_DIR/$DEPLOY_SCRIPT_REL"
RELEASE_POLL_SCRIPT_REL="utils/debbie/2026-09-17/services/release-poll.sh"
RELEASE_POLL_SCRIPT="$REPO_DIR/$RELEASE_POLL_SCRIPT_REL"

#------------------------------------------------------------------------------
# One rule for every check that reads deploy.sh.
#
# deploy.sh lives in the checkout, and the checkout is on `release`. A
# `release` commit older than this generation does not contain this directory,
# so on such a machine the file CANNOT be there. setup-server-environment.sh
# says so and leaves the timer enabled on purpose.
#
# One state needs one rule. If the checks that READ deploy.sh skip in this
# state while the check for its PRESENCE fails, the two disagree about the same
# machine. The failure makes every `--full` run red for a reason unrelated to
# the branch under test, and REQ-EMU-003's exit code stops being a gate.
#
# A BARE SKIP IS NOT THE FIX EITHER. A skip whenever deploy.sh is missing makes
# a green run unable to tell "this machine legitimately predates the poller"
# from "the poller should be here and is gone". The second is a real fault: a
# broken clone, a lost mode bit, a file deleted on the machine. The firewall
# section forbids the same shape (REQ-SERVER-002): a check that reports green
# over a real hole.
#
# So the skip depends on the CAUSE, and the machine can answer that locally:
#
#   the checked-out commit does not track deploy.sh  -> the machine cannot have it
#                                                       -> SKIP, with the reason
#   it does track it, but the file is absent/not -x  -> something is wrong
#                                                       -> FAIL, loudly
#
# Asked with `git cat-file -e HEAD:<path>` rather than with `ls-tree` of the
# generation DIRECTORY, and against HEAD rather than against origin/release:
#
#   - the exact path, not the directory, because some commits have the
#     directory and no deploy.sh. On such a machine the file cannot exist.
#     The directory test calls that a fault, and it is not one.
#   - HEAD, because HEAD is what produced this working tree. origin/release is
#     a remote-tracking ref that may be stale (never fetched) or ahead of the
#     checkout, and either way it answers a question about a commit that is not
#     the one on disk. HEAD also needs no network, which matters: nothing in
#     assert.sh may depend on reaching a registry to decide whether to assert.
#------------------------------------------------------------------------------
deploy_expected=no
deploy_skip_reason=
if [ ! -d "$REPO_DIR/.git" ]; then
    deploy_skip_reason="no checkout at $REPO_DIR - see the checkout section above"
elif git -C "$REPO_DIR" cat-file -e "HEAD:$DEPLOY_SCRIPT_REL" 2> /dev/null; then
    deploy_expected=yes
else
    deploy_skip_reason="the commit on disk ($(git -C "$REPO_DIR" rev-parse --short HEAD 2> /dev/null || echo unreadable)) does not track $DEPLOY_SCRIPT_REL, so this machine cannot have it - '$RELEASE_BRANCH' predates the deploy poller"
fi

# The single rule. Every check below that reads $DEPLOY_SCRIPT - here, in the
# sudoers section and in the tunnel section - is gated on this and nothing else,
# so all of them agree about a machine rather than coinciding by accident.
deploy_script_expected() { [ "$deploy_expected" = yes ]; }

# Same rule for release-poll.sh, asked separately: some `release` commits
# track deploy.sh and not the poller.
release_poll_expected=no
release_poll_skip_reason=
if [ ! -d "$REPO_DIR/.git" ]; then
    release_poll_skip_reason="no checkout at $REPO_DIR - see the checkout section above"
elif git -C "$REPO_DIR" cat-file -e "HEAD:$RELEASE_POLL_SCRIPT_REL" 2> /dev/null; then
    release_poll_expected=yes
else
    release_poll_skip_reason="the commit on disk ($(git -C "$REPO_DIR" rev-parse --short HEAD 2> /dev/null || echo unreadable)) does not track $RELEASE_POLL_SCRIPT_REL - '$RELEASE_BRANCH' predates the release poller"
fi

# The BEHAVIOUR of the two scripts is tested against whichever copy is the one
# under test. The VM harness copies the commit under test to UNDER_TEST_DIR, so
# a harness run proves the scripts the PR is about, not whatever `release` was
# when the machine was cloned. On metal there is no such copy and the checkout's own
# scripts are tested, under the rules above.
if [ -n "${UNDER_TEST_DIR:-}" ] && [ -x "$UNDER_TEST_DIR/deploy.sh" ] && [ -x "$UNDER_TEST_DIR/release-poll.sh" ]; then
    DEPLOY_UNDER_TEST="$UNDER_TEST_DIR/deploy.sh"
    RELEASE_POLL_UNDER_TEST="$UNDER_TEST_DIR/release-poll.sh"
    behaviour_skip_reason=
elif deploy_script_expected && [ "$release_poll_expected" = yes ]; then
    DEPLOY_UNDER_TEST="$DEPLOY_SCRIPT"
    RELEASE_POLL_UNDER_TEST="$RELEASE_POLL_SCRIPT"
    behaviour_skip_reason=
else
    behaviour_skip_reason="no copy of the scripts under test: ${release_poll_skip_reason:-$deploy_skip_reason}"
fi

# A throwaway `origin` with a `release` branch two commits long, a machine cloned at
# the first, and shims for every command that could touch a running service.
# Each shim appends its argv to $1/calls and does nothing else, so a test can
# assert exactly which service commands a script ran - and a script that
# misbehaves writes a line to a file instead of rebuilding containers in the
# middle of an assertion run. The first commit has a list of server secrets
# with no file in it (REQ-SERVER-022), so a deploy with the webserver role
# needs no file in /etc/seanorepo. Prints the SHA `release` ends on.
SECRETS_LIST_REL="utils/debbie/2026-09-17/services/server-secrets.list"
scratch_release() {
    local t="$1" c
    mkdir -p "$t/bin"
    for c in docker yarn systemctl sudo; do
        printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' "$c" "$t" > "$t/bin/$c"
        chmod +x "$t/bin/$c"
    done
    git init -q --bare "$t/origin.git"
    git init -q "$t/w"
    mkdir -p "$t/w/$(dirname "$SECRETS_LIST_REL")"
    echo "# no secret files" > "$t/w/$SECRETS_LIST_REL"
    git -C "$t/w" add "$SECRETS_LIST_REL"
    git -C "$t/w" -c user.email=a@t -c user.name=a commit -q -m one
    git -C "$t/w" remote add origin "$t/origin.git"
    git -C "$t/w" push -q origin HEAD:refs/heads/release
    git clone -q -b release "$t/origin.git" "$t/machine"
    git -C "$t/w" -c user.email=a@t -c user.name=a commit -q --allow-empty -m two
    git -C "$t/w" push -q origin HEAD:refs/heads/release
    git -C "$t/w" rev-parse HEAD
}

# REQ-SERVER-017: a renamed app. The scratch checkout has one app, and its
# container holds a loopback port. Then the app directory gets a new name and
# its container a new name. The deploy must remove the old container, and the
# new container must start with the port.
#
# This check uses the real Docker. The shims replace yarn, systemctl and sudo.
# `yarn prod:docker` becomes `docker compose up` for each app of the scratch
# checkout. The docker shim sends each command to Docker, but it records the
# edge, the edge network and the two prunes and does not run them. deploy.sh
# removes only the containers whose compose files were in its own checkout,
# and here that is the scratch checkout. So the check cannot remove a container
# of this host. It removes its containers, networks and image when it ends.
# Returns 0 when every part of the check passed.
deploy_renamed_app() {
    local t="$1" real n port img=busybox:1.37 had_image=yes rc=0
    real="$(command -v docker)" || return 1
    scratch_release "$t" > /dev/null
    git -C "$t/machine" pull -q
    n="$(basename "$t" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9')"
    port=$((40000 + RANDOM % 20000))
    "$real" image inspect "$img" > /dev/null 2>&1 || had_image=no

    printf '#!/bin/sh\ncase "$*" in\n  *infra/edge/*|"image prune"*|"builder prune"*|"network "*) echo "docker $*" >> "%s/calls"; exit 0 ;;\nesac\nexec "%s" "$@"\n' \
        "$t" "$real" > "$t/bin/docker"
    printf '#!/bin/sh\necho "yarn $*" >> "%s/calls"\n[ "$1" = prod:docker ] || exit 0\nrc=0\nfor f in "$REPO_DIR"/apps/*/docker-compose.yml; do docker compose -f "$f" up --detach --quiet-pull || rc=1; done\nexit $rc\n' \
        "$t" > "$t/bin/yarn"
    chmod +x "$t/bin/docker" "$t/bin/yarn"

    mkdir -p "$t/machine/apps/old-$n" "$t/roles"
    printf 'services:\n  web:\n    image: %s\n    container_name: %s\n    command: ["sleep", "600"]\n    ports:\n      - "127.0.0.1:%s:80"\n' \
        "$img" "seanorepo-assert-old-$n" "$port" > "$t/machine/apps/old-$n/docker-compose.yml"
    "$real" compose -f "$t/machine/apps/old-$n/docker-compose.yml" up --detach --quiet-pull > /dev/null 2>&1 || rc=1

    mkdir -p "$t/machine/apps/new-$n"
    sed "s/seanorepo-assert-old-/seanorepo-assert-new-/" "$t/machine/apps/old-$n/docker-compose.yml" \
        > "$t/machine/apps/new-$n/docker-compose.yml"
    rm -r "$t/machine/apps/old-$n"

    PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" --force > "$t/out" 2>&1 || rc=1

    ! "$real" inspect "seanorepo-assert-old-$n" > /dev/null 2>&1 || rc=1
    [ "$("$real" inspect -f '{{.State.Running}}' "seanorepo-assert-new-$n" 2> /dev/null)" = true ] || rc=1
    "$real" port "seanorepo-assert-new-$n" 80 2> /dev/null | grep -qx "127.0.0.1:$port" || rc=1
    grep -q "removing container seanorepo-assert-old-$n" "$t/out" || rc=1

    "$real" rm -f "seanorepo-assert-old-$n" "seanorepo-assert-new-$n" > /dev/null 2>&1
    "$real" network rm "old-${n}_default" "new-${n}_default" > /dev/null 2>&1
    [ "$had_image" = yes ] || "$real" image rm "$img" > /dev/null 2>&1
    rm -rf "$t"
    return "$rc"
}

# REQ-SERVER-018: an app that fails does not stop the tunnel step. The shims
# only record. `yarn prod:docker` fails. The machine has the tunnel role and no
# marker, so the first deploy wants a tunnel restart. That deploy must reach
# the tunnel step and exit non-zero. The next deploy, with no --force, must
# run `yarn prod:docker` again and must not restart the tunnel again.
# Returns 0 when every part of the check passed.
deploy_failed_app() {
    local t="$1" rc=0 rc1=0 rc2=0
    scratch_release "$t" > /dev/null
    git -C "$t/machine" pull -q
    printf '#!/bin/sh\necho "yarn $*" >> "%s/calls"\n[ "$1" != prod:docker ]\n' "$t" > "$t/bin/yarn"
    chmod +x "$t/bin/yarn"
    mkdir -p "$t/roles"
    touch "$t/roles/webserver" "$t/roles/tunnel"
    PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" > "$t/out1" 2>&1 || rc1=$?
    PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" > "$t/out2" 2>&1 || rc2=$?
    [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] || rc=1
    grep -qE "restarting custom-cloudflared.service|custom-cloudflared.service is not installed" "$t/out1" || rc=1
    [ "$(grep -c "^yarn prod:docker" "$t/calls")" = 2 ] || rc=1
    grep -q "trying again" "$t/out2" || rc=1
    grep -q "not restarting custom-cloudflared.service" "$t/out2" || rc=1
    rm -rf "$t"
    return "$rc"
}

# REQ-DEPLOY-008: the deploy gives the last deployed commit to
# `yarn prod:docker` only when every app runs the code of that commit. The
# shims only record. Each case sets the marker and then reads the arguments of
# `yarn prod:docker`. "all" is the command with no argument.
# REQ-DEPLOY-009: each deploy trims the build cache. The docker shim fails that
# command, and the deploy must still exit 0.
# Returns 0 when every part of the check passed.
deploy_only_changed() {
    local t="$1" rc=0 new old boot
    new="$(scratch_release "$t")"
    git -C "$t/machine" pull -q
    old="$(git -C "$t/machine" rev-parse HEAD~1)"
    boot="$(cat /proc/sys/kernel/random/boot_id)"
    mkdir -p "$t/roles"
    printf '#!/bin/sh\necho "docker $*" >> "%s/calls"\ncase "$*" in\n  "builder prune"*) exit 1 ;;\n  "ps -a"*) cat "%s/ps" 2> /dev/null ;;\nesac\nexit 0\n' \
        "$t" "$t" > "$t/bin/docker"
    # The marker during `yarn prod:docker` is what a deploy leaves behind when
    # something stops it there.
    printf '#!/bin/sh\necho "yarn $*" >> "%s/calls"\n[ "$1" != prod:docker ] || cp "%s/marker" "%s/during" 2> /dev/null || true\n' \
        "$t" "$t" "$t" > "$t/bin/yarn"
    chmod +x "$t/bin/docker" "$t/bin/yarn"

    # expect <all|since> <case> [deploy.sh argument]
    expect() {
        local want="yarn prod:docker" got
        [ "$1" = all ] || want="yarn prod:docker --since $old"
        : > "$t/calls"
        PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
            DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" "${@:3}" > "$t/out" 2>&1 \
            || { echo "$2: the deploy failed"; rc=1; }
        got="$(grep '^yarn prod:docker' "$t/calls")"
        [ "$got" = "$want" ] || { echo "$2: '$got', not '$want'"; rc=1; }
        grep -q '^docker builder prune --force --max-used-space 20GB$' "$t/calls" \
            || { echo "$2: the build cache was not trimmed"; rc=1; }
        [ "$(cat "$t/marker")" = "$(printf '%s\n' "$new" "$boot" ok)" ] \
            || { echo "$2: the marker is wrong"; rc=1; }
    }

    expect all "no marker"
    printf '%s\n' "$old" "$boot" ok > "$t/marker"
    expect since "the checkout moved"
    [ "$(cat "$t/during")" = "$(printf '%s\n' "$old" "$boot" failed)" ] \
        || { echo "a deploy that stops early does not leave a failed marker"; rc=1; }
    cp "$t/during" "$t/marker"
    expect all "the last deploy failed or did not finish"
    printf '%s\n' "$old" "$boot" ok > "$t/marker"
    expect all "--force" --force
    printf '%s\n' "$old" a-previous-boot ok > "$t/marker"
    expect all "a reboot"
    printf '%s\n' 0123456789012345678901234567890123456789 "$boot" ok > "$t/marker"
    expect all "an old commit that is not in the repository"
    mkdir -p "$t/machine/apps/x"
    touch "$t/machine/apps/x/docker-compose.yml"
    echo "x|created|x|$t/machine/apps/x/docker-compose.yml" > "$t/ps"
    printf '%s\n' "$old" "$boot" ok > "$t/marker"
    expect all "the deploy removed a container that never started"
    rm -rf "$t"
    return "$rc"
}

# REQ-SERVER-022: a webserver with a missing secret file does not deploy. The
# list names one file that exists and one that does not. With the webserver
# role, the deploy must exit non-zero, name the missing file, not name the
# other file, and not run `yarn prod:docker`. Without the role, the deploy
# does not read the list and runs `yarn prod:docker`.
# Returns 0 when every part of the check passed.
deploy_missing_secret() {
    local t="$1" rc=0 rc1=0
    scratch_release "$t" > /dev/null
    git -C "$t/machine" pull -q
    mkdir -p "$t/roles" "$t/secrets"
    touch "$t/roles/webserver" "$t/secrets/present.env"
    printf '%s\n' "# a comment" "$t/secrets/present.env" "$t/secrets/absent.env" \
        > "$t/machine/$SECRETS_LIST_REL"
    PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" > "$t/out1" 2>&1 || rc1=$?
    [ "$rc1" -ne 0 ] || rc=1
    grep -q "secret file missing.*: $t/secrets/absent.env" "$t/out1" || rc=1
    ! grep -q "present.env" "$t/out1" || rc=1
    ! grep -q "^yarn prod:docker" "$t/calls" 2> /dev/null || rc=1
    [ ! -e "$t/marker" ] || rc=1
    rm "$t/roles/webserver"
    PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" > "$t/out2" 2>&1 || rc=1
    grep -q "^yarn prod:docker" "$t/calls" || rc=1
    rm -rf "$t"
    return "$rc"
}

# REQ-SERVER-019: under systemd, each line of the deploy has a priority
# prefix. The tool output is at debug. A failed tool repeats its last lines at
# error. The yarn shim prints one line of tool output for each command.
# `yarn prod:docker` prints a line with its own info prefix, as
# scripts/prod-docker-all.sh does. The machine has no tunnel role, so the
# deploy starts the LAN edge, and the docker shim fails that start: that is the
# forced failure, and it does not stop the deploy. LOG_PREFIX is empty,
# so scripts/log.sh makes the decision itself: stdout is a file, so it adds the
# prefixes. Returns 0 when every part of the check passed.
deploy_log_levels() {
    local t="$1" rc=0
    scratch_release "$t" > /dev/null
    git -C "$t/machine" pull -q
    printf '#!/bin/sh\necho "yarn $*" >> "%s/calls"\ncase "$*" in\n  prod:docker) echo "<6>[prod-docker-all] app started"; exit 0 ;;\nesac\necho "tool output of yarn $*"\n' \
        "$t" > "$t/bin/yarn"
    printf '#!/bin/sh\necho "docker $*" >> "%s/calls"\ncase "$*" in\n  *"--profile lan up"*) echo "tool output of the LAN edge"; exit 1 ;;\nesac\n' \
        "$t" > "$t/bin/docker"
    chmod +x "$t/bin/yarn" "$t/bin/docker"
    mkdir -p "$t/roles"
    touch "$t/roles/webserver"
    LOG_PREFIX='' PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
        DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" > "$t/out" 2>&1
    # Each line has a prefix.
    ! grep -qv '^<[0-7]>' "$t/out" || rc=1
    grep -qx '<7>tool output of yarn install --immutable' "$t/out" || rc=1
    # At info and above: the deploy's own lines, and the context of the failure.
    ! grep '^<[0-6]>.*tool output' "$t/out" \
        | grep -qvx '<3>\[deploy\]   | tool output of the LAN edge' || rc=1
    grep -qx '<3>\[deploy\]   | tool output of the LAN edge' "$t/out" || rc=1
    grep -qx '<6>\[prod-docker-all\] app started' "$t/out" || rc=1
    grep -qx '<6>\[deploy\] done' "$t/out" || rc=1
    rm -rf "$t"
    return "$rc"
}

# REQ-SERVER-019: the scripts of the deploy path run each tool that prints
# build or progress output in run_quiet, or send its output to /dev/null.
# `yarn prod:docker` is not on the list, because prod-docker-all.sh sets the
# level of its own lines. The awk joins the lines that end in a backslash, so
# a command on two lines is one line here. Prints each line that breaks the
# rule. Returns 0 when there is none.
deploy_loud_tools() {
    local f bad=0
    for f in "$@"; do
        [ -r "$f" ] || { echo "cannot read $f"; bad=1; continue; }
        awk '/\\$/ { sub(/\\$/, ""); buf = buf $0; next } { print buf $0; buf = "" }' "$f" \
            | grep -E '^[^#]*\b(docker[[:space:]]+(compose|build|pull|network[[:space:]]+create)|yarn[[:space:]]+(install|workspace|run|build)|git[[:space:]]+(fetch|checkout|pull|clone)|apt(-get)?|curl|wget)\b' \
            | grep -vE 'run_quiet|>[[:space:]]*/dev/null' \
            | sed "s|^|$f: |" \
            | grep . && bad=1
    done
    return "$bad"
}

if [ "$PHASE" = provisioned ]; then
    UD=/usr/local/lib/systemd/system
    check "custom-release-poll.timer enabled"   'systemctl is-enabled custom-release-poll.timer'
    # Active as well as enabled. setup-server-environment.sh does not start
    # the timer, because a start would deploy in the middle of provisioning.
    # So this is a claim about the reboot the harness performs.
    check "custom-release-poll.timer active"    'systemctl is-active custom-release-poll.timer'
    # Two minutes is the upper bound on deploy latency that REQ-DEPLOY-002
    # trades for needing no inbound port. Read from `systemctl cat`, so it is
    # the EFFECTIVE unit, drop-ins included.
    check "the timer polls every two minutes" \
        'systemctl cat custom-release-poll.timer | grep -qx "OnUnitActiveSec=2min"'
    check "custom-release-poll.service is timer-owned (static)" \
        '[ "$(systemctl is-enabled custom-release-poll.service 2>&1)" = static ]'
    # REQ-DEPLOY-002: one clock. The deploy has no [Install] and no timer of its own, so
    # the poller is the only thing that can start it and a deploy can never
    # race a checkout.
    check "custom-deploy.service is not on a timer" \
        "[ \"\$(systemctl is-enabled custom-deploy.service 2>&1)\" = static ] \
         && [ ! -e $UD/custom-deploy.timer ] \
         && ! grep -qsx 'Unit=custom-deploy.service' $UD/*.timer /etc/systemd/system/*.timer"
    check "the release poller triggers the deploy" \
        'systemctl show -p OnSuccess --value custom-release-poll.service | grep -qw custom-deploy.service'
    # REQ-DEPLOY-007. The host tools follow the checkout on every machine, so
    # the unit has no role condition, and it runs as the deploy user.
    check "the release poller triggers the host tools" \
        'systemctl show -p OnSuccess --value custom-release-poll.service | grep -qw custom-host-tools.service'
    check "custom-host-tools.service runs as $DEPLOY_USER, with no role condition" \
        "[ \"\$(systemctl show -p User --value custom-host-tools.service)\" = '$DEPLOY_USER' ] \
         && ! systemctl cat custom-host-tools.service | grep -q '/etc/seanorepo/roles'"
    # The poller's behaviour is proved below against a scratch repo, never
    # against this checkout. A single-branch or shallow clone passes all of
    # those checks but cannot see `release`, so nothing deploys. This check
    # needs no network.
    check "the checkout fetches every branch, with full history" \
        "git -C '$REPO_DIR' config --get-all remote.origin.fetch | grep -qxF '+refs/heads/*:refs/remotes/origin/*' \
         && [ \"\$(git -C '$REPO_DIR' rev-parse --is-shallow-repository)\" = false ]"
    # REQ-SERVER-014: roles. Unset means off, so the files present must be EXACTLY the
    # roles this machine was provisioned with - EXPECT_ROLES, which the VM harness
    # sets (default: none) and provision.sh derives from the machine env file.
    check "the deploy runs only on a machine with the webserver role" \
        'systemctl cat custom-deploy.service | grep -qx "ConditionPathExists=/etc/seanorepo/roles/webserver"'
    check "the tunnel runs only on a machine with the tunnel role" \
        'systemctl cat custom-cloudflared.service | grep -qx "ConditionPathExists=/etc/seanorepo/roles/tunnel"'
    # REQ-SERVER-016: the roles decide the edge. Caddy runs only on a webserver
    # without the tunnel role, and only once a deploy has a checkout with
    # infra/edge. The LAN names unit is enabled on the same machines.
    if [ -e /etc/seanorepo/roles/webserver ] && [ ! -e /etc/seanorepo/roles/tunnel ]; then
        check "the LAN edge follows the roles" \
            "[ ! -e '$REPO_DIR/infra/edge/docker-compose.yml' ] \
             || [ \"\$(docker inspect -f '{{.State.Running}}' edge-caddy 2>/dev/null)\" = true ]"
        check "the LAN names follow the roles" \
            'systemctl is-enabled custom-lan-names.service > /dev/null'
    else
        check "the LAN edge follows the roles" \
            '[ "$(docker inspect -f "{{.State.Running}}" edge-caddy 2>/dev/null)" != true ]'
        check "the LAN names follow the roles" \
            '! systemctl is-active custom-lan-names.service > /dev/null 2>&1 \
             && ! systemctl is-enabled custom-lan-names.service > /dev/null 2>&1'
    fi
    check "roles on this machine are exactly '${EXPECT_ROLES:-none}'" \
        '[ "$(ls /etc/seanorepo/roles 2>/dev/null | sort | tr "\n" " " | sed "s/ $//")" = "$(printf "%s" "${EXPECT_ROLES:-}" | tr " " "\n" | sort | tr "\n" " " | sed "s/ $//")" ]'
    check "the #307 serving flag is gone" '[ ! -e /etc/seanorepo/serving ]'
    # REQ-SERVER-021: the server secrets directory. root owns it, and only the
    # group of the deploy user reads it.
    check "/etc/seanorepo is root:$(id -gn "$DEPLOY_USER" 2>/dev/null), mode 750" \
        '[ "$(stat -c "%U:%G %a" /etc/seanorepo 2>/dev/null)" = "root:$(id -gn "$DEPLOY_USER") 750" ]'
    if [ ! -e /etc/seanorepo/roles/webserver ]; then
        # REQ-SERVER-014: with no role, a triggered deploy is
        # skipped by its condition and runs nothing.
        check "without the webserver role a triggered deploy runs nothing" \
            'sudo -n systemctl start custom-deploy.service > /dev/null 2>&1;
             [ "$(systemctl show -p ConditionResult --value custom-deploy.service)" = no ] \
             && [ "$(systemctl is-failed custom-deploy.service 2>&1)" != failed ] \
             && [ -z "$(docker ps -q 2>/dev/null)" ]'
    else
        sk "without the webserver role a triggered deploy runs nothing" "this machine has the webserver role"
    fi
    check "the pre-#307 poller units are gone" \
        "[ ! -e $UD/custom-deploy-poll.timer ] && [ ! -e $UD/custom-deploy-poll.service ]"

    # The four checks that read deploy.sh, under the one rule above. They run
    # together or they skip together: a machine that cannot have the file is not a
    # machine that fails one of these and skips three.
    if deploy_script_expected; then
        # Run as $DEPLOY_USER without sudo, like everything else here: the unit
        # runs as that account, and a deploy script only root can execute is a
        # timer that fails every two minutes. Reached only when the commit on disk
        # DOES track the file, so a failure here is a real one - the checkout has
        # lost a file it should have, or lost its mode bit.
        check "deploy.sh present and executable" '[ -x "$DEPLOY_SCRIPT" ]'

        # REQ-DEPLOY-003, as behaviour rather than as a grep for `flock`.
        #
        # A lock is taken and held, then deploy.sh is asked to run against it. It
        # must exit 0 - being asked while a deploy runs is the timer working, not a
        # failure - and must say why.
        #
        # REPO_DIR is pointed at an empty temporary directory ON PURPOSE. If the
        # locking ever stopped working, this check would otherwise start a real
        # deploy in the middle of an assertion run. With nowhere to deploy from,
        # the unlocked path instead dies at "not a git checkout" and the check goes
        # red - so the failure mode of the test is a red light, never a build.
        check "a second deploy exits cleanly while one holds the lock" \
            'lock=$(mktemp -u); empty=$(mktemp -d);
             flock -x "$lock" -c "sleep 20" & held=$!;
             sleep 2;
             out=$(DEPLOY_LOCK_FILE="$lock" REPO_DIR="$empty" "$DEPLOY_SCRIPT" 2>&1); rc=$?;
             kill "$held" 2>/dev/null; rmdir "$empty";
             [ "$rc" -eq 0 ] && printf "%s" "$out" | grep -q "another deploy holds"'

        # REQ-DEPLOY-006, asserted as an absence. This is the one requirement whose
        # violation looks like a tidy-up: somebody making checkouts deterministic
        # would reasonably reach for `git clean -fdx`, and that would delete
        # apps/cloudflared/credentials/, which is gitignored and exists only on
        # this host. Every site would go down with nothing in the repository to
        # explain it. The check reads the deployed script, so it catches the change
        # after it has shipped as well as before.
        #
        # The `[ -r ]` is load-bearing, not belt-and-braces. This check is an
        # inverted grep, and grep on a file that does not exist exits 2 - which `!`
        # turns into a pass. Under the one rule above, that is exactly the case
        # that must go red. So the check asserts that the file is readable, and
        # does not assume it.
        check "no git clean anywhere in the deploy path" \
            '[ -r "$DEPLOY_SCRIPT" ] \
             && ! grep -qE "^[^#]*\bgit[[:space:]]+clean\b" "$DEPLOY_SCRIPT"'
        # REQ-DEPLOY-006 asks for the comment as well as the absence, because an absence
        # with no explanation is what gets tidied away. No `[ -r ]` needed: this
        # grep is not inverted, so a missing file fails it already.
        check "deploy.sh says why there is no git clean" \
            'grep -q "REQ-DEPLOY-006" "$DEPLOY_SCRIPT"'
    else
        sk "deploy.sh present and executable"                      "$deploy_skip_reason"
        sk "a second deploy exits cleanly while one holds the lock" "$deploy_skip_reason"
        sk "no git clean anywhere in the deploy path"               "$deploy_skip_reason"
        sk "deploy.sh says why there is no git clean"               "$deploy_skip_reason"
    fi

    if [ "$release_poll_expected" = yes ]; then
        check "release-poll.sh present and executable" '[ -x "$RELEASE_POLL_SCRIPT" ]'
        check "no git clean in the release poller" \
            '[ -r "$RELEASE_POLL_SCRIPT" ] \
             && ! grep -qE "^[^#]*\bgit[[:space:]]+clean\b" "$RELEASE_POLL_SCRIPT"'
    else
        sk "release-poll.sh present and executable" "$release_poll_skip_reason"
        sk "no git clean in the release poller"     "$release_poll_skip_reason"
    fi

    # Behaviour, against a scratch origin and a scratch machine, with every
    # service command replaced by a shim that only records it. Nothing here can
    # touch this host's real checkout, containers or units.
    if [ -z "$behaviour_skip_reason" ]; then
        # The purpose of the split: a machine that does not serve keeps
        # tracking `release`, and tracking it changes nothing that runs.
        check "the release poller moves the checkout and touches no service" \
            't=$(mktemp -d); want=$(scratch_release "$t");
             PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" XDG_STATE_HOME="$t/state" \
                 "$RELEASE_POLL_UNDER_TEST" > /dev/null 2>&1; rc=$?;
             got=$(git -C "$t/machine" rev-parse HEAD); n=$(cat "$t/calls" 2>/dev/null | wc -l);
             rm -rf "$t";
             [ "$rc" = 0 ] && [ "$got" = "$want" ] && [ "$n" -eq 0 ]'
        check "a release poll leaves the checkout alone while a deploy holds the lock" \
            't=$(mktemp -d); scratch_release "$t" > /dev/null; before=$(git -C "$t/machine" rev-parse HEAD);
             flock -x "$t/lock" -c "sleep 20" & held=$!; sleep 2;
             REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" XDG_STATE_HOME="$t/state" \
                 "$RELEASE_POLL_UNDER_TEST" > /dev/null 2>&1; rc=$?;
             kill "$held" 2>/dev/null; after=$(git -C "$t/machine" rev-parse HEAD); rm -rf "$t";
             [ "$rc" = 0 ] && [ "$before" = "$after" ]'
        # REQ-DEPLOY-002/004: the deploy is `yarn prod:docker`, it runs when the
        # checkout differs from what was deployed, and not again until the
        # checkout moves or the host reboots.
        # REQ-SERVER-002: the apps publish on loopback on every machine. The
        # shims record PUBLISH_ADDR. ROLES_DIR points at a scratch directory.
        # REQ-SERVER-016: the roles decide the edge. Caddy starts, with port 80
        # on the LAN, only without the tunnel role, and stops with it.
        edge_run='t=$(mktemp -d); scratch_release "$t" > /dev/null; git -C "$t/machine" pull -q;
             for c in yarn docker; do
                 printf "#!/bin/sh\necho \"%s \$* PUBLISH_ADDR=\$PUBLISH_ADDR\" >> \"%s/calls\"\n" "$c" "$t" > "$t/bin/$c"; chmod +x "$t/bin/$c";
             done;
             mkdir -p "$t/roles"; touch "$t/roles/webserver" "$t/roles/tunnel";
             run() { PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" ROLES_DIR="$t/roles" \
                     DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" "$DEPLOY_UNDER_TEST" --force > /dev/null 2>&1; };
             run; cp "$t/calls" "$t/with-tunnel"; : > "$t/calls";
             rm "$t/roles/tunnel"; run; cp "$t/calls" "$t/without-tunnel";'
        check "the deploy publishes the apps on loopback, with or without the tunnel" \
            "$edge_run"'
             a=$(grep "^yarn prod:docker" "$t/with-tunnel" | tail -1); b=$(grep "^yarn prod:docker" "$t/without-tunnel" | tail -1);
             rm -rf "$t";
             [ "$a" = "yarn prod:docker PUBLISH_ADDR=127.0.0.1" ] && [ "$b" = "yarn prod:docker PUBLISH_ADDR=127.0.0.1" ]'
        check "the deploy starts the LAN edge without the tunnel and stops it with" \
            "$edge_run"'
             up=$(grep -c "^docker compose -f .*/infra/edge/docker-compose.yml --profile lan up .*PUBLISH_ADDR=0.0.0.0$" "$t/without-tunnel");
             down=$(grep -c "^docker compose -f .*/infra/edge/docker-compose.yml --profile lan down" "$t/with-tunnel");
             stray=$(grep -c "infra/edge/docker-compose.yml --profile lan up" "$t/with-tunnel");
             rm -rf "$t";
             [ "$up" = 1 ] && [ "$down" = 1 ] && [ "$stray" = 0 ]'
        check "the deploy runs once per checkout and again after a reboot" \
            't=$(mktemp -d); scratch_release "$t" > /dev/null; git -C "$t/machine" pull -q;
             run() { PATH="$t/bin:$PATH" REPO_DIR="$t/machine" DEPLOY_LOCK_FILE="$t/lock" \
                     DEPLOY_MARKER="$t/marker" XDG_STATE_HOME="$t/state" \
                     "$DEPLOY_UNDER_TEST" > /dev/null 2>&1; };
             count() { grep -c "^yarn prod:docker" "$t/calls" 2>/dev/null || true; };
             run; a=$(count); run; b=$(count);
             sed -i "2s/.*/a-previous-boot/" "$t/marker"; run; c=$(count);
             rm -rf "$t";
             [ "$a" = 1 ] && [ "$b" = 1 ] && [ "$c" = 2 ]'
        # REQ-SERVER-017 and REQ-SERVER-018: see deploy_renamed_app and deploy_failed_app above.
        check "the deploy removes the old container of a renamed app and starts the new one" \
            'deploy_renamed_app "$(mktemp -d)"'
        check "a failed app does not stop the tunnel step, and the deploy exits non-zero" \
            'deploy_failed_app "$(mktemp -d)"'
        # REQ-DEPLOY-008 and REQ-DEPLOY-009: see deploy_only_changed above.
        check "the deploy builds only the changed apps, or every app when it cannot be sure" \
            'deploy_only_changed "$(mktemp -d)"'
        check "the selection of the changed apps is correct" \
            'node --test "$(dirname "$DEPLOY_UNDER_TEST")/../../../../scripts/select-apps.test.mjs"'
        # REQ-SERVER-022: see deploy_missing_secret above.
        check "a webserver with a missing secret file stops before yarn prod:docker" \
            'deploy_missing_secret "$(mktemp -d)"'
        # REQ-SERVER-019: see deploy_log_levels and deploy_loud_tools above.
        # The root of the copy under test is four levels above deploy.sh.
        check "each deploy line has a level, tool output is at debug, and a failure shows its output at error" \
            'deploy_log_levels "$(mktemp -d)"'
        check "the deploy path runs build tools only in run_quiet" \
            'root="$(dirname "$DEPLOY_UNDER_TEST")/../../../..";
             deploy_loud_tools "$DEPLOY_UNDER_TEST" "$RELEASE_POLL_UNDER_TEST" "$root/scripts/prod-docker-all.sh" \
                 "$root"/apps/*/scripts/prod-docker.sh'
        check "yarn prod:docker runs every app after a failure, with the build output at debug" \
            'bash "$(dirname "$DEPLOY_UNDER_TEST")/../../../../scripts/prod-docker-all.test.sh"'
    else
        sk "the release poller moves the checkout and touches no service" "$behaviour_skip_reason"
        sk "a release poll leaves the checkout alone while a deploy holds the lock" "$behaviour_skip_reason"
        sk "the deploy runs once per checkout and again after a reboot" "$behaviour_skip_reason"
        sk "the deploy removes the old container of a renamed app and starts the new one" "$behaviour_skip_reason"
        sk "a failed app does not stop the tunnel step, and the deploy exits non-zero" "$behaviour_skip_reason"
        sk "the deploy builds only the changed apps, or every app when it cannot be sure" "$behaviour_skip_reason"
        sk "the selection of the changed apps is correct" "$behaviour_skip_reason"
        sk "a webserver with a missing secret file stops before yarn prod:docker" "$behaviour_skip_reason"
        sk "each deploy line has a level, tool output is at debug, and a failure shows its output at error" "$behaviour_skip_reason"
        sk "the deploy path runs build tools only in run_quiet" "$behaviour_skip_reason"
        sk "yarn prod:docker runs every app after a failure, with the build output at debug" "$behaviour_skip_reason"
        sk "the deploy publishes the apps on loopback, with or without the tunnel" "$behaviour_skip_reason"
        sk "the deploy starts the LAN edge without the tunnel and stops it with" "$behaviour_skip_reason"
    fi
else
    sk "custom-release-poll.timer enabled"  "setup-server-environment.sh installs it"
    sk "custom-release-poll.timer active"   "setup-server-environment.sh installs it"
    sk "the timer polls every two minutes" "setup-server-environment.sh installs it"
    sk "custom-release-poll.service is timer-owned (static)" "setup-server-environment.sh installs it"
    sk "custom-deploy.service is not on a timer" "setup-server-environment.sh installs it"
    sk "the release poller triggers the deploy" "setup-server-environment.sh installs it"
    sk "the release poller triggers the host tools" "setup-server-environment.sh installs it"
    sk "custom-host-tools.service runs as $DEPLOY_USER, with no role condition" "setup-server-environment.sh installs it"
    sk "the checkout fetches every branch, with full history" "setup-server-environment.sh repairs it"
    sk "the deploy runs only on a machine with the webserver role" "setup-server-environment.sh installs it"
    sk "the tunnel runs only on a machine with the tunnel role" "setup-server-environment.sh installs it"
    sk "the LAN edge follows the roles" "setup-server-environment.sh writes the roles"
    sk "the LAN names follow the roles" "setup-server-environment.sh installs it"
    sk "roles on this machine are exactly '${EXPECT_ROLES:-none}'" "setup-server-environment.sh writes them"
    sk "the #307 serving flag is gone" "setup-server-environment.sh removes it"
    sk "/etc/seanorepo is root:$(id -gn "$DEPLOY_USER" 2>/dev/null), mode 750" "setup-server-environment.sh creates it"
    sk "without the webserver role a triggered deploy runs nothing" "setup-server-environment.sh installs it"
    sk "the deploy publishes the apps on loopback, with or without the tunnel" "setup-developer-environment.sh clones the checkout"
    sk "the deploy starts the LAN edge without the tunnel and stops it with" "setup-developer-environment.sh clones the checkout"
    sk "the pre-#307 poller units are gone" "setup-server-environment.sh removes them"
    sk "deploy.sh present and executable"  "setup-developer-environment.sh clones the checkout"
    sk "a second deploy exits cleanly while one holds the lock" "setup-developer-environment.sh clones the checkout"
    sk "no git clean anywhere in the deploy path" "setup-developer-environment.sh clones the checkout"
    sk "deploy.sh says why there is no git clean" "setup-developer-environment.sh clones the checkout"
    sk "release-poll.sh present and executable" "setup-developer-environment.sh clones the checkout"
    sk "no git clean in the release poller" "setup-developer-environment.sh clones the checkout"
    sk "the release poller moves the checkout and touches no service" "setup-developer-environment.sh clones the checkout"
    sk "a release poll leaves the checkout alone while a deploy holds the lock" "setup-developer-environment.sh clones the checkout"
    sk "the deploy runs once per checkout and again after a reboot" "setup-developer-environment.sh clones the checkout"
    sk "the deploy removes the old container of a renamed app and starts the new one" "setup-developer-environment.sh clones the checkout"
    sk "a failed app does not stop the tunnel step, and the deploy exits non-zero" "setup-developer-environment.sh clones the checkout"
    sk "the deploy builds only the changed apps, or every app when it cannot be sure" "setup-developer-environment.sh clones the checkout"
    sk "the selection of the changed apps is correct" "setup-developer-environment.sh clones the checkout"
    sk "a webserver with a missing secret file stops before yarn prod:docker" "setup-developer-environment.sh clones the checkout"
fi

# REQ-SERVER-020 - after a restart of the Docker daemon, each app runs again.
#
# The daemon stops each container with status 0, and then starts again only
# the containers with `unless-stopped` or `always`. So each production service
# (the profiles prod and demo) must have one of the two. The LAN edge (the
# profile lan) has the same rule. `docker compose config` resolves the anchors
# and the merges, so the check reads the policy that compose gives to the
# container. --no-env-resolution: an env file that is only on the server
# (/etc/seanorepo) must not stop the check. EDGE_HOST: the edge compose file
# stops when it has no value, and the policy does not use it.
#
# Prints each service that breaks the rule, as "file: service (policy)", and
# each file that compose cannot read. Returns 0 when there is none. An empty
# compose file has no service.
compose_restart_faults() {
    local f json bad=0
    for f in "$@"; do
        [ -s "$f" ] || continue
        if ! json="$(EDGE_HOST=assert docker compose -f "$f" --profile prod --profile demo --profile lan config --no-env-resolution --format json 2> /dev/null)"; then
            echo "$f: docker compose cannot read it"
            bad=1
            continue
        fi
        printf '%s' "$json" | node -e '
                let s = "";
                process.stdin.on("data", (d) => (s += d)).on("end", () => {
                    let bad = 0;
                    for (const [name, svc] of Object.entries(JSON.parse(s).services ?? {})) {
                        const r = svc.restart ?? "none";
                        if (r !== "unless-stopped" && r !== "always") {
                            console.log(`${process.argv[1]}: ${name} (${r})`);
                            bad = 1;
                        }
                    }
                    process.exit(bad);
                });' "$f" \
            || bad=1
    done
    return "$bad"
}

echo
echo "== restart policies (REQ-SERVER-020) =="
if [ "$PHASE" = provisioned ]; then
    # The check itself, against compose files that break the rule in each
    # way. A dev service has no policy, and the check must not report it.
    check "the restart check finds a production service with no policy or with on-failure" \
        't=$(mktemp -d); trap "rm -rf $t" EXIT;
         printf "%s\n" "services:" \
             "  good: {image: busybox, profiles: [prod], restart: unless-stopped}" \
             "  none: {image: busybox, profiles: [prod]}" \
             "  quits: {image: busybox, profiles: [demo], restart: on-failure}" \
             "  edge: {image: busybox, profiles: [lan], restart: \"no\"}" \
             "  dev: {image: busybox, profiles: [dev]}" > "$t/docker-compose.yml";
         out=$(compose_restart_faults "$t/docker-compose.yml") && exit 1;
         [ "$(printf "%s\n" "$out" | sed "s|^$t/docker-compose.yml: ||" | sort | tr "\n" " ")" = "edge (no) none (none) quits (on-failure) " ]'

    # The compose files of the commit under test: the apps and the LAN edge.
    # The VM harness copies them beside the deploy scripts. On metal, the
    # checkout's own files.
    restart_root=
    if [ -n "${UNDER_TEST_DIR:-}" ] && [ -d "$UNDER_TEST_DIR/../../../../apps" ]; then
        restart_root="$(cd "$UNDER_TEST_DIR/../../../.." && pwd)"
    elif [ -d "$REPO_DIR/apps" ]; then
        restart_root="$REPO_DIR"
    fi
    if [ -n "$restart_root" ]; then
        restart_rc=0
        restart_faults="$(compose_restart_faults "$restart_root"/apps/*/docker-compose.yml \
            "$restart_root/infra/edge/docker-compose.yml")" || restart_rc=1
        [ -n "$restart_faults" ] && printf '%s\n' "$restart_faults" | sed 's/^/  /'
        # A missing edge file is a fault: compose_restart_faults skips it.
        check "each production service of the apps and the LAN edge has restart unless-stopped or always" \
            '[ "$restart_rc" = 0 ] && [ -s "$restart_root/infra/edge/docker-compose.yml" ]'
    else
        sk "each production service of the apps and the LAN edge has restart unless-stopped or always" \
            "no apps directory at $REPO_DIR or under UNDER_TEST_DIR"
    fi
else
    sk "the restart check finds a production service with no policy or with on-failure" \
        "setup-developer-environment.sh installs docker"
    sk "each production service of the apps and the LAN edge has restart unless-stopped or always" \
        "setup-developer-environment.sh clones the checkout"
fi

# REQ-DEPLOY-005 - the security boundary, asserted as a boundary.
#
# "A file exists" is not the claim. The claim is that this drop-in authorises
# ONE command, so the deploy never needs general root, and every check below
# exists because of a specific way that could stop being true: a second line, a
# wildcard, ALL in the command position, a comma-separated list, a different
# runas target, or a mode sudo will not read.
#
# Read with `sudo -n`: /etc/sudoers.d is 0750 root:root and the file is 0440,
# so an unprivileged stat cannot tell "absent" from "unreadable".
#
# What this does NOT prove, stated plainly: the machine also carries
# /etc/sudoers.d/90-$DEPLOY_USER from the installer, granting NOPASSWD:ALL
# (see write_overrides in scripts/lib.sh), so $DEPLOY_USER has general root
# regardless of what this file says. `sudo -l` would therefore pass no matter
# how broad this drop-in became, which is exactly why these checks read the
# file itself. The narrow grant is what lets REQ-SERVER-008 tighten the blanket
# one later without breaking the deploy.
echo
echo "== deploy sudoers boundary (REQ-DEPLOY-005) =="
SUDOERS_DEST=/etc/sudoers.d/seanorepo-deploy
if [ "$PHASE" = provisioned ]; then
    check "sudoers drop-in present"   "sudo -n test -f '$SUDOERS_DEST'"
    # 0440 root:root. sudo ignores a drop-in with any other mode, so a wrong
    # mode is a grant that silently is not there - and the deploy would then
    # fail to restart the tunnel with no clue as to why.
    check "sudoers drop-in is mode 440" \
        "[ \"\$(sudo -n stat -c %a '$SUDOERS_DEST' 2>/dev/null)\" = 440 ]"
    check "sudoers drop-in is owned by root:root" \
        "[ \"\$(sudo -n stat -c '%U:%G' '$SUDOERS_DEST' 2>/dev/null)\" = root:root ]"
    check "sudoers drop-in parses" "sudo -n visudo -cf '$SUDOERS_DEST'"
    # Exactly one rule: the tunnel. Comments and blank lines grant nothing. An
    # extra rule grants something, and a check that read only the first line
    # would miss it. The count is not the boundary. The boundary is "every rule
    # restarts one named unit", and the next check enforces that on each line.
    # The fixed count stops a second rule from arriving unnoticed.
    check "sudoers drop-in has exactly one rule" \
        "[ \"\$(sudo -n grep -cvE '^[[:space:]]*(#.*)?\$' '$SUDOERS_DEST')\" -eq 1 ]"
    # The rule, whole, against a pattern that admits exactly one systemctl
    # restart of one unit. Anchored at both ends, so nothing can be appended.
    # No comma (a command list), no wildcard, no ALL in the command position,
    # no shell metacharacter - every one of those is a way to turn "restart the
    # tunnel" into "run anything".
    # EVERY rule, not just one: grep -c counts matching lines, so comparing it
    # to the rule count proves no line escapes the pattern. A single -q grep
    # would pass while a second, laxer rule sat underneath it.
    check "every rule is a single systemctl restart of a single unit" \
        "[ \"\$(sudo -n grep -cE '^${DEPLOY_USER} ALL=\\(root\\) NOPASSWD: /usr/bin/systemctl restart [A-Za-z0-9@:._-]+\\.service\$' '$SUDOERS_DEST')\" \
          = \"\$(sudo -n grep -cvE '^[[:space:]]*(#.*)?\$' '$SUDOERS_DEST')\" ]"
    # Belt and braces, and each of these has a distinct way of getting in.
    check "sudoers drop-in grants no wildcard" "! sudo -n grep -q '[*]' '$SUDOERS_DEST'"
    check "sudoers drop-in grants no command list" \
        "! sudo -n grep -qE 'NOPASSWD:.*,' '$SUDOERS_DEST'"
    check "sudoers drop-in does not grant ALL as a command" \
        "! sudo -n grep -qE 'NOPASSWD:[[:space:]]*ALL' '$SUDOERS_DEST'"

    # The divergence this check is for. deploy.sh names the unit it restarts,
    # and the drop-in names the unit sudo permits. If a rename of the tunnel
    # unit changes only one of the two, the deploy fails at the exact moment it
    # matters (an ingress change) and passes every other day of the year.
    #
    # The unit list comes from the DEPLOYED deploy.sh, not from a list written
    # here. The checkout tracks `release` (REQ-DEPLOY-001), and the sudoers
    # rules come from the provisioner, so the two can legitimately be a release
    # apart. A deploy.sh that restarts only the tunnel needs only the tunnel
    # permitted. A hardcoded unit list fails on any machine whose checkout is
    # older than the provisioner, and during a rollout that is every machine.
    #
    # In the VM harness, the deploy.sh of the commit under test (the same rule
    # as the behaviour checks). The guest clones `release`, and the payload
    # comes from the commit under test. A commit that removes a unit from both
    # deploy.sh and the drop-in would otherwise fail here until the release.
    # On metal, DEPLOY_UNDER_TEST is the checkout's deploy.sh.
    #
    # Gated on the same rule as the deploy-poller section, and not on the
    # file being there. `sed` on an absent file yields nothing, so `want` is
    # empty and the check goes red, which is right when the commit on disk says
    # the file should exist and wrong when it says it cannot.
    if deploy_script_expected; then
        check "every unit deploy.sh restarts is a unit sudo permits" \
            'units=$(sed -n "s/^[A-Z_]*UNIT=\"\\([^\"]*\\.service\\)\".*/\\1/p" "${DEPLOY_UNDER_TEST:-$DEPLOY_SCRIPT}");
             [ -n "$units" ] || exit 1;
             for want in $units; do
                 sudo -n grep -qF "/usr/bin/systemctl restart $want" "$SUDOERS_DEST" || exit 1;
             done; true'
    else
        sk "every unit deploy.sh restarts is a unit sudo permits" "$deploy_skip_reason"
    fi
else
    sk "sudoers drop-in present"        "setup-server-environment.sh installs it"
    sk "sudoers drop-in is mode 440"    "setup-server-environment.sh installs it"
    sk "sudoers drop-in is owned by root:root" "setup-server-environment.sh installs it"
    sk "sudoers drop-in parses"         "setup-server-environment.sh installs it"
    sk "sudoers drop-in has exactly one rule" "setup-server-environment.sh installs it"
    sk "every rule is a single systemctl restart of a single unit" "setup-server-environment.sh installs it"
    sk "sudoers drop-in grants no wildcard"     "setup-server-environment.sh installs it"
    sk "sudoers drop-in grants no command list" "setup-server-environment.sh installs it"
    sk "sudoers drop-in does not grant ALL as a command" "setup-server-environment.sh installs it"
    sk "every unit deploy.sh restarts is a unit sudo permits" "setup-server-environment.sh installs it"
fi

# REQ-NETWORK-001 / REQ-NETWORK-002 - the tunnel.
#
# What a VM run can and cannot prove, stated once here rather than implied by
# each check: there are no Cloudflare credentials in any VM and there never
# will be, so nothing below proves a tunnel connects, authenticates or routes a
# request. What it proves is that the machine is provisioned to run one, that the
# binary is a package rather than a hand-dropped file, that nothing else is
# driving the same tunnel, and - the one behavioural check here - that the
# absence of credentials produces a refusal rather than a restart loop.
echo
echo "== cloudflare tunnel (REQ-NETWORK-001) =="
CLOUDFLARED_DIR="$REPO_DIR/apps/cloudflared"
CLOUDFLARED_CONFIG="$CLOUDFLARED_DIR/config.yml"
CLOUDFLARED_CREDS_DIR="$CLOUDFLARED_DIR/credentials"
CLOUDFLARED_UNIT=custom-cloudflared.service
if [ "$PHASE" = provisioned ]; then
    check "cloudflared installed" \
        'dpkg-query -W -f="\${Status}" cloudflared 2>/dev/null | grep -q "^install ok installed"'
    check "cloudflare apt keyring present" '[ -s /usr/share/keyrings/cloudflare-main.gpg ]'
    # Same idempotency claim as the docker source above, and the same way to
    # get it wrong: an append rather than a whole-file compare.
    check "exactly one cloudflared apt source" \
        '[ "$(grep -rhsE "^deb .*pkg\.cloudflare\.com" /etc/apt/sources.list /etc/apt/sources.list.d/ | wc -l)" -eq 1 ]'

    # A binary fetched with curl into /usr/local/bin is invisible to dpkg, and
    # no update path reaches it. Asking dpkg who owns the binary is the
    # difference between "a cloudflared exists" and "cloudflared is a package".
    check "cloudflared is dpkg-owned, not a manual binary drop" \
        'dpkg -S /usr/bin/cloudflared 2>/dev/null | grep -q "^cloudflared:"'
    # The subtle half, and the reason this check is not simply "nothing in
    # /usr/local/bin": the package's own postinst CREATES
    # /usr/local/bin/cloudflared as a symlink to /usr/bin/cloudflared, so the
    # path being occupied is normal. A REGULAR FILE there is the fault: a
    # hand-installed binary that shadows the packaged one, because
    # /usr/local/bin precedes /usr/bin on PATH. An absent path passes. A path
    # that is not a symlink fails.
    check "/usr/local/bin/cloudflared is the package symlink, not a binary" \
        '[ ! -e /usr/local/bin/cloudflared ] \
         || { [ -L /usr/local/bin/cloudflared ] \
              && [ "$(readlink -f /usr/local/bin/cloudflared)" = /usr/bin/cloudflared ]; }'

    check "$CLOUDFLARED_UNIT installed in /usr/local/lib/systemd/system" \
        "[ -f /usr/local/lib/systemd/system/$CLOUDFLARED_UNIT ]"
    # REQ-NETWORK-002: the config path points into the checkout. Read from `systemctl cat`, so it is the EFFECTIVE unit rather
    # than the file - a drop-in overriding ExecStart would show up here.
    check "the tunnel reads config.yml from the checkout" \
        "systemctl cat $CLOUDFLARED_UNIT 2>/dev/null | grep -qF -- '--config $CLOUDFLARED_CONFIG'"
    # Load-bearing and easy to delete as noise. config.yml's credentials-file
    # is a RELATIVE path, which cloudflared resolves against the working
    # directory. Without this the daemon starts and then cannot find its
    # credentials.
    check "the tunnel runs in the checkout's cloudflared directory" \
        "systemctl cat $CLOUDFLARED_UNIT 2>/dev/null | grep -qx 'WorkingDirectory=$CLOUDFLARED_DIR'"
    # cloudflared's self-update once failed silently for sixteen months.
    # REQ-SERVER-006 upgrades the package instead.
    check "the tunnel does not self-update" \
        "systemctl cat $CLOUDFLARED_UNIT 2>/dev/null | grep -q -- '--no-autoupdate'"

    # Two daemons for one tunnel. `cloudflared service install` writes a
    # cloudflared.service and is the documented way to set this up, so a
    # repair session might use it. cloudflared-custom.service is the unit name
    # from an archived generation. If either is enabled with ours, the two
    # processes share the requests, and a restart of "the tunnel" fixes half
    # of them.
    check "no other cloudflared unit is enabled" \
        'for u in cloudflared.service cloudflared-custom.service; do
             if systemctl is-enabled "$u" 2>/dev/null | grep -qx enabled; then exit 1; fi
         done; true'

    # The path is defined and private. The credentials are a bearer
    # token for every hostname this machine serves, so group or world read is a
    # finding, not a detail.
    if [ -d "$CLOUDFLARED_DIR" ]; then
        check "credentials directory exists" '[ -d "$CLOUDFLARED_CREDS_DIR" ]'
        check "credentials directory is mode 700" \
            '[ "$(stat -c %a "$CLOUDFLARED_CREDS_DIR" 2>/dev/null)" = 700 ]'
        check "credentials directory belongs to $DEPLOY_USER" \
            '[ "$(stat -c %U "$CLOUDFLARED_CREDS_DIR" 2>/dev/null)" = "$DEPLOY_USER" ]'
    else
        sk "credentials directory exists" "no $CLOUDFLARED_DIR in the checkout"
        sk "credentials directory is mode 700" "no $CLOUDFLARED_DIR in the checkout"
        sk "credentials directory belongs to $DEPLOY_USER" "no $CLOUDFLARED_DIR in the checkout"
    fi

    # Three states. The unit must be enabled only with the tunnel role AND the
    # credentials. Credentials without the role are a normal state: the
    # runbook's move of the tunnel from one machine to another copies the
    # credentials before it gives the new machine the role. The last branch,
    # no credentials, is the state of every VM run and of a new machine.
    #
    # No branch is a skip. "No credentials" is not a reason to assert
    # nothing. It is a reason to assert the refusal.
    tunnel_creds=no
    if [ -f "$CLOUDFLARED_CONFIG" ] && [ -n "$(ls -A "$CLOUDFLARED_CREDS_DIR" 2> /dev/null)" ]; then
        tunnel_creds=yes
    fi
    if [ "$tunnel_creds" = yes ] && [ -e /etc/seanorepo/roles/tunnel ]; then
        check "$CLOUDFLARED_UNIT enabled (credentials are present)" \
            "systemctl is-enabled $CLOUDFLARED_UNIT"
    elif [ "$tunnel_creds" = yes ]; then
        check "the tunnel is NOT enabled without the tunnel role" \
            '[ "$(systemctl is-enabled "$CLOUDFLARED_UNIT" 2>&1)" != enabled ]'
    else
        check "the tunnel is NOT enabled while credentials are absent" \
            '[ "$(systemctl is-enabled "$CLOUDFLARED_UNIT" 2>&1)" != enabled ]'
        # The behavioural half, and the main point: a unit that restarts
        # forever against missing credentials floods the journal and buries the
        # real problem. REQ-SERVER-007 caps the journal, and the flood buries
        # the problem all the same.
        #
        # Asking it to start is safe precisely because the credentials are
        # absent - there is no tunnel to disturb. A unit whose conditions are
        # unmet is SKIPPED: the start job succeeds, the unit stays inactive and
        # is never marked failed, so Restart= is never reached. A unit that
        # tried and failed would be `failed` or stuck `activating`, and both
        # are caught here.
        check "starting it without credentials refuses rather than looping" \
            'sudo -n systemctl start "$CLOUDFLARED_UNIT" > /dev/null 2>&1;
             sleep 2;
             [ "$(systemctl is-active "$CLOUDFLARED_UNIT" 2>&1)" = inactive ] \
             && [ "$(systemctl is-failed "$CLOUDFLARED_UNIT" 2>&1)" != failed ]'
    fi

    # The third corner of the triangle. The sudoers section above proves
    # deploy.sh and the sudoers drop-in name the same unit. This proves the
    # unit that actually exists is that same one. Without it all three could
    # agree on a name that nothing installed.
    # Same rule as the other two sections.
    if deploy_script_expected; then
        check "the unit deploy.sh restarts is the unit that is installed" \
            'want=$(sed -n "s/^CLOUDFLARED_UNIT=\"\([^\"]*\)\".*/\1/p" "$DEPLOY_SCRIPT" | head -1);
             [ -n "$want" ] && [ -f "/usr/local/lib/systemd/system/$want" ]'
    else
        sk "the unit deploy.sh restarts is the unit that is installed" "$deploy_skip_reason"
    fi
else
    sk "cloudflared installed"                  "setup-server-environment.sh installs it"
    sk "cloudflare apt keyring present"         "setup-server-environment.sh fetches it"
    sk "exactly one cloudflared apt source"     "setup-server-environment.sh writes it"
    sk "cloudflared is dpkg-owned, not a manual binary drop" "setup-server-environment.sh installs it"
    sk "/usr/local/bin/cloudflared is the package symlink, not a binary" "setup-server-environment.sh installs it"
    sk "$CLOUDFLARED_UNIT installed in /usr/local/lib/systemd/system" "setup-server-environment.sh writes it"
    sk "the tunnel reads config.yml from the checkout" "setup-server-environment.sh writes the unit"
    sk "the tunnel runs in the checkout's cloudflared directory" "setup-server-environment.sh writes the unit"
    sk "the tunnel does not self-update"        "setup-server-environment.sh writes the unit"
    sk "no other cloudflared unit is enabled"   "setup-server-environment.sh disables them"
    sk "credentials directory exists"           "setup-server-environment.sh creates it"
    sk "credentials directory is mode 700"      "setup-server-environment.sh creates it"
    sk "credentials directory belongs to $DEPLOY_USER" "setup-server-environment.sh creates it"
    # Both names, because which of the two runs depends on whether the machine has
    # credentials and a reader of a firstboot log should be able to find either.
    sk "$CLOUDFLARED_UNIT enabled (credentials are present)" "setup-server-environment.sh decides this"
    sk "the tunnel is NOT enabled without the tunnel role" "setup-server-environment.sh decides this"
    sk "the tunnel is NOT enabled while credentials are absent" "setup-server-environment.sh decides this"
    sk "starting it without credentials refuses rather than looping" "setup-server-environment.sh writes the unit"
    sk "the unit deploy.sh restarts is the unit that is installed" "setup-server-environment.sh writes the unit"
fi

echo
# REQ-NETWORK-005 - SSH from outside the LAN goes through the tailnet
# (REQ-NETWORK-006). ngrok and tcp-getter are retired. A machine that an
# earlier provisioning run gave them must not keep them: a forgotten ngrok
# agent is a second, public way in to sshd.
echo "== ngrok and tcp-getter are gone (REQ-NETWORK-005) =="
NGROK_CONFIG_DIR="$(getent passwd "$DEPLOY_USER" | cut -d: -f6)/.config/ngrok"
if [ "$PHASE" = provisioned ]; then
    check "ngrok is not installed" \
        '! dpkg-query -W -f="\${Status}" ngrok 2>/dev/null | grep -q "^install ok installed"'
    check "no ngrok apt source" \
        '[ -z "$(grep -rls "ngrok-agent.s3.amazonaws.com" /etc/apt/sources.list /etc/apt/sources.list.d/)" ]'
    check "no ngrok or tcp-getter unit" \
        'for u in custom-ngrok.service custom-tcp-getter.service ngrok.service ngrok-custom.service tcp-getter-custom.service; do
             if systemctl cat -- "$u" > /dev/null 2>&1; then exit 1; fi
         done; true'
    check "no ngrok authtoken or config" "! sudo -n test -e '$NGROK_CONFIG_DIR'"
    check "nothing listens on 4040 or 4120" \
        '! ss -ltn 2>/dev/null | grep -qE ":(4040|4120) "'
    # Asked of sshd, and not of a file (the logind_handler rule).
    check "sshd exempts no loopback address from per-source penalties" \
        'case "$(sshd_effective PerSourcePenaltyExemptList)" in *127.0.0.1* | *::1*) exit 1 ;; esac; true'
    # A checkout of an older release still tracks the workspace. Then it is
    # the release's, not a leftover.
    if [ -n "$(git -C "$REPO_DIR" ls-files -- apps/tcp-getter 2> /dev/null)" ]; then
        sk "no leftover apps/tcp-getter in the checkout" "the checkout's release still has the workspace"
    else
        check "no leftover apps/tcp-getter in the checkout" "[ ! -e '$REPO_DIR/apps/tcp-getter' ]"
    fi
else
    sk "ngrok is not installed"                      "setup-server-environment.sh removes it"
    sk "no ngrok apt source"                         "setup-server-environment.sh removes it"
    sk "no ngrok or tcp-getter unit"                 "setup-server-environment.sh removes them"
    sk "no ngrok authtoken or config"                "setup-server-environment.sh removes it"
    sk "nothing listens on 4040 or 4120"             "setup-server-environment.sh removes ngrok and tcp-getter"
    sk "sshd exempts no loopback address from per-source penalties" "setup-server-environment.sh removes the drop-in"
    sk "no leftover apps/tcp-getter in the checkout" "setup-server-environment.sh removes it"
fi

# REQ-NETWORK-006 - the VPN (Tailscale, as a subnet router for the LAN).
#
# What this section proves: with the role, tailscale comes from Tailscale's
# apt source, tailscaled runs, IPv4 forwarding is on, and the machine is on
# the tailnet and routes the LAN subnet of its uplink. Without the role, none
# of it exists.
#
# What it cannot prove: a client that connects from outside the LAN. That is a
# demonstration on the real machine. A VM is never logged in to the tailnet,
# so the three login checks fail there by design: the role is not complete
# until the owner approves the machine.
echo
echo "== vpn: tailscale (REQ-NETWORK-006) =="
TS_UNIT=tailscaled.service
# The LAN subnet of the uplink that holds the IPv4 default route. The same
# rule as setup-server-environment.sh.
ts_lan() {
    dev="$(ip -4 route get 1.1.1.1 2> /dev/null | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')"
    ip -4 -o route show dev "${dev:-none}" scope link 2> /dev/null | awk '$1 ~ /\// { print $1; exit }'
}
if [ "$PHASE" = provisioned ] && [ -e /etc/seanorepo/roles/vpn ]; then
    check "tailscale installed" \
        'dpkg-query -W -f="\${Status}" tailscale 2>/dev/null | grep -q "^install ok installed"'
    check "exactly one tailscale apt source" \
        '[ "$(grep -rl "pkgs.tailscale.com" /etc/apt/sources.list.d/ 2>/dev/null | wc -l)" -eq 1 ]'
    check "$TS_UNIT enabled" "systemctl is-enabled $TS_UNIT"
    check "$TS_UNIT active" "systemctl is-active $TS_UNIT"
    # Read /proc: assert.sh runs as the deploy user, and sysctl is in /usr/sbin,
    # which is not on that user's PATH.
    check "IPv4 forwarding is on" '[ "$(cat /proc/sys/net/ipv4/ip_forward)" = 1 ]'
    # IPv6 forwarding stops the uplinks from accepting router advertisements,
    # and they get their IPv6 addresses by SLAAC.
    check "IPv6 forwarding stays off" '[ "$(cat /proc/sys/net/ipv6/conf/all/forwarding)" = 0 ]'
    check "this machine is on the tailnet" \
        'sudo -n tailscale status --json --peers=false 2>/dev/null | grep -q "\"BackendState\": *\"Running\""'
    # Advertised is this machine's setting. Primary means the owner approved
    # the route in the admin console and the tailnet uses it.
    check "it advertises the LAN subnet $(ts_lan)" \
        'lan="$(ts_lan)"; [ -n "$lan" ] && sudo -n tailscale debug prefs 2>/dev/null | tr -d " \n" | grep -q "\"AdvertiseRoutes\":\[[^]]*\"$lan\""'
    check "the tailnet routes the LAN subnet through it (route approved)" \
        'lan="$(ts_lan)"; [ -n "$lan" ] && sudo -n tailscale status --json --peers=false 2>/dev/null | tr -d " \n" | grep -q "\"PrimaryRoutes\":\[[^]]*\"$lan\""'
elif [ "$PHASE" = provisioned ]; then
    check "tailscale absent without the VPN role" \
        '! dpkg-query -W -f="\${Status}" tailscale 2>/dev/null | grep -q "^install ok installed"'
    check "no tailscale apt source without the VPN role" \
        '[ -z "$(grep -rl "pkgs.tailscale.com" /etc/apt/sources.list.d/ 2>/dev/null)" ]'
    check "no forwarding setting without the VPN role" \
        '[ ! -e /etc/sysctl.d/90-seanorepo-vpn.conf ]'
else
    sk "the VPN role decides tailscale and forwarding" "setup-server-environment.sh sets the roles"
fi

# REQ-SERVER-010 - the deploy user's shell.
echo
echo "== interactive shell (REQ-SERVER-010) =="
if [ "$PHASE" = provisioned ]; then
    check "deploy user shell is zsh" \
        '[ "$(getent passwd "$DEPLOY_USER" | cut -d: -f7)" = "$(command -v zsh)" ]'
    check "oh-my-zsh and both plugins present" \
        'h=$(getent passwd "$DEPLOY_USER" | cut -d: -f6);
         sudo -n test -f "$h/.oh-my-zsh/oh-my-zsh.sh" \
         && sudo -n test -d "$h/.oh-my-zsh/custom/plugins/zsh-autosuggestions" \
         && sudo -n test -d "$h/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting"'
    # The VM harness hashes .zshrc either side of a second postinstall run and
    # leaves both lines here. On metal there is no second run, so no file.
    if [ -r /var/tmp/debbie-rerun ]; then
        check "shell config is idempotent" \
            '[ "$(wc -l < /var/tmp/debbie-rerun)" -eq 2 ] \
             && [ "$(sed -n 1p /var/tmp/debbie-rerun)" = "$(sed -n 2p /var/tmp/debbie-rerun)" ]'
    else
        sk "shell config is idempotent" "no second provisioning run on this host (the VM harness does one)"
    fi
    check "zsh starts cleanly with that config" \
        "sudo -n -u '$DEPLOY_USER' -i zsh -ic exit 2>&1 | grep -qiE 'error|not found|no such' && exit 1; true"
else
    sk "deploy user shell is zsh"            "setup-developer-environment.sh sets it"
    sk "oh-my-zsh and both plugins present"  "setup-developer-environment.sh installs them"
    sk "shell config is idempotent"          "setup-developer-environment.sh writes it"
    sk "zsh starts cleanly with that config" "setup-developer-environment.sh writes it"
fi

echo
echo "== authorized_keys (REQ-SERVER-008) =="
AUTH_KEYS="/home/$DEPLOY_USER/.ssh/authorized_keys"
if [ "$PHASE" = provisioned ]; then
    # With PasswordAuthentication no, this file is the only gate on the machine.
    # Every check here is a way to be locked out of production.
    check "authorized_keys exists and is not empty" "sudo -n test -s '$AUTH_KEYS'"
    check "authorized_keys is mode 600, owned by $DEPLOY_USER" \
        "[ \"\$(sudo -n stat -c '%a %U' '$AUTH_KEYS' 2>/dev/null)\" = '600 $DEPLOY_USER' ]"
    check "authorized_keys holds at least one usable key" \
        "[ \"\$(sudo -n grep -cE '^(ssh-(rsa|ed25519|dss)|ecdsa-sha2-|sk-)' '$AUTH_KEYS' 2>/dev/null)\" -ge 1 ]"
    check ".ssh is mode 700, owned by $DEPLOY_USER" \
        "[ \"\$(sudo -n stat -c '%a %U' '/home/$DEPLOY_USER/.ssh' 2>/dev/null)\" = '700 $DEPLOY_USER' ]"
else
    sk "authorized_keys exists and is not empty" "the installer writes it"
    sk "authorized_keys is mode 600, owned by $DEPLOY_USER" "the installer writes it"
    sk "authorized_keys holds at least one usable key" "the installer writes it"
    sk ".ssh is mode 700, owned by $DEPLOY_USER" "the installer writes it"
fi

echo "== network failover watchdog (REQ-NETWORK-003) =="
NF_TIMER=custom-net-failover.timer
NF_SERVICE=custom-net-failover.service
NF_SCRIPT=/usr/local/lib/seanorepo/net-failover.sh
if [ "$PHASE" = provisioned ]; then
    check "$NF_TIMER installed and enabled" \
        "[ -f /usr/local/lib/systemd/system/$NF_TIMER ] && systemctl is-enabled --quiet $NF_TIMER"
    # The unit must not point into the checkout: that tracks release, so the
    # script would be missing on any machine that has not deployed this commit.
    check "the watchdog is installed outside the checkout" \
        "[ -x $NF_SCRIPT ] && systemctl show -p ExecStart --value $NF_SERVICE | grep -q '$NF_SCRIPT' \
         && ! systemctl show -p ExecStart --value $NF_SERVICE | grep -q projects/seanorepo"
    check "$NF_SERVICE runs as root" \
        "[ \"\$(systemctl show -p User --value $NF_SERVICE)\" = root ]"
    # The units of the archived generations would fight this one over route
    # metrics.
    check "no old net-failover-custom unit is enabled" \
        'for u in net-failover-custom.timer net-failover-custom.service; do
             if systemctl is-enabled "$u" 2>/dev/null | grep -qx enabled; then exit 1; fi
         done; true'
    # NIC-agnostic by construction: an interface name in here is a machine this
    # does not protect.
    check "the watchdog names no interface and no gateway" \
        "! grep -vE '^[[:space:]]*#' '$NF_SCRIPT' | grep -qE '(enp|eth|wlp|wlan)[0-9]|[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+'"
    # It must not depend on NetworkManager: this generation has none, and a
    # watchdog that finds no candidates fails silently.
    check "the watchdog does not depend on nmcli" \
        "! grep -vE '^[[:space:]]*#' '$NF_SCRIPT' | grep -q nmcli"
    # Each physical interface WITH CARRIER, and not "more than one". A machine
    # with one link has exactly one default route, and that is correct. A
    # check that demands two fails on a machine that has only wifi.
    # What it proves is that the per-interface addressing above produced an
    # address and a route for every link the watchdog could promote.
    #
    # The check skips an interface with no carrier, and gives the reason. A
    # wired port with no cable cannot get an address, and the watchdog cannot
    # promote it. A Wi-Fi-only host has such a port. An interface with carrier
    # and no address still fails. /sys/class/net/<iface>/carrier reads 1 for
    # carrier and 0 for no carrier, and the read fails on an interface that is
    # down. The last two both count as no carrier.
    nf_carrier=0
    for p in /sys/class/net/*; do
        [ -e "$p/device" ] || continue
        i=$(basename "$p")
        if [ "$(cat "$p/carrier" 2> /dev/null)" = 1 ]; then
            nf_carrier=$((nf_carrier + 1))
            check "every physical interface has an address ($i)" \
                "ip -4 -o addr show '$i' | grep -q inet"
            check "every physical interface holds a default route ($i)" \
                "ip -4 route show default dev '$i' | grep -q ."
        else
            sk "every physical interface has an address ($i)" "no carrier on $i: no cable, or the link is down"
            sk "every physical interface holds a default route ($i)" "no carrier on $i: no cable, or the link is down"
        fi
    done
    check "at least one physical interface has carrier" "[ $nf_carrier -gt 0 ]"
    # Two links on one subnet: with the kernel default, the wired card answers
    # ARP for the wifi address, the router sends wifi's replies to the wired
    # card, and the watchdog's `ping -I <wifi>` never sees them. The file makes
    # it survive a reboot. The live values make it hold now.
    check "each interface answers ARP only for its own address (arp_ignore=1, arp_announce=2)" \
        "grep -qx 'net.ipv4.conf.all.arp_ignore = 1' /etc/sysctl.d/90-seanorepo-arp.conf \
         && grep -qx 'net.ipv4.conf.all.arp_announce = 2' /etc/sysctl.d/90-seanorepo-arp.conf \
         && [ \"\$(cat /proc/sys/net/ipv4/conf/all/arp_ignore)\" = 1 ] \
         && [ \"\$(cat /proc/sys/net/ipv4/conf/all/arp_announce)\" = 2 ]"

    # --- the matrix, cases that need no QEMU monitor -----------------------
    # Case 1 and 8: a healthy machine is a no-op, and a second run changes
    # nothing. Silence matters: this runs every minute.
    # The start must SUCCEED. An attempt is not enough. If the unit cannot find
    # its script, nothing runs and nothing changes, so a broken unit satisfies
    # "changes nothing".
    check "case 1+8: a healthy run succeeds, changes nothing and logs nothing" \
        'before=$(ip -4 route show default);
         sudo -n systemctl start '"$NF_SERVICE"' || exit 1;
         [ "$(systemctl show -p Result --value '"$NF_SERVICE"')" = success ] || exit 1;
         sudo -n systemctl start '"$NF_SERVICE"' || exit 1;
         after=$(ip -4 route show default);
         [ "$before" = "$after" ] \
         && [ -z "$(sudo -n journalctl -t net-failover --since "-30s" --no-pager -q 2>/dev/null)" ]'

    # Cases 2 and 4 need a gateway this machine cannot reach, and the honest way
    # to make one is to blackhole the real one. Only meaningful with a second
    # link to move to, so a one-link machine skips rather than lies.
    # Interfaces holding a default route. nmcli is not installed on this
    # generation, and a link with no gateway is not somewhere the route can go.
    nf_links=$(ip -4 route show default 2>/dev/null \
               | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}' | sort -u | wc -l)
    if [ "${nf_links:-0}" -ge 2 ]; then
        # Case 4: carrier up, gateway unreachable. The 2026-08-14 failure.
        #
        # Cut the ACTIVE link only. A blackhole in the main table cuts
        # the gateway from every link, so on a machine whose links share one
        # gateway (asus) nothing could be promoted. The blackhole goes in a
        # spare table, reached by the active link's source address: the
        # watchdog's `ping -I <iface>` sources from it. An `oif` rule does not
        # work - the lookup still returns the on-link route.
        # Teardown leaves the promoted route alone. Case 7 reads it.
        check "case 4: upstream dead with carrier up moves the default route" \
            'dev=$(ip -4 route show default | awk "{for(i=1;i<NF;i++) if(\$i==\"dev\"){print \$(i+1);exit}}");
             gw=$(ip -4 route show default dev "$dev" | awk "{for(i=1;i<NF;i++) if(\$i==\"via\"){print \$(i+1);exit}}");
             src=$(ip -4 route show default dev "$dev" | awk "{for(i=1;i<NF;i++) if(\$i==\"src\"){print \$(i+1);exit}}");
             [ -n "$src" ] || exit 1;
             sudo -n ip route add blackhole "$gw"/32 table 99 || exit 1;
             sudo -n ip rule add from "$src" table 99 priority 100 \
                 || { sudo -n ip route del blackhole "$gw"/32 table 99; exit 1; };
             sudo -n systemctl start '"$NF_SERVICE"' ;
             new=$(ip -4 route show default | awk "{for(i=1;i<NF;i++) if(\$i==\"dev\"){print \$(i+1);exit}}");
             sudo -n ip rule del from "$src" table 99;
             sudo -n ip route del blackhole "$gw"/32 table 99;
             [ -n "$new" ] && [ "$new" != "$dev" ]'

        # Case 7: no failback. The promoted link keeps the route after the
        # original recovers, because promotion happens only when the ACTIVE path
        # is dead. Flapping between two marginal links is the failure this avoids.
        check "case 7: the route does not fail back on its own" \
            'before=$(ip -4 route show default | awk "{for(i=1;i<NF;i++) if(\$i==\"dev\"){print \$(i+1);exit}}");
             sudo -n systemctl start '"$NF_SERVICE"' ;
             after=$(ip -4 route show default | awk "{for(i=1;i<NF;i++) if(\$i==\"dev\"){print \$(i+1);exit}}");
             [ "$before" = "$after" ]'
    else
        sk "case 4: upstream dead with carrier up moves the default route" "one link only - nothing to move to"
        sk "case 7: the route does not fail back on its own" "one link only"
    fi
else
    sk "$NF_TIMER installed and enabled" "setup-server-environment.sh installs it"
    sk "the watchdog is installed outside the checkout" "setup-server-environment.sh installs it"
    sk "$NF_SERVICE runs as root" "setup-server-environment.sh installs it"
    sk "no old net-failover-custom unit is enabled" "setup-server-environment.sh installs it"
    sk "the watchdog names no interface and no gateway" "setup-server-environment.sh installs it"
    sk "the watchdog does not depend on nmcli" "setup-server-environment.sh installs it"
    sk "every physical interface has an address" "setup-server-environment.sh addresses them"
    sk "every physical interface holds a default route" "setup-server-environment.sh addresses them"
    sk "at least one physical interface has carrier" "setup-server-environment.sh addresses them"
    sk "each interface answers ARP only for its own address (arp_ignore=1, arp_announce=2)" "setup-server-environment.sh sets it"
    sk "case 1+8: a healthy run succeeds, changes nothing and logs nothing" "setup-server-environment.sh installs it"
    sk "case 4: upstream dead with carrier up moves the default route" "setup-server-environment.sh installs it"
    sk "case 7: the route does not fail back on its own" "setup-server-environment.sh installs it"
fi

echo "== gated upgrade of cloudflared (REQ-SERVER-015) =="
VU_TIMER=custom-vendor-upgrade.timer
VU_SERVICE=custom-vendor-upgrade.service
VU_SCRIPT=/usr/local/lib/seanorepo/vendor-upgrade.sh

# vu_scenario: run the INSTALLED script against stub commands, with no root.
# The stubs record every apt-get and systemctl call in $1/calls. cloudflared
# has a newer candidate. The script runs on day 0, day 6 and day 7, and the
# calls after each run go to $1/calls.dayN.
vu_scenario() {
    local t="$1" day
    mkdir -p "$t/bin"
    printf '%s\n' '#!/bin/sh' 'for a; do p=$a; done; cat "$VU/installed-$p" 2>/dev/null' > "$t/bin/dpkg-query"
    printf '%s\n' '#!/bin/sh' 'echo "  Candidate: $(cat "$VU/candidate-$2")"' > "$t/bin/apt-cache"
    printf '%s\n' '#!/bin/sh' 'echo "apt-get $*" >> "$VU/calls"' > "$t/bin/apt-get"
    printf '%s\n' '#!/bin/sh' 'true' > "$t/bin/apt-mark"
    printf '%s\n' '#!/bin/sh' 'case "$1" in is-active) exit 0 ;; esac; echo "systemctl $*" >> "$VU/calls"' > "$t/bin/systemctl"
    chmod +x "$t"/bin/*
    echo 2026.9.1 > "$t/installed-cloudflared"; echo 2026.9.2 > "$t/candidate-cloudflared"
    for day in 0 6 7; do
        : > "$t/calls"
        VU="$t" PATH="$t/bin:$PATH" STATE_DIR="$t/state" NOW=$((1790000000 + day * 86400)) \
            bash "$VU_SCRIPT" > /dev/null 2>&1 || return 1
        cp "$t/calls" "$t/calls.day$day"
    done
}

if [ "$PHASE" = provisioned ]; then
    check "$VU_TIMER installed and enabled" \
        "[ -f /usr/local/lib/systemd/system/$VU_TIMER ] && systemctl is-enabled --quiet $VU_TIMER"
    # Outside the checkout, like the watchdog: the checkout tracks release.
    check "the vendor upgrade is installed outside the checkout" \
        "[ -x $VU_SCRIPT ] && systemctl show -p ExecStart --value $VU_SERVICE | grep -q '$VU_SCRIPT' \
         && ! systemctl show -p ExecStart --value $VU_SERVICE | grep -q projects/seanorepo"
    check "the vendor upgrade gate is 7 days" \
        "grep -qx 'MIN_AGE_DAYS=\"\${MIN_AGE_DAYS:-7}\"' '$VU_SCRIPT'"
    # Behaviour, not a grep: the installed script against stub commands.
    VU_DIR="$(mktemp -d)"
    if vu_scenario "$VU_DIR"; then
        check "the vendor upgrade installs nothing before a version is 7 days old" \
            '[ ! -s "$VU_DIR/calls.day0" ] && [ ! -s "$VU_DIR/calls.day6" ]'
        check "the vendor upgrade installs cloudflared on day 7" \
            'grep -q "install .*cloudflared=2026.9.2" "$VU_DIR/calls.day7"'
        check "the vendor upgrade restarts the tunnel after the install" \
            'grep -q "restart custom-cloudflared.service" "$VU_DIR/calls.day7"'
    else
        no "the vendor upgrade installs nothing before a version is 7 days old"
        no "the vendor upgrade installs cloudflared on day 7"
        no "the vendor upgrade restarts the tunnel after the install"
    fi
    rm -rf "$VU_DIR"
else
    sk "$VU_TIMER installed and enabled" "setup-server-environment.sh installs it"
    sk "the vendor upgrade is installed outside the checkout" "setup-server-environment.sh installs it"
    sk "the vendor upgrade gate is 7 days" "setup-server-environment.sh installs it"
    sk "the vendor upgrade installs nothing before a version is 7 days old" "setup-server-environment.sh installs it"
    sk "the vendor upgrade installs cloudflared on day 7" "setup-server-environment.sh installs it"
    sk "the vendor upgrade restarts the tunnel after the install" "setup-server-environment.sh installs it"
fi

# REQ-SERVER-005 - only meaningful on a wireless host. Skipped rather than
# passed in a VM: QEMU has no 802.11 device the installer would drive, so a
# green VM run says nothing at all about this and must not pretend otherwise.
echo "== network =="

# wifi_joins_at_boot IFACE: exit 0 when the configuration on disk lets IFACE
# join a Wi-Fi network at boot. One of these must be true:
#   1. the ifupdown stanza of IFACE has `wpa-ssid`. netcfg writes this form.
#   2. the stanza has `wpa-conf <file>`, and <file> has a `network={` block
#      with an `ssid=` line. A person writes this form by hand.
#   3. a NetworkManager profile has an SSID.
# The stanza is the `iface IFACE` line and its option lines, up to the next
# stanza keyword. The function reads the files as root: wpa_supplicant.conf
# holds the key, so only root can read it. No `exit` in here: a return says
# the result.
wifi_joins_at_boot() {
    local opts conf
    opts="$(sudo -n cat /etc/network/interfaces /etc/network/interfaces.d/* 2> /dev/null | awk -v i="$1" '
        $1 ~ /^(iface|auto|allow-[a-z]+|mapping|source|source-directory)$/ { in_stanza = ($1 == "iface" && $2 == i); next }
        in_stanza && ($1 == "wpa-ssid" || $1 == "wpa-conf") { print $1, $2 }')"
    case "$opts" in
        *wpa-ssid*) return 0 ;;
    esac
    conf="$(printf '%s\n' "$opts" | awk '$1 == "wpa-conf" { print $2; exit }')"
    if [ -n "$conf" ] && sudo -n cat "$conf" 2> /dev/null | awk '
        /^[[:space:]]*network[[:space:]]*=[[:space:]]*\{/ { in_block = 1; next }
        in_block && /^[[:space:]]*\}/ { in_block = 0; next }
        in_block && /^[[:space:]]*ssid[[:space:]]*=/ { found = 1 }
        END { exit !found }'; then
        return 0
    fi
    sudo -n grep -rqs '^ssid=\|wifi.ssid' /etc/NetworkManager/system-connections/
}

if [ -n "$(ls -d /sys/class/net/*/wireless 2> /dev/null)" ]; then
    # netcfg persists wifi as an ifupdown stanza plus wpasupplicant in the
    # target. A person can also write a stanza with wpa-conf. The check also
    # accepts a NetworkManager profile. The check reads each wireless
    # interface by name, so a stanza for another interface does not count.
    for w in /sys/class/net/*/wireless; do
        i=$(basename "$(dirname "$w")")
        if wifi_joins_at_boot "$i"; then
            ok "wifi config persisted ($i)"
        else
            no "wifi config persisted ($i): no wpa-ssid, no wpa-conf file with an ssid, and no NetworkManager profile. This host will not join its Wi-Fi after a reboot."
        fi
    done
    # No `exit` in here either, subshell or not: a loop that sets a flag says
    # what it means, and cannot be broken by a later change to how check() runs.
    check "a wireless interface has an address" \
        'found=1; for w in /sys/class/net/*/wireless; do i=$(basename "$(dirname "$w")"); if ip -4 -o addr show "$i" | grep -q inet; then found=0; fi; done; [ "$found" = 0 ]'
else
    sk "wifi config persisted" "no wireless interface"
fi

# REQ-SERVER-011 / REQ-SERVER-012 - where our units live, and what they must
# not displace. Both are cheap to assert and easy to regress: the obvious place
# to drop a new unit is /etc/systemd/system, and the obvious name for a unit
# that configures cloudflared is cloudflared.service.
echo
echo "== systemd unit layout =="
# `-type f` is the whole trick, and it is exact rather than approximate: on a
# stock Debian 13 host the top level of /etc/systemd/system contains no regular
# files at all. Everything legitimately there is a symlink - a dbus alias into
# /usr/lib/systemd/system, or a mask pointing at /dev/null - or a directory,
# either <unit>.d/ or <target>.wants/. So any regular unit file appearing here
# was put there by us, and that is precisely the violation. Verified on the
# real machine: `find /etc/systemd/system -maxdepth 1 -type f` returns nothing.
#
# A filter by modification time does not work for this check. It fails when
# its fixed date passes, and it misses a unit restored from a backup with an
# old mtime.
check "no repo units in /etc/systemd/system" \
    '! find /etc/systemd/system -maxdepth 1 -type f \( -name "*.service" -o -name "*.timer" -o -name "*.socket" \) | grep -q .'
# REQ-SERVER-013. Vacuously true until the first unit is installed, which is
# fine: it becomes load-bearing exactly when there is something to get wrong.
check "repo units are prefixed custom-" \
    'for f in /usr/local/lib/systemd/system/*.service /usr/local/lib/systemd/system/*.timer; do [ -e "$f" ] || continue; case "$(basename "$f")" in custom-*) ;; *) exit 1 ;; esac; done; true'
# A filename present in both directories means ours silently wins.
check "no shadowed package units" \
    'for f in /usr/local/lib/systemd/system/*; do [ -e "$f" ] || continue; b=$(basename "$f"); if [ -e "/usr/lib/systemd/system/$b" ]; then exit 1; fi; done; true'

# REQ-SERVER-002 - exactly four ports, nothing else. An extra open port is a
# failure, not a curiosity, so the count is asserted as well as the members.
#
# ufw is installed and enabled by setup-server-environment.sh, on purpose: enabling it
# during the install would close 22 before anything could provision the machine.
#
# READING `ufw status` IS NOT ENOUGH. Docker writes its own chains into `nat`
# and `filter`, and a container published with `-p 4000:4000` gets a DNAT rule
# that the kernel consults BEFORE ufw's. So the port answers from the LAN, and
# `ufw status` never mentions it. A check that reads only ufw reports green
# over that hole, because ufw is not the tool that knows.
#
# The checks below are ordered from what the machine is CONFIGURED to do to what it
# is OBSERVED doing, and the later ones do not trust the earlier ones. The
# daemon default is a default, and an explicit `0.0.0.0:` in a compose file
# walks straight past it - measured, not assumed - so the socket, chain and
# probe checks all read the running system instead.
echo
echo "== firewall (REQ-SERVER-002) =="

# Every TCP socket listening on an address that is not loopback, minus the
# ports REQ-SERVER-002 opens. Printed as "addr:port", one per line. Empty is
# the passing state.
#
# TCP only, deliberately. A DHCP client on 0.0.0.0:68, avahi's query socket and
# an NTP client all bind wildcard UDP for legitimate reasons, and enumerating
# them would make this red on a correct machine - the fastest way to get a security
# assertion switched off. Every port Docker publishes for this repository is
# TCP, and the nat-chain check below covers a UDP publish regardless.
# A webserver WITHOUT the tunnel role serves the LAN through the edge's Caddy
# on port 80 (REQ-SERVER-016), one of the four ports. The apps stay on
# loopback on every machine, so no app port is an exception anywhere.
if [ -e /etc/seanorepo/roles/webserver ] && [ ! -e /etc/seanorepo/roles/tunnel ]; then
    LAN_EDGE=yes
else
    LAN_EDGE=no
fi
lan_tcp_listeners() {
    ss -H -ltn 2> /dev/null | awk '
        {
            a = $4
            if (match(a, /:[0-9]+$/) == 0) next
            port = substr(a, RSTART + 1)
            addr = substr(a, 1, RSTART - 1)
            gsub(/^\[|\]$/, "", addr)
            if (port == "22" || port == "80" || port == "443") next
            if (addr ~ /^127\./) next
            if (addr == "::1") next
            if (addr ~ /^::ffff:127\./) next
            # Tailscale addresses (REQ-NETWORK-006): 100.64.0.0/10 and
            # fd7a:115c:a1e0::/48. Only tailnet devices reach them, through
            # tailscale0. tailscaled listens there for its peer API.
            if (addr ~ /^fd7a:115c:a1e0:/) next
            if (split(addr, o, ".") == 4 && o[1] == 100 && o[2] >= 64 && o[2] <= 127) next
            print addr ":" port
        }'
}

# Every DNAT rule in the nat table's DOCKER chain that is NOT restricted to a
# loopback destination. That is exactly the shape of a port published to the
# LAN: with the daemon default in place the rule carries `-d 127.0.0.1/32`,
# and without it the rule has no `-d` at all and matches every address the machine
# holds. The chain not existing is vacuously fine: nothing has published a
# port.
#
# This is the half that survives `"userland-proxy": false`, under which a
# published port has no listening socket for the check above to see and the
# DNAT rule is the only evidence there is.
docker_lan_dnat() {
    sudo -n iptables -t nat -S DOCKER 2> /dev/null \
        | grep -- '-j DNAT' \
        | grep -v -- '-d 127\.' \
        | if [ "$LAN_EDGE" = yes ]; then grep -vE -- '--dport 80( |$)'; else cat; fi
}

if [ "$PHASE" = provisioned ]; then
    check "ufw active"                'sudo -n ufw status | grep -q "Status: active"'
    check "22 open"                   'sudo -n ufw status | grep -q "^22/tcp"'
    check "80 open"                   'sudo -n ufw status | grep -q "^80/tcp"'
    check "443 open"                  'sudo -n ufw status | grep -q "^443/tcp"'
    check "5353 open"                 'sudo -n ufw status | grep -q "^5353/udp"'
    # ufw prints a v4 rule and a matching "(v6)" rule for every allow, so a
    # naive line count sees eight where four were asked for. Count v4 only.
    #
    # The check name makes no claim about open ports, because this check
    # cannot prove one. It says what ufw was asked for, and nothing about what
    # Docker does behind it. The next four checks cover Docker.
    check "ufw allows no port beyond the four" \
        '[ "$(sudo -n ufw status | grep -E "^[0-9]+/(tcp|udp)" | grep -vc "(v6)")" -eq 4 ]'

    # The configured default. `ip` is dockerd's `--ip`, "Host IP for port
    # publishing". Parsed with node rather than grepped, which also proves the
    # file is valid JSON - dockerd refuses to start on one that is not, so a
    # malformed daemon.json is a machine with no Docker rather than a machine with a
    # wrong default. node is on the machine by REQ-DEPLOY-004.
    check "docker publishes to loopback by default" \
        'node -e "process.exit(JSON.parse(require(\"fs\").readFileSync(\"/etc/docker/daemon.json\",\"utf8\")).ip === \"127.0.0.1\" ? 0 : 1)"'
    # Guards this section's own ground truth rather than the machine's security.
    # With the userland proxy on - the default - every published port shows as
    # a listening socket, which is what the next check reads. Turning it off
    # would not open anything, but it would make that check blind, and a check
    # that has quietly stopped looking is worse than one that is absent.
    check "docker's userland proxy is not disabled" \
        '[ -f /etc/docker/daemon.json ] \
         && ! grep -qE "\"userland-proxy\"[[:space:]]*:[[:space:]]*false" /etc/docker/daemon.json'

    # The two observed checks. Offenders are printed before the check runs,
    # because check() sends its output to /dev/null and a red line reading
    # "something listens on the LAN" with no name attached is a bad afternoon.
    lan_listeners="$(lan_tcp_listeners)"
    if [ -n "$lan_listeners" ]; then
        echo "  non-loopback TCP listeners:"
        # sed rather than an unquoted printf: ss writes a wildcard address as
        # `*:2375`, and an unquoted expansion would hand that to the glob.
        echo "$lan_listeners" | sed 's/^/    /'
    fi
    # The `grep :22` is not decoration. An `ss` that is missing, or that fails,
    # yields nothing, and "nothing" is indistinguishable from "no offenders".
    # That is the failure REQ-SERVER-002 guards against: a check that reports
    # green because it asked something that could not answer. sshd
    # always listens on 22, so an empty result means the tool is broken rather
    # than the machine is clean, and this goes red instead.
    # Matched on the LOCAL ADDRESS column rather than on the whole line: `ss`
    # prints the peer column last, so every line ends "0.0.0.0:*" and anchoring
    # `:22$` against the line never matches.
    check "nothing outside the four ports listens on a non-loopback address" \
        'ss -H -ltn 2>/dev/null | awk "\$4 ~ /:22\$/" | grep -q . \
         && [ -z "$(lan_tcp_listeners)" ]'

    lan_dnat="$(docker_lan_dnat)"
    if [ -n "$lan_dnat" ]; then
        echo "  docker DNAT rules not restricted to loopback:"
        echo "$lan_dnat" | sed 's/^/    /'
    fi
    # Same guard, same reason. `iptables -t nat -S DOCKER` prints nothing when
    # the chain does not exist AND when the command could not run at all -
    # no binary, no privilege, or a Docker configured onto a firewall backend
    # this does not read. Requiring the wider `-t nat -S` to succeed first
    # separates "there is nothing to find" from "I could not look".
    check "no docker DNAT rule reaches a non-loopback address" \
        'sudo -n iptables -t nat -S > /dev/null 2>&1 && [ -z "$(docker_lan_dnat)" ]'

    #--------------------------------------------------------------------------
    # The live probe (REQ-SERVER-002).
    #
    # Everything above reads a machine that may simply have nothing published on it,
    # and on a freshly provisioned VM that is exactly the case: no `release`
    # branch, no deploy, no containers. Three green checks against an empty
    # `nat` table prove nothing at all about what happens when a container does
    # publish a port, which is the only moment that matters.
    #
    # So publish one, deliberately, and look. A high port outside 4000-4061 so
    # it cannot collide with a real service, for the two seconds it takes.
    #
    # The two halves are asserted together and neither is sufficient alone. A
    # refused connection to the machine's own LAN address is also what you get from
    # a probe that never started, so "the socket exists, and it is loopback" is
    # what makes the refusal mean something.
    #
    # NOT AN OFF-HOST TEST, and the README says so in as many words. The
    # connection below leaves from the machine and arrives at the machine. What it
    # proves is the BINDING: a socket bound to 127.0.0.1 does not accept a
    # connection addressed to 10.0.2.15, whoever sends it. Whether a packet
    # from another machine is also refused at the wire is the metal run's to
    # prove - QEMU's slirp networking gives the guest no LAN peer to be refused
    # from.
    #--------------------------------------------------------------------------
    PROBE_PORT="${PROBE_PORT:-49231}"
    PROBE_IMAGE="${PROBE_IMAGE:-busybox}"
    PROBE_NAME=assert-port-probe

    probe_ready=0
    probe_pulled=0
    if docker image inspect "$PROBE_IMAGE" > /dev/null 2>&1; then
        probe_ready=1
    elif docker pull -q "$PROBE_IMAGE" > /dev/null 2>&1; then
        probe_ready=1
        probe_pulled=1
    fi

    if [ "$probe_ready" = 1 ]; then
        docker rm -f "$PROBE_NAME" > /dev/null 2>&1
        # No host address on the -p, on purpose: this is the exact shape every
        # apps/*/docker-compose.yml uses, so what is measured here is what the
        # deploy will do.
        #
        # A REAL LISTENER INSIDE, and not `sleep`. Publishing alone binds the
        # host socket, so `sleep` is enough for the binding check. It is not
        # enough for the connection check below. A run against a deliberately
        # LAN-published port showed why: with an empty container the BACKEND
        # refuses the connection, so the check passed while the port was wide
        # open. busybox's httpd answers, so a refusal means the host-side
        # binding and nothing else.
        docker run -d --name "$PROBE_NAME" -p "$PROBE_PORT:$PROBE_PORT" \
            "$PROBE_IMAGE" httpd -f -p "$PROBE_PORT" -h /tmp > /dev/null 2>&1
        sleep 2

        probe_bound="$(ss -H -ltn "sport = :$PROBE_PORT" 2> /dev/null | awk '{print $4}')"

        # The machine's own routable address - 10.0.2.15 under slirp, the LAN
        # address on metal. `scope global` excludes 127.0.0.1, which would
        # answer and prove nothing.
        probe_lan_addr="$(ip -4 -o addr show scope global 2> /dev/null \
            | awk '{print $4}' | cut -d/ -f1 | head -1)"
        probe_lan=unknown
        if [ -n "$probe_lan_addr" ]; then
            if timeout 4 bash -c "exec 3<>/dev/tcp/$probe_lan_addr/$PROBE_PORT" 2> /dev/null; then
                probe_lan=open
            else
                probe_lan=refused
            fi
        fi

        docker rm -f "$PROBE_NAME" > /dev/null 2>&1
        # Only if we brought it. Removing an image the machine already had would be
        # an assertion with a side effect on the thing it is asserting about.
        if [ "$probe_pulled" = 1 ]; then
            docker rmi -f "$PROBE_IMAGE" > /dev/null 2>&1
        fi

        if [ -n "$probe_bound" ]; then
            echo "  probe on $PROBE_PORT bound: $(printf '%s' "$probe_bound" | tr '\n' ' ')"
        fi
        echo "  probe reached at ${probe_lan_addr:-no routable address}: $probe_lan"
        # Non-empty is half the claim - an empty result is a probe that never
        # published, not a port that is closed.
        check "a deliberately published port binds loopback and nothing else" \
            '[ -n "$probe_bound" ] \
             && ! printf "%s\n" "$probe_bound" | grep -qvE "^(127\.[0-9.]+|\[::1\]):[0-9]+$"'
        if [ -n "$probe_lan_addr" ]; then
            check "that port refuses a connection to the host's own routable address" \
                '[ "$probe_lan" = refused ]'
        else
            sk "that port refuses a connection to the host's own routable address" \
                "no globally scoped address on this host"
        fi
    else
        # Honest rather than silent. The probe needs one small image and the
        # machine may have no route to a registry. Saying so beats a green run that
        # quietly asserted nothing.
        sk "a deliberately published port binds loopback and nothing else" \
            "could not obtain the $PROBE_IMAGE image to publish a port with"
        sk "that port refuses a connection to the host's own routable address" \
            "could not obtain the $PROBE_IMAGE image to publish a port with"
    fi
else
    sk "ufw active" "setup-server-environment.sh installs and enables it"
    sk "22 open"    "setup-server-environment.sh installs and enables it"
    sk "80 open"    "setup-server-environment.sh installs and enables it"
    sk "443 open"   "setup-server-environment.sh installs and enables it"
    sk "5353 open"  "setup-server-environment.sh installs and enables it"
    sk "ufw allows no port beyond the four" "setup-server-environment.sh installs and enables it"
    sk "docker publishes to loopback by default" "setup-server-environment.sh writes daemon.json"
    sk "docker's userland proxy is not disabled" "setup-server-environment.sh writes daemon.json"
    sk "nothing outside the four ports listens on a non-loopback address" \
        "setup-developer-environment.sh installs docker and setup-server-environment.sh enables the firewall"
    sk "no docker DNAT rule reaches a non-loopback address" "setup-developer-environment.sh installs docker"
    sk "a deliberately published port binds loopback and nothing else" "setup-developer-environment.sh installs docker"
    sk "that port refuses a connection to the host's own routable address" "setup-developer-environment.sh installs docker"
fi

echo
if [ "$skip" -gt 0 ]; then
    echo "passed $pass, failed $fail, skipped $skip"
else
    echo "passed $pass, failed $fail"
fi
[ "$fail" -eq 0 ]
