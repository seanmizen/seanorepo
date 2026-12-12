# REQ-NETTHINGS — the netthings tablet image

One image runs on each ex-NetThings A23 wall tablet. The image is generic:
it holds nothing that belongs to one house. Each tablet keeps its own
settings on its NAND. One script installs a tablet from a PC.

---

## REQ-NETTHINGS-001 — A generic image, with the settings on the NAND

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** constraint
- **Priority:** P2
- **Statement:** The netthings image shall hold no Wi-Fi settings, no panel
  token, no SSH host key and no SSH login key.
- **Rationale:** Sean gives tablets to other people. The person who sets up
  a tablet types the Wi-Fi details on its screen. An image with Sean's
  details or keys would give them to each person who has a tablet. Each
  tablet keeps its settings in the UBI volume `cfg` on its NAND. An image
  update does not touch that volume, so the settings stay.
- **Verification:** Inspection — `utils/netthings/initramfs/build-initramfs.sh`
- **Relations:** none

## REQ-NETTHINGS-002 — One script installs a tablet, and checks each write

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** functional
- **Priority:** P2
- **Statement:** When a person runs `install.sh` with a tablet on the PC's
  USB, the netthings installer shall erase the NAND, write each part of the
  system, read each part back, and write the SPL last.
- **Rationale:** Sean must be able to install many tablets with no manual
  steps. The SPL is last because a tablet with no SPL goes to FEL at
  power-on, so a failed install can always run again.
- **Verification:** Inspection — `utils/netthings/initramfs/nt-install`
- **Relations:** none

## REQ-NETTHINGS-003 — Each tablet has its own name and its own host key

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** functional
- **Priority:** P2
- **Statement:** The netthings tablet shall name itself
  `netthings-<the last 4 hex digits of its Wi-Fi MAC address>`, and make its
  SSH host key at its first boot and keep it in its settings.
- **Rationale:** With one name and one host key for all tablets, a person
  cannot tell the tablets apart on a network, and SSH warns at each
  connection to a different tablet.
- **Verification:** Inspection — `utils/netthings/initramfs/init`
- **Relations:** none

## REQ-NETTHINGS-004 — A new kernel boots as a trial, and a power cut never stops the boot

- **Status:** active
- **Source:** sean
- **Origin:** #1302
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings boot shall boot a new kernel (slot kernel-b)
  at most two times as a trial, and keep the old kernel (slot kernel-a)
  until a trial boot reaches the panel's server.
- **Rationale:** The tablets are on walls in other houses. A bad update or
  a power cut must not make a tablet that only a PC with FEL can repair.
  `nt-promote` erases kernel-b only after kernel-a holds its copy, so a
  power cut at any time leaves a kernel that boots.
- **Verification:** Test — write a kernel-b that cannot reach the server
  (the panel-url setting points to a closed port), restart, and see two trial boots
  and then a kernel-a boot with no person. Inspection —
  `utils/netthings/initramfs/nt-promote`, `utils/netthings/uboot/boot.cmd`
- **Relations:** none

## REQ-NETTHINGS-007 — The image version is a semver from a git tag

- **Status:** active
- **Source:** sean
- **Origin:** #1317
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings image shall carry a semver version from the
  newest `netthings-v*` git tag in `/etc/netthings-version`.
- **Rationale:** Sean wants semver. A tag marks a tablet release, so pushes
  that do not concern the tablets make no new version. A build after the
  tag shows the count of commits after it (`v0.1.0+3`), and a build with
  local changes shows `+dirty`.
- **Verification:** Inspection — `utils/netthings/build.sh`,
  `utils/netthings/initramfs/build-initramfs.sh`
- **Relations:** none

## REQ-NETTHINGS-008 — One image runs on each known NAND chip

- **Status:** active
- **Source:** sean
- **Origin:** #1320
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings image shall boot and install on each NAND
  chip that `uboot/build-uboot.sh` names in CHIPS, with the page geometry,
  ECC and SLC page pairing of that chip.
- **Rationale:** NetThings tablets have at least two Micron MLC chips:
  MT29F32G08CBADA (8 KiB pages, 744 OOB bytes, 2 MiB blocks, BCH 40) and
  MT29F32G08CBACA (4 KiB pages, 224 OOB bytes, 1 MiB blocks, BCH 28, the
  most that fits its OOB). The SPL has the page geometry built in, so each
  chip has its own U-Boot build. The kernel is the same: the FIT has one
  device tree for each chip, and U-Boot's `nt_chip` selects it. SLC mode
  writes only the lower page of each pair, so each chip needs its pairing
  table (kernel patch 0002).
- **Verification:** Inspection — `utils/netthings/uboot/build-uboot.sh`,
  `utils/netthings/uboot/mkfit.sh`,
  `utils/netthings/kernel/patches/0002-micron-mlc-pairing.patch`
- **Relations:** none

## REQ-NETTHINGS-009 — The install keeps the factory bad blocks

- **Status:** active
- **Source:** sean
- **Origin:** #1320
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings install shall keep the bad-block marker of
  each factory bad block of the NAND.
- **Rationale:** A factory bad block can lose data at any time, and the
  only record of it is its marker. A full `nand scrub` erases the marker
  for good. The install scrubs each block but those that Allwinner's
  Android driver reports as factory bad. Without that report it erases with
  `nand erase.chip`, which keeps all markers.
- **Verification:** Inspection — `utils/netthings/uboot/fel-install.cmd`,
  `utils/netthings/install.sh`
- **Relations:** none

## REQ-NETTHINGS-010 — A failed boot ends in FEL

- **Status:** active
- **Source:** sean
- **Origin:** #1320
- **Type:** constraint
- **Priority:** P1
- **Statement:** When U-Boot finds no kernel to boot, the netthings tablet
  shall go to FEL, and not stop at the U-Boot prompt.
- **Rationale:** The tablets have no serial console and no keyboard. In
  FEL, `install.sh` can load an image over USB with no physical action. At
  the prompt, the tablet needs a person.
- **Verification:** Inspection — `utils/netthings/uboot/boot.cmd`,
  `utils/netthings/uboot/netthings-nand.env`. On a tablet: load U-Boot over
  FEL with a script that runs the FEL step, and see the FEL device
  (1f3a:efe8) on USB again.
- **Relations:** none

## REQ-NETTHINGS-006 — An update brings its boot script

- **Status:** active
- **Source:** sean
- **Origin:** #1314
- **Type:** functional
- **Priority:** P1
- **Statement:** After a normal boot of kernel-a, the netthings image shall
  write its own boot script to the NAND parts `script-redund` and `script`
  when they hold a different script.
- **Rationale:** The tablets are on walls in other houses. A fix to the boot
  script must get to them with the over-the-air update of the image. The
  image is known-good only after its trial boot, so the write waits for a
  normal boot.
- **Verification:** Test — update a tablet that has an old boot script, and
  see the nt-bootscr lines in the tablet init log after the promote. File: `utils/netthings/initramfs/nt-bootscr`
- **Relations:** refines REQ-NETTHINGS-004

## REQ-NETTHINGS-011 — A tablet starts again when its power comes back

- **Status:** active
- **Source:** sean
- **Origin:** #1313
- **Type:** constraint
- **Priority:** P1
- **Statement:** When its power comes back after a power cut, the netthings
  tablet shall start with no person.
- **Rationale:** The tablets are kiosks on wall power. The AXP223 starts
  the tablet when ACIN or VBUS power comes on, but only from off. With
  the chip's default Voff (2.9 V), a flat battery can sag until the SoC
  stops while the AXP stays on, and then needs a 3 s press of the power
  button. The device tree sets Voff to 3.3 V (as Android did), so the AXP
  turns off first. The device tree also sets the charge current to 450 mA,
  so a weak USB source can still charge the battery.
- **Verification:** Test — a tablet on battery only with its USB or
  charger out turns off. Connect the power again: the tablet starts. Inspection — `utils/netthings/dts/netthings.dts` (the battery node)
- **Relations:** none

## REQ-NETTHINGS-012 — The tablet can forget its Wi-Fi network

- **Status:** active
- **Source:** sean
- **Origin:** #1335
- **Type:** functional
- **Priority:** P1
- **Statement:** When the panel runs `wifi-forget`, the netthings image
  shall stop Wi-Fi and remove the saved Wi-Fi settings from `/cfg` and
  `/etc`.
- **Rationale:** Sean: "I'd like a device to be able to forget a wifi
  network, please." The script stops wpa_supplicant and udhcpc. It removes
  `/cfg/wifi.conf`, `/cfg/wifi.ssid` and `/etc/wpa.conf`, and clears
  `/tmp/wifi-ip` and `/tmp/wifi-ssid`. It writes `none` to
  `/tmp/wifi-state`, syncs, and writes `ok` or `fail <reason>` to
  `/tmp/wifi-forget.result`, as `wifi-apply` does. With no saved network,
  init writes `none` at the next boot, and the panel opens Wi-Fi setup by
  itself.
- **Verification:** Inspection — `utils/netthings/initramfs/wifi-forget`,
  `utils/netthings/initramfs/build-initramfs.sh`. On a tablet: tap Forget,
  restart, and see Wi-Fi setup open by itself.
- **Relations:** refines REQ-NETTHINGS-001

## REQ-NETTHINGS-013 — Only a signed tag release updates the tablets

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings tablets shall install an update only from a
  GitHub Release with a `netthings-vX.Y.Z` tag, so that a push to `main` or
  `release` starts no tablet update and no NAND write.
- **Rationale:** Sean gives tablets to neighbours, and he cannot SSH to a
  tablet behind their router. So the tablet pulls its updates. CI cannot
  build the image (the touch firmware is not in the repo), so one command
  on Sean's PC tags, builds at the tag, signs and publishes. The tags keep
  the semver scheme of REQ-NETTHINGS-007. A draft or a pre-release is not
  an update, so `gh release edit <tag> --prerelease` stops a release.
- **Verification:** Inspection — `utils/netthings/release.sh`
- **Relations:** depends-on REQ-NETTHINGS-007

## REQ-NETTHINGS-014 — The tablet installs only an image with a good signature

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** constraint
- **Priority:** P1
- **Statement:** The netthings tablet shall write a downloaded image to
  kernel-b only when the ed25519 signature of its statement (version, size,
  SHA-256) is good for the public key in the image, and the image has that
  size and SHA-256.
- **Rationale:** The manifest and the image come over the internet, and
  busybox wget does not check TLS certificates. The signature covers the
  version too, so nobody can give an old signed image as a new version.
  The private key is only on Sean's PC
  (`~/netthings-linux/secrets/netthings-update.key`), never in the repo
  and never on a tablet. The public key is `netthings-update.pub`, in the
  repo and in each image.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-update.sh` (a bad signature, a changed image, a changed version: no write)
  - Test — `utils/netthings/nt-sig/src/main.zig` › "nt-sig: a signature passes only for its own message and key (REQ-NETTHINGS-014)"
- **Relations:** refines REQ-NETTHINGS-013

## REQ-NETTHINGS-015 — The tablet checks for a newer version, and writes the NAND only for it

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** functional
- **Priority:** P1
- **Statement:** After a normal boot of kernel-a, the netthings tablet shall
  check the manifest 2 minutes after the server first answers and then
  each hour plus a random time of up to 10 minutes, and write the NAND
  only for a version that is newer than its own. REQ-NETTHINGS-023 sets
  the time of the install.
- **Rationale:** A check is one small HTTPS GET, compared in RAM. With no
  newer version the tablet writes nothing. A trial boot never checks: the
  trial must end first. The random time spreads the downloads after a
  release. The file `/cfg/update-off` stops the checks on one tablet (for
  example a tablet that Sean uses to test). With no `/cfg` the tablet
  cannot record a failed version, so it installs nothing.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-update.sh` (an older or the same version, a trial boot, `/cfg/update-off`, no `/cfg`: no write)
  - Inspection — `utils/netthings/initramfs/init`
- **Relations:**
  - refines REQ-NETTHINGS-004
  - amended-by REQ-NETTHINGS-027

## REQ-NETTHINGS-016 — A failed update leaves kernel-a, and the tablet does not try it again

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** constraint
- **Priority:** P1
- **Statement:** When a download, a signature check, a write or a trial boot
  of an update fails, the netthings tablet shall keep kernel-a, and after
  a failed trial boot add the version to `/cfg/update-failed` and not
  install that version again.
- **Rationale:** With no person at the tablet, a bad release must not make
  the tablet write the NAND and restart again and again. Before the
  restart, `nt-update` writes the version to `/cfg/update-pending`. After
  the next normal boot, the version that runs tells the result: the new
  version (the trial passed) or the old one (the trial failed). A newer
  release installs as usual.
- **Verification:** Test — `utils/netthings/tools/test-nt-update.sh` (a
  failed write, a failed trial, the same version again)
- **Relations:** refines REQ-NETTHINGS-004

## REQ-NETTHINGS-017 — A trial passes only when the image can install the next update

- **Status:** active
- **Source:** sean
- **Origin:** #1286
- **Type:** constraint
- **Priority:** P1
- **Statement:** In a trial boot, the netthings image shall promote
  kernel-b only when `nt-update selftest` passes.
- **Rationale:** A release with a broken updater would be the last update
  that a tablet in another house gets. The selftest checks the signature
  program (a known answer from RFC 8032), the public key, and the tools
  that the update needs. An image with no public key passes, and checks no
  update.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-update.sh` (selftest)
  - Test — `utils/netthings/nt-sig/src/main.zig` › "nt-sig: the RFC 8032 known answer passes the selftest (REQ-NETTHINGS-014)"
  - Inspection — `utils/netthings/initramfs/init`
- **Relations:** refines REQ-NETTHINGS-004

## REQ-NETTHINGS-018 — Each update check sends the tablet id and version

- **Status:** active
- **Source:** sean
- **Origin:** #1349
- **Type:** functional
- **Priority:** P2
- **Statement:** When `nt-update` checks for an update, it shall send the
  tablet id (the 4 hex digits of its name `netthings-<id>`) and its image
  version as `&id=<id>&version=<version>`, and read no flags.
- **Rationale:** The check runs on each tablet, with or without a token,
  so it is the check-in of the register (REQ-HOUSE-028). The id and the
  version are not secret. busybox wget does not check the TLS certificate,
  so the updater reads only the signed manifest. The panel reads the flags
  (REQ-HOUSE-030).
- **Verification:** Test — `utils/netthings/tools/test-nt-update.sh`
  (check-in)
- **Relations:**
  - refines REQ-NETTHINGS-015
  - amended-by REQ-NETTHINGS-025

## REQ-NETTHINGS-005 — Each tablet answers mDNS for its name, with a static responder

- **Status:** active
- **Source:** sean
- **Origin:** #1303
- **Type:** functional
- **Priority:** P2
- **Statement:** The netthings tablet shall answer mDNS for
  `<its name>.local` with `_ssh._tcp`, and for `wall-tablet.local` with
  `_http._tcp` while a program listens on TCP port 80, from one static
  program with no libc.
- **Rationale:** The router gives the DHCP name to nobody, so a person can
  find a tablet only by its address. Sean uses the tablet name.
  Neighbours use `wall-tablet.local` (Sean's decision). `_http._tcp` waits
  for a listener on port 80, so the tablet announces no web page that does
  not answer. The initramfs has no avahi and no libc, so the responder
  must be small and static.
- **Verification:**
  - Test — `utils/netthings/mdnsd-nt/src/main.zig` › "the tablet answers for its name and for wall-tablet (REQ-NETTHINGS-005)"
  - Test — `utils/netthings/mdnsd-nt/src/main.zig` › "the tablet announces _http._tcp only while port 80 listens (REQ-NETTHINGS-005)"
  - Demonstration — `mdnsd-nt -b _ssh._tcp` from a second tablet
- **Relations:** refines REQ-NETTHINGS-003

## REQ-NETTHINGS-019 — The image joins a sensor's setup network and comes back

- **Status:** active
- **Source:** sean
- **Origin:** #1358
- **Type:** functional
- **Priority:** P1
- **Statement:** When the panel runs `sensor-net setup`, the netthings
  image shall join the open setup network of the sensor, send the
  requests of the panel to the sensor, and then join the saved home
  network again, with a request for its old address.
- **Rationale:** "Add sensor" (REQ-HOUSE-034) gives the sensor the home
  Wi-Fi. The tablet has one Wi-Fi radio, so it leaves the home network
  for up to a minute. On the setup network, udhcpc sets the address only.
  The script always ends with `home ok <address>` or `home fail`. The
  request file holds the Wi-Fi password, so the script removes it.
  `sensor-net send` sends requests to a sensor on the home network.
- **Verification:** Inspection — `utils/netthings/initramfs/sensor-net`,
  `utils/netthings/initramfs/build-initramfs.sh`. On a tablet: add a
  sensor, and see the tablet back on the home network.
- **Relations:** refines REQ-NETTHINGS-012

## REQ-NETTHINGS-020 — A tablet takes a free mDNS name when an other device has its name

- **Status:** active
- **Source:** sean
- **Origin:** #1303
- **Type:** functional
- **Priority:** P2
- **Statement:** When an other device has one of the mDNS names of the
  netthings tablet, the tablet shall use the next free name for it
  (`<name>-2`, `<name>-3`, ...), keep its other names, and write the names
  in use to `/tmp/mdns-names`.
- **Rationale:** Each tablet answers to `wall-tablet.local`, so a second
  tablet on one network must take `wall-tablet-2.local`, and must keep its
  own tablet name. The panel reads `/tmp/mdns-names` to show the real name
  on its QR and About screens. The file has only the names that passed
  their probes.
- **Verification:**
  - Test — `utils/netthings/mdnsd-nt/src/main.zig` › "a second tablet takes wall-tablet-2 and keeps its own name (REQ-NETTHINGS-020)"
  - Test — `utils/netthings/mdnsd-nt/src/main.zig` › "a third tablet takes wall-tablet-3 (REQ-NETTHINGS-020)"
  - Test — `utils/netthings/mdnsd-nt/src/main.zig` › "two tablets probe wall-tablet at the same time: the larger address keeps it (REQ-NETTHINGS-020)"
- **Relations:** refines REQ-NETTHINGS-005

## REQ-NETTHINGS-021 — The tablet keeps the log of its last start-up in /cfg

- **Status:** active
- **Source:** sean
- **Origin:** #1367
- **Type:** functional
- **Priority:** P2
- **Statement:** At 60 s after a start, the netthings image shall move
  `/cfg/last-boot.log` to `/cfg/prev-boot.log` and write the log of the
  start (at most 64 KB) to `/cfg/last-boot.log`.
- **Rationale:** The kernel log is in RAM only. After a power-off, it is gone. A
  tablet once turned off with no known cause. With this file, the next
  start can show what happened. One small write at each start does not
  wear the NAND.
- **Verification:**
  - Inspection — `utils/netthings/initramfs/init` › "The log of this start-up"
- **Relations:** depends-on REQ-NETTHINGS-001

## REQ-NETTHINGS-022 — The tablet sets its clock from a Date header when it is more than 60 s off

- **Status:** active
- **Source:** sean
- **Origin:** #1344
- **Type:** functional
- **Priority:** P2
- **Statement:** At each DHCP bind and at each update check, when the
  `Date` header of a good web server answer is more than 60 s from the
  clock, the netthings tablet shall set the clock and the RTC
  (`hwclock -w`) to the header time. A missing or bad header, or a header
  before 2026, is not a good answer and changes nothing.
- **Rationale:** The RTC keeps the time on the battery, and Android can
  leave a wrong time in it. Before, the tablet set the clock only when
  the year was before 2026, so a clock that was 23 h fast stayed wrong.
  A wrong clock makes TLS certificates "not yet valid" or "expired", and
  gives wrong log and update times. The RTC write makes the next boot
  start with the correct time.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-clock.sh`
  - Test — `utils/netthings/tools/test-nt-update.sh` (each check runs nt-clock)
  - Demonstration — on a tablet, `date -s` 1 day ahead, restart Wi-Fi, see the correct time
- **Relations:** refines REQ-NETTHINGS-015

## REQ-NETTHINGS-023 — The tablet installs an update only at night, unless the release is urgent

- **Status:** active
- **Source:** sean
- **Origin:** #1374
- **Type:** functional
- **Priority:** P2
- **Statement:** When a check finds a newer release, the netthings
  tablet shall install it only when the release is urgent, or when the
  UK time (GMT, or BST from 01:00 UTC on the last Sunday of March to
  01:00 UTC on the last Sunday of October) is from 02:00 to 05:00 and
  `nt-clock` got a good `Date` header in this start (`/tmp/clock-ok`).
  A release is urgent only when the manifest line `urgent-sig` is a good
  signature by the release key of the statement plus the line
  `urgent 1`.
- **Rationale:** Hourly checks get a release to the tablets fast, but the
  restart of an install must not come in the day, when a neighbour uses
  the tablet. Each check gets the manifest again, so the tablet installs
  the newest release at that time. A clock that the network did not set
  can be wrong, so the tablet waits. The image has no time zone data, so
  `nt-update` calculates the UK time. The urgent flag has its own
  signature, so a manifest that is not from Sean cannot make a release
  urgent. A tablet from before this requirement reads only the lines that
  it knows and installs the release at its next check, as before.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-update.sh` (UK time, the night window in GMT and BST, the BST change days, urgent, no clock, the time between checks)
  - Test — `utils/netthings/tools/test-nt-clock.sh` (clock-ok)
  - Inspection — `utils/netthings/release.sh` (`--urgent`)
- **Relations:**
  - refines REQ-NETTHINGS-015
  - depends-on REQ-NETTHINGS-022

## REQ-NETTHINGS-024 — A watchdog restarts a panel whose heartbeat stops

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P0
- **Statement:** When the pid and the counter of `/tmp/panel-alive`
  (REQ-HOUSE-057) are the same for 6 reads in sequence, 10 s apart, the
  panel watchdog (`nt-panel watch`) shall send SIGKILL to the panel, and
  write one log line with the time and the last step. `nt-panel run`
  starts the panel again 2 s after each exit.
- **Rationale:** A tablet froze for a night with a panel that ran but did
  not draw, and did not exit, so init did not start it again. The
  hardware watchdog stops only a kernel lockup. The watchdog counts its
  own reads and never uses the clock time, because `nt-clock` can move
  the clock by hours. A line of an other pid means that the panel
  stopped before its first heartbeat: the step is `start`.
- **Verification:**
  - Test — `utils/netthings/tools/test-nt-panel.sh`
  - Inspection — `utils/netthings/initramfs/init` (`nt-panel run` and `nt-panel watch`)
- **Relations:** depends-on REQ-HOUSE-057

## REQ-NETTHINGS-026 — The tablet counts the panel restarts since its start, in RAM

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P2
- **Statement:** After each exit of the panel, `nt-panel run` shall add
  1 to `/tmp/panel-restarts`, and write the reason to
  `/tmp/panel-last-restart`: `hang-<step>` after a stop by the watchdog,
  `signal-<number>` after a signal, else `exit-<code>`.
- **Rationale:** The health report (REQ-NETTHINGS-025) sends the count
  and the reason. The files are in RAM only: a reboot clears them, and
  the UBI flash gets no write.
- **Verification:** Test — `utils/netthings/tools/test-nt-panel.sh`
- **Relations:** depends-on REQ-NETTHINGS-024

## REQ-NETTHINGS-025 — Each update check sends a health report

- **Status:** active
- **Source:** sean
- **Origin:** #1387
- **Type:** functional
- **Priority:** P2
- **Statement:** When `nt-update` checks for an update and
  `/proc/uptime` has a value, it shall add
  `&up=<seconds since the start>&pr=<panel restarts since the start>`
  to the check-in, and `&why=<reason>` when there was a restart. The
  reason has only `a-z`, `0-9`, `_` and `-`, at most 40 characters.
  `nt-update` sends a count that is not a number as 0.
- **Rationale:** The register (REQ-HOUSE-058) shows Sean a tablet that
  restarts its screen, with no visit to the flat. The values are not
  secret and contain no address. The privacy text "software updates"
  covers them.
- **Verification:** Test — `utils/netthings/tools/test-nt-update.sh`
  (health report)
- **Relations:**
  - amends REQ-NETTHINGS-018
  - depends-on REQ-NETTHINGS-026

## REQ-NETTHINGS-027 — The tablet checks for an update each 15 minutes, at fixed times

- **Status:** active
- **Source:** sean
- **Origin:** #1388
- **Type:** functional
- **Priority:** P1
- **Statement:** While `/tmp/clock-ok` exists, `nt-update daemon` shall
  check for an update at the fixed times of the clock that are
  `<minute>:<second>` past each quarter of an hour. The minute is the tablet
  id as a hex number, mod 15, and the second is the id / 15, mod 60. The
  daemon calculates the next time from the clock before each wait and
  sleeps at most 60 s at once. A clock step of more than 60 s moves the
  next check to the first slot after the new time, with no check for the
  missed slots. Before the clock is set, the daemon checks 2 minutes
  after the server answers, then each 1 h, until a check sets the clock.
- **Rationale:** Before, the daemon slept 1 h plus a random time of up to
  10 min after each check, so the check time drifted later with each
  check. Fixed times are easy to read on the devices page, and each 15
  minutes gets an urgent release to the tablets in about 25 minutes
  (house-be keeps the GitHub answer for 10 minutes). A check is one small
  GET. The id spreads the tablets over the 15 minutes. The daemon never
  adds sleeps together, so it does not drift. `nt-clock` can step the
  clock, so the daemon sleeps in short naps and calculates again. A check
  that ends after the next slot does not start a second check: the
  daemon runs one check at a time, and the lock stops a check over SSH at
  the same time. The night window (REQ-NETTHINGS-023) does not change:
  it has 12 checks each night.
- **Verification:** Test — `utils/netthings/tools/test-nt-update.sh`
  (the times of the checks: the slots of 2 ids, 24 h with no drift, a
  clock step forward and back, a long check, the boot check before the
  clock is set)
- **Relations:**
  - amends REQ-NETTHINGS-015
  - depends-on REQ-NETTHINGS-022
