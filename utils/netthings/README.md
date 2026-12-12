# netthings — the wall tablet image

The netthings tablets are ex-NetThings wall tablets (model PC-5056: Allwinner
A23, 420 MB RAM, 800x480 touch screen, 4 GB Micron MLC NAND, RTL8188EU
Wi-Fi). This folder makes one generic image for each tablet, and installs it
on the tablet's NAND from a PC. The tablet then shows the house panel
(`apps/house/panel`).

The image holds no settings of one house (REQ-NETTHINGS-001). The person who
sets up a tablet types the Wi-Fi details on its screen. Each tablet keeps its
settings on its own NAND.

## Install a tablet

You do these steps once on the PC:

1. Install the tools: `docker`, `zig` (the version in
   `apps/house/panel/build.zig.zon`), `sunxi-tools` (for `sunxi-fel`), and
   `adb`.
2. Get the touch firmware. The repo cannot hold it (it is the vendor's).
   With Android on a factory tablet, and the tablet on USB:
   `tools/get-touch-fw.sh`. With the driver file from a backup:
   `tools/get-touch-fw.sh gslX680new.ko`.
3. Build: `./build.sh`. The first build takes about one hour (Linux and
   U-Boot). The next builds take a few minutes.
4. On WSL only:
   - Copy `tools/catch-tablet.ps1` to Windows.
   - Run it in an Administrator PowerShell, and keep it open.
   - It attaches each tablet USB device to WSL when the device comes on.
     A tablet has a different USB device for each of its states:
     Android, FEL, U-Boot and Linux.
5. On Linux (WSL too), let your user open the tablet's USB devices:
   `sudo cp tools/52-netthings.rules /etc/udev/rules.d/ && sudo udevadm control --reload`.

You do these steps for each tablet:

1. Connect the tablet's USB port to the PC. The port also gives power.
2. Run `./install.sh`. For a tablet that runs this image already, run
   `./install.sh --from-ssh <its address>`.
3. Type `ERASE` when the script asks. **This erases all of the tablet's NAND:
   Android, and all settings.**
4. Wait for `install.sh: installed` (about 5 minutes). The tablet restarts
   from its NAND.
5. On the tablet, select the Wi-Fi network and type its password.

The tablet then shows the public view of https://home.seanmizen.com. To show
a house's room readings, give it a kiosk token:

```sh
ssh root@<tablet> 'echo <token> > /cfg/panel-token && sync && reboot'
```

`install.sh` puts the PC's SSH key (`~/.ssh/id_ed25519.pub`) on the tablet,
so that the person who installs can log in (`--no-key`: no key). Before Sean
gives a tablet to another person, he tells them two things, and they agree:

1. Sean can push software updates to the tablet.
2. When Sean is on their Wi-Fi network, he can log in to the tablet.

### How the tablet gets to FEL

FEL is the USB mode of the A23 boot ROM. It loads code into RAM from the PC,
and it does not need the NAND. `install.sh` finds the tablet in one of these
states:

| The tablet runs | How it gets to FEL |
|---|---|
| Android (factory) | `adb reboot efex` |
| This image | `--from-ssh`: it erases the SPL, then restarts. With no SPL, the boot ROM goes to FEL. |
| Nothing (an erased NAND, or a failed install) | It goes to FEL at power-on. Hold the power button for 3 s. |

The tablet has no volume button, so a button cannot select FEL.

## What install.sh does

1. It loads U-Boot, the kernel and the install initramfs into RAM over FEL.
2. U-Boot (`uboot/fel-install.cmd`) erases all of the NAND. From Android,
   it uses `nand scrub` on each block but the factory bad blocks
   (REQ-NETTHINGS-009): the data of the Android NAND driver fails mainline
   ECC, so a normal erase skips those blocks as bad. `install.sh` reads the
   factory bad blocks from Android's log. Android writes those lines only
   when it starts, and the log keeps only its newest lines. If the lines
   are gone, `install.sh` stops: restart Android (`adb reboot`), or give
   `--chip` and `--bad-blocks "N ..."` (an empty string means none). A
   tablet that runs this image gets `nand erase.chip`, which keeps every
   bad-block marker.
3. The install Linux (`initramfs/nt-install`) does these steps:
   - It writes kernel-a, the boot scripts and U-Boot, and reads each one
     back.
   - It formats the UBI partition and makes the settings volume.
   - It writes the SPL last, and checks it with `verify-boot0`.
   - It shows one box for each step on the screen, and sends each step on
     the USB serial line.
4. The tablet restarts from its NAND.

If a step fails, the tablet stops and shows a red box. The SPL is last, so
the tablet still goes to FEL at power-on, and `install.sh` can run again.

## NAND chips

NetThings tablets have different NAND chips. One image runs on each chip in
this table (REQ-NETTHINGS-008). `install.sh` finds the chip from Android's
log ("Nand flash chip id is: ..."), or from the image over SSH. From FEL
only, give `--chip`.

| Name | Part | ID | Page + OOB | Block | ECC (bits / 1024 B) | Tablets |
|---|---|---|---|---|---|---|
| cbada | Micron MT29F32G08CBADA, 20 nm | 2c 44 44 4b a9 | 8192 + 744 | 2 MiB | 40 | tablet 2 |
| cbaca | Micron MT29F32G08CBACA, 25 nm | 2c 68 04 4a a9 | 4096 + 224 | 1 MiB | 28 | tablet 3 |

Each chip has its own SPL and U-Boot (`out/uboot/<chip>/`). The SPL has
the page geometry built in. U-Boot proper has the ECC in its device tree,
and `nt_chip` in its default env. All chips use the same kernel image. Its
FIT has one configuration `conf-<chip>`, with a device tree, for each chip.
`boot.cmd` boots `conf-${nt_chip}`. The ECC is the most
that fits the OOB: steps x (strength x 14 / 8 + 4) <= OOB.

SLC mode (UBI) writes only the lower page of each MLC page pair. Kernel
patch 0002 has the pairing table for each chip. The two chips pair their
pages differently:

- cbada: lower 0,1 with upper 6,7. Lower 4m,4m+1 with upper 4m+6,4m+7.
- cbaca: lower 0,1 with upper 4,5. Lower 2,3 with upper 8,9. Lower
  4m+2,4m+3 with upper 4m+8,4m+9. A program-time test on the chip agrees:
  each lower page takes 1.3 ms or less, and each upper page 1.85 ms or
  more. The safe group is the same set as the
  Allwinner BSP's Micron LSB-page function (`micron_0x40_is_lsb_page`).

### Add a NAND chip

1. Read the chip ID from Android (`adb shell dmesg | grep "chip id"`), and
   its geometry from the Allwinner BSP table (`rawnand_ids.c` in an
   Allwinner kernel tree) or from the datasheet.
2. Add a line to `CHIPS` in `uboot/build-uboot.sh`. Use the largest ECC
   strength that fits the OOB.
3. Add the ID to `install.sh` and to `nand_chip` in `initramfs/nt-nand`,
   and a device tree to `initramfs/build-initramfs.sh` and `mkfit.sh`.
4. Add the pairing table to kernel patch 0002, and check it on the chip.
5. Test in RAM over FEL before the install: `nand info` in U-Boot, and
   `/proc/mtd` in Linux.

### Tablets that still run Android: resets

Allwinner's boot1 (Android's bootloader) checks the battery at each start.
With a gauge under 1 % and a battery under 3.5 V, it turns the tablet off,
even on USB power. Then only a cable replug starts it again. If the PMIC
register 0x0F does not hold 0x0e ("the system ran before"), boot1 stops at
the charging screen. Android's own `adb reboot` sets 0x0F. A reset from FEL
or from U-Boot does not.

So, while Android is on the NAND, do not reset the tablet from FEL or
U-Boot unless 0x0F = 0x0e and the battery has charge. Do not turn off
Android's screen (`input keyevent 26`): its USB stops in suspend. With the
screen at full brightness, the PC's USB port (500 mA) does not give
enough current to charge the battery. After the install erases boot0, each reset goes to FEL, and the
battery check is gone.

## NAND layout

| Offset | Size | Name | Content |
|---|---|---|---|
| 0x0000000 | 4 MiB | spl | The SPL as boot0: 8 copies, raw page+OOB (`tools/mkboot0-8copies.sh`) |
| 0x0400000 | 2 MiB | env | The U-Boot env (the trial count) |
| 0x0600000 | 2 MiB | env-redund | The second env copy |
| 0x0800000 | 2 MiB | uboot | `u-boot.img` |
| 0x0A00000 | 2 MiB | script | `boot.scr` (`uboot/boot.cmd`) |
| 0x0C00000 | 2 MiB | uboot-redund | `u-boot.img` |
| 0x0E00000 | 2 MiB | script-redund | `boot.scr` |
| 0x1000000 | 32 MiB | kernel-a | The known-good kernel: a FIT image (zImage, device tree, initramfs) |
| 0x3000000 | 32 MiB | kernel-b | A trial kernel, or erased |
| 0x5000000 | 2008 MiB | ubi | UBI, SLC mode. The volume `cfg` (32 MiB) holds the settings. |

All parts but the SPL use the hardware BCH ECC of the chip (see NAND
chips), with no randomizer. The SPL finds this ECC by itself. The device
tree (`dts/nand.dtsi`) gives Linux the same partitions. The offsets are
the same for each chip. On cbaca, block 12 (0xC00000, in uboot-redund) is a
factory bad block. `nandwrite` skips it, so that U-Boot copy goes to the
next block. The SPL reads the second copy at 0xC00000 with no bad-block
check, so on that tablet only the first U-Boot copy can start.

## The settings (/cfg)

| File | Content | Written by |
|---|---|---|
| `wifi.conf`, `wifi.ssid` | The Wi-Fi network (wpa_supplicant) | The Wi-Fi setup screen (`wifi-apply` writes them, `wifi-forget` removes them) |
| `panel-url` | The panel's server. Default: https://home.seanmizen.com | SSH |
| `panel-token` | The kiosk token. With no token, the panel shows the public view. | SSH |
| `ssh/authorized_keys` | The SSH keys for root | `install.sh`, SSH |
| `ssh/dropbear_ed25519_host_key` | The tablet's own host key (REQ-NETTHINGS-003) | `init`, at the first boot |
| `update-pending` | The version that the tablet installed and restarted for | `nt-update` |
| `update-failed` | The versions whose trial boot failed, one on each line. The tablet does not install them again. | `nt-update` |
| `update-off` | When the file is there, the tablet checks for no update | SSH |
| `panel-flags.json` | The last good copy of the tablet's flags (REQ-HOUSE-031) | The panel |
| `panel-brightness` | The screen brightness step, 1 to 5 (REQ-HOUSE-033). With no file, the kernel default stays. | The panel (Settings, Brightness) |
| `sensors.json` | The tablet's own sensors: ids, names, the tablet address in their webhooks (REQ-HOUSE-034) | The panel, only on a change |
| `sensor-history.bin` | 48 h of sensor readings (REQ-HOUSE-038) | The panel, at most once each 5 minutes |
| `last-boot.log` | The kernel log and the end of the panel log of this start, at most 64 KB (REQ-NETTHINGS-021) | init, once, 60 s after the start |
| `prev-boot.log` | `last-boot.log` of the start before. It can show why a tablet turned off or restarted. | init, a move before the write of `last-boot.log` |

A long press (2 s) on the status corner of the panel opens the Wi-Fi
setup. The setup also opens by itself when the tablet has no network.

To forget the saved network, open the Wi-Fi setup and tap Forget on the
first row. Then tap Forget again to confirm. The panel runs `wifi-forget`
(REQ-NETTHINGS-012). The script stops Wi-Fi and removes `/cfg/wifi.conf`,
`/cfg/wifi.ssid` and `/etc/wpa.conf`. It writes `none` to
`/tmp/wifi-state` and its result to `/tmp/wifi-forget.result`. At the next
start, the tablet has no network, so the setup opens by itself.

## Sensors: sensor-net

The panel's "Add sensor" runs `sensor-net` (REQ-NETTHINGS-019). The panel
README and `apps/house/panel/SHELLY.md` tell the flow.

- `sensor-net setup SSID REQUESTS` stops the home Wi-Fi, joins the open
  setup network of a Shelly H&T Gen3, and sends each line of REQUESTS
  (JSON-RPC) to the sensor with busybox wget. Then it joins
  `/etc/wpa.conf` again, and asks DHCP for the old address (`udhcpc -r`).
  It writes its steps to `/tmp/sensor-net.result`.
- `sensor-net send ADDRESS REQUESTS` sends REQUESTS to a sensor on the
  home network. It writes `ok` or `fail <n>` to `/tmp/sensor-send.result`.

On the setup network, udhcpc runs `sensor-net` as its script. It sets the
address only, so the route, DNS and `/tmp/wifi-ip` stay. REQUESTS holds
the home Wi-Fi password: the script removes it at the end. The panel
receives the readings on TCP port 8780. The image has no firewall, and
nothing else uses the port.

## Updates: kernel-a and kernel-b

A new image goes to kernel-b. The env must be erased too, so that the trial
count starts at 0. `update.sh HOST` does this over SSH, then waits for the
trial boot and shows the promote:

```bash
./update.sh netthings-aaaa.local     # or the address
```

The tablet also gets updates by itself (see "Updates the tablet gets by
itself"). `boot.cmd` boots kernel-b as
a trial, at most 2 times, with the watchdog on (REQ-NETTHINGS-004). When the
panel's server answers, `nt-promote` copies kernel-b to kernel-a. With no
answer in 3 minutes, the tablet restarts. After 2 failed trials it boots
kernel-a again.

The boot script is part of each image (`/etc/boot.scr`). After a normal
boot of kernel-a, `nt-bootscr` writes it to `script-redund` and then to
`script` when they hold a different script (REQ-NETTHINGS-006). So test a
change to `boot.cmd` over FEL (`uboot/fel-nandboot.cmd`) before it goes to
a tablet: a bad boot script stops each later boot.

## The clock

The RTC keeps the time on the battery. At each DHCP bind and at each
update check, `nt-clock` reads the `Date` header of `http://seanmizen.com/`.
When the clock is more than 60 s off, it sets the clock and writes it to
the RTC (`hwclock -w`). A missing or bad header changes nothing
(REQ-NETTHINGS-022). Test it on the PC:

```bash
tools/test-nt-clock.sh
```

It needs `busybox` and `python3`.

## The panel watchdog

init starts the panel with `nt-panel run`, and the panel watchdog with
`nt-panel watch` (`initramfs/nt-panel`, REQ-NETTHINGS-024):

- The panel writes `<pid> <counter> <step>` to `/tmp/panel-alive`. The
  counter goes up each second on each screen (REQ-HOUSE-057).
- The watchdog reads the line each 10 s. When the pid and the counter do
  not change for 6 reads (60 s), it sends SIGKILL to the panel, and
  writes one line to `/tmp/panel.log`, for example
  `2026-12-12 21:15:40 nt-panel: no heartbeat in 6 reads, each 10 s apart (last step: fetch-dashboard): SIGKILL 812`.
- `nt-panel run` starts the panel again 2 s after each exit. It counts
  the restarts since the start in `/tmp/panel-restarts`, and writes the
  reason of the last one to `/tmp/panel-last-restart`:
  `hang-<step>`, `exit-<code>` or `signal-<number>` (REQ-NETTHINGS-026).
  Both files are in RAM: a reboot clears them, and /cfg gets no write.

The watchdog counts its reads, and never uses the clock: `nt-clock` can
move the clock by hours. The hardware watchdog (busybox `watchdog` in
init) is for a kernel lockup only. Each HTTP call of the panel stops
after 20 s (REQ-HOUSE-056), so a bad network gives "stale" on the screen,
and the watchdog is the last line of defence. Test it on the PC:

```bash
tools/test-nt-panel.sh
```

It needs `busybox`.

## Updates the tablet gets by itself

A tablet in another house is behind that house's router, so Sean cannot
SSH to it. The tablet gets each new release by itself
(REQ-NETTHINGS-013 to REQ-NETTHINGS-017, REQ-NETTHINGS-023):

1. After a normal boot of kernel-a, `nt-update daemon` waits for the
   panel's server to answer. 2 min later it checks. Then it checks each
   15 min at fixed times of the clock (REQ-NETTHINGS-027). The tablet id
   as a hex number gives the minute (id mod 15) and the second
   (id / 15 mod 60): for example, a tablet checks at :10:32, :25:32,
   :40:32 and :55:32 each hour. The daemon calculates the next time from
   the clock each time and sleeps at most 60 s at once, so the checks do
   not drift, and a clock step moves them to the next slot with no burst.
   `nt-update next-slot` shows the next time. Before `nt-clock` sets the
   clock (`/tmp/clock-ok`), the daemon checks each 1 h, and each check
   runs `nt-clock`. A trial boot does not check.
2. A check is one GET of `<panel-url>/api/house/netthings/latest?format=text`.
   house-be gives the newest `netthings-vX.Y.Z` GitHub Release
   (REQ-HOUSE-025). The check sends `&id=<id>&version=<version>`, so the
   devices page lists each tablet (REQ-NETTHINGS-018, REQ-HOUSE-028).
   It sends the health report too: `&up=<s>&pr=<n>&why=<reason>`, the
   seconds since the start, the panel restarts since then, and the reason
   of the last one (REQ-NETTHINGS-025, REQ-HOUSE-058). The tablet compares the version with its own (in RAM),
   and stops when the version is not newer, or is in
   `/cfg/update-failed`.
3. `nt-sig` checks the ed25519 signature of the statement (version, size,
   SHA-256) with the public key in the image (`/etc/netthings-update.pub`).
   Then the tablet installs the release only at night (see "The night
   window"). Else it waits for a check in the window. That check gets
   the manifest again, so the tablet installs the newest release.
4. The tablet downloads `kernel.itb` to `/tmp` (RAM), and checks its size,
   its SHA-256 and the FIT header.
5. It does the steps of `update.sh`: it writes kernel-b and reads it back,
   erases env and env-redund, writes the version to
   `/cfg/update-pending`, and restarts.
6. kernel-b boots as a trial. The trial passes when the server answers and
   `nt-update selftest` passes. Then `nt-promote` makes it kernel-a.
7. At the next normal boot, `nt-update` reads `/cfg/update-pending`. When
   the old version runs, the trial failed: the version goes in
   `/cfg/update-failed`, and the tablet erases kernel-b.

A failed download, a bad signature or a failed write changes nothing:
kernel-a stays. On a tablet, `nt-update status` shows the state, and
`nt-update check` checks now (it installs only in the night window).
`nt-update check now` installs a newer release at any time. The log is in
`/tmp/initlog`.

### The night window

An install restarts the tablet, so a tablet installs a release only from
02:00 to 05:00 UK time (REQ-NETTHINGS-023). The image has no time zone
data: `nt-update` calculates GMT, or BST from 01:00 UTC on the last
Sunday of March to 01:00 UTC on the last Sunday of October
(`nt-update uk-hour` shows the UK hour). With a check each 15 min, each
night has 12 checks in the window.

The tablet installs at night only when `nt-clock` got a good `Date`
header in this start: `nt-clock` writes `/tmp/clock-ok`. With no such
file, the clock can be wrong, and a release that is not urgent waits.

An urgent release installs at the next check, at any time and with any
clock. `release.sh --urgent` signs the statement plus the line
`urgent 1` (`kernel.itb.urgent.sig`), and house-be gives that signature
as the manifest line `urgent-sig`. The tablet checks it with the release
key, so only Sean can make a release urgent. A bad or missing
`urgent-sig` makes the release not urgent. Tablets from before v0.1.11
do not read the line: they install each release at their next check.

Tablets with an image from before this change (v0.1.4 and older) have no
`nt-update`. Give them one update with `update.sh` or `install.sh`.

### The release key

The private key signs each release. It is only on Sean's PC:
`~/netthings-linux/secrets/netthings-update.key` (mode 600). It is never
in the repo and never on a tablet. Keep a backup of it off the PC: a
new key needs a new image on each tablet by hand. The public key is
`netthings-update.pub` in this folder, and `build.sh` puts it in each
image. An image with no public key checks no update.

Make the key once:

```bash
yarn netthings:release --make-key
```

Then commit `utils/netthings/netthings-update.pub`, and merge it to `main`.

### Publish an update

On `main`, with no changes, the same as `origin/main`:

```bash
yarn netthings:release v0.1.5          # show what it does, change nothing
yarn netthings:release v0.1.5 --yes    # tag, build, sign, publish
yarn netthings:release v0.1.5 --urgent --yes   # the same, urgent
```

The script makes the tag `netthings-v0.1.5`, builds at the tag into
`~/.cache/netthings/out-release-v0.1.5`, signs, pushes the tag, and makes
the GitHub Release with `kernel.itb` and `kernel.itb.sig`. The release is
not "Latest" on GitHub. Other pushes to `main` or `release` make no
tablet update. Each tablet installs the release in the next night window
(02:00 to 05:00 UK time). With `--urgent`, each tablet installs it at its
next check, within about 70 min, at any time of day. The
devices page of the house dashboard shows the version of each tablet that
has a token (REQ-HOUSE-026).

### Stop an update

- All tablets: make the release a pre-release
  (`gh release edit netthings-v0.1.5 --prerelease`) or delete it. house-be
  then gives the release before it, within 10 minutes. A tablet that has
  the version already keeps it: the tablets never install an older
  version. To go back, publish a new version with the old code.
- One tablet: `ssh root@<tablet> 'touch /cfg/update-off && sync'`. Remove
  the file to start again. Use it on a tablet that Sean tests on.
- A version that fails its trial goes back to kernel-a by itself, and the
  tablet does not install it again. To let a tablet try it again, remove
  its line from `/cfg/update-failed`.

### Test nt-update on the PC

```bash
tools/test-nt-update.sh
```

It runs `nt-update` with busybox in a fake root, with stub NAND functions,
a local HTTP server, and a test key that it makes for the run. It needs
`busybox`, `zig`, `openssl` and `python3`.

### Rescue: the tablet stops at the U-Boot prompt

The screen shows `No ethernet found` and `pxelinux.cfg` lines, then `=>`.
U-Boot did not run the NAND boot script, or no kernel loaded. To repair it
with no FEL:

1. `build.sh` makes `~/.cache/netthings/out/uboot/sd-rescue.scr`. Copy it
   as `boot.scr` to a microSD card with one FAT32 partition (a new card of
   32 GB or less is FAT32).
2. Put the card in the tablet and power it (or hold the power button 10 s,
   then 3 s).
3. The script erases `env`, `env-redund` and `kernel-b`, then restarts.
   kernel-a boots. Take the card out.

## The register and the flags of each tablet

Each tablet has an id: the last 4 hex digits of its Wi-Fi MAC address
(the name `netthings-<id>`). Each update check sends the id and the
version (REQ-NETTHINGS-018). The devices page of the house dashboard lists
each tablet that checked in, with or without a token (REQ-HOUSE-028).
The list shows the newest health report of each tablet too: the uptime,
the panel restarts and the last restart reason (REQ-HOUSE-059).

On the devices page, Sean gives each tablet a label and flags
(REQ-HOUSE-029). They are in the house-be database only, never in git: the
repo is public. The panel reads its flags at the start and then each
hour, over TLS that it checks (REQ-HOUSE-031). `nt-update` reads no flags,
because busybox wget does not check the certificate. One image has all
features: a flag only turns on code that is in the image. To add a flag,
see the comment at the top of `apps/house/panel/src/flags.zig`.

## Power: after a power cut

The AXP223 power chip starts the tablet when wall or USB power comes on,
but only when the chip is off (REQ-NETTHINGS-011). The device tree sets
two battery values:

- Voff 3.3 V (register 0x31), as Android had it. On battery only, the chip
  turns the tablet off at 3.3 V. Then power that comes back starts it. With
  the chip default (2.9 V), the battery can sag until the SoC stops while
  the chip stays on. A plug-in then does not start the tablet, and only a
  3 s press of the power button does.
- Charge current 450 mA (register 0x33). A weak USB source can then still
  charge the battery.

To see the values on a tablet: `cat /sys/class/power_supply/axp20x-battery/voltage_min`
(3300000) and `.../constant_charge_current` (450000).

## Screen brightness

The LCD has a PWM backlight. The image needs no kernel or device tree
change for it. The device tree (`dts/netthings.dts`, node `backlight`)
has `compatible = "pwm-backlight"` on PWM 0 (`1c21400.pwm`, period 50 us,
inverse polarity). Its `brightness-levels` are 0, 10, 20 ... 100 % duty,
and `default-brightness-level` is 8. The kernel shows it in sysfs:

- `/sys/class/backlight/backlight/max_brightness`: 10.
- `/sys/class/backlight/backlight/brightness`: 0 to 10. 0 is dark. 8 at
  the start.

A write to `brightness` changes the PWM duty at once (for example 3 gives
15 000 ns of 50 000 ns). To see the duty:
`grep pwm-0 /sys/kernel/debug/pwm`. The panel menu has 5 steps, 2, 4, 6,
8 and 10, so the lowest step is never dark (REQ-HOUSE-033). The panel
keeps the step in `/cfg/panel-brightness` and sets it at the start.

## Known faults (read before you change the kernel or U-Boot)

- **U-Boot needs `CONFIG_DM_MTD`.** Without it the sunxi_nand bind fails,
  the driver-model scan fails, and U-Boot stops before its console, with no
  output. `build-uboot.sh` checks it.
- **The NAND controller's internal DMA corrupts reads on the A23.** About 1
  page in 800 has 8 wrong bytes (one word dropped, the next one repeated),
  with no ECC error. `kernel/patches/0003-sunxi-nand-no-mdma.patch` turns it
  off (PIO reads, about 4.3 MB/s). The NAND node in the device tree must
  have no `dmas` property.
- **SLC mode needs the Micron pairing scheme of the chip**
  (`kernel/patches/0002-micron-mlc-pairing.patch`). MLC pages in pairs lose
  data at a power cut, so UBI uses only the safe page of each pair.
- **UBIFS needs the `zstd` and `deflate` modules.** `modprobe` does not find
  them from the symbols, so `build-initramfs.sh` names them.
- **Do not use kexec on this tablet.** It stops the Wi-Fi and the USB
  gadget. Change kernels with a restart, or over FEL.
- **`sunxi-fel` must not get `/dev/null` as a file.** It refuses the file,
  and FEL then stays stuck until a power cycle.
- **`saveenv` saves every U-Boot variable.** `boot.cmd` must clear
  `nt_scr_done` before `saveenv`. With the flag in the env, the next boot
  does not run the boot script and stops at the U-Boot prompt.
- **The rtl8xxxu driver finds no networks after its first load.** `init`
  loads it again, with `dma_aggregation=1`.

## Find a tablet (mDNS)

Each tablet answers mDNS for two names (REQ-NETTHINGS-005):

- `<name>.local` (for example `netthings-aaaa.local`), with `_ssh._tcp`.
  Sean uses this name.
- `wall-tablet.local`, with `_http._tcp` on port 80. Neighbours use this
  name. The tablet announces `_http._tcp` only while a program listens on
  TCP port 80, so a browser finds no service before the tablet has a web
  page.

The responder is `mdnsd-nt`, a static Zig program.

```bash
ssh root@netthings-aaaa.local     # macOS, Linux with avahi/nss-mdns, Windows 10+
dns-sd -B _ssh._tcp               # macOS: list the tablets
avahi-browse -rt _ssh._tcp        # Linux: list the tablets, with addresses
avahi-browse -rt _http._tcp       # Linux: list the tablet web pages
```

Each name probes by itself (REQ-NETTHINGS-020). If an other device has a name, the tablet uses
`<name>-2` (then `-3`, and so on) for that name only. Two tablets on one
network are `wall-tablet.local` and `wall-tablet-2.local`. The names in use
are in `/tmp/mdns-names` on the tablet, one line for each name that passed
its probes: `<name> <name in use>`, for example `wall-tablet wall-tablet-2`.
The panel can read this file to show the real name. The log is
`/tmp/mdns.log`. From a second tablet, `mdnsd-nt -q <name>.local` and
`mdnsd-nt -b _ssh._tcp` send one question and show the answers.

WSL in NAT mode gets no mDNS. From WSL, use the Windows side
(`ssh.exe root@<name>.local`) or the address.

## Files

| Path | Content |
|---|---|
| `build.sh` | Builds everything into `~/.cache/netthings/out` |
| `install.sh` | Installs one tablet |
| `update.sh` | Puts a new image on a running tablet over SSH (a trial boot) |
| `release.sh` | Publishes a signed release that the tablets install by themselves (`yarn netthings:release`) |
| `netthings-update.pub` | The public key of the release key (made by `release.sh --make-key`) |
| `nt-sig/` | The ed25519 signature check of the tablet (Zig) |
| `kernel/` | Linux 6.12.118: Debian's armmp config, the bootmap boot screen, the patches |
| `uboot/` | U-Boot v2026.04 for the NAND boot, `boot.cmd`, `fel-install.cmd`, the boot0 tools |
| `dts/` | The device tree: `netthings.dts` (the board) and `nand.dtsi` (the NAND) |
| `initramfs/` | `init`, the installer (`nt-install`), `nt-promote`, `nt-bootscr`, `nt-update`, `nt-panel`, `wifi-apply`, `wifi-forget` |
| `bootmapd-nt/` | The boot screen's step boxes (uses `utils/bootmap`) |
| `mdnsd-nt/` | The mDNS responder (REQ-NETTHINGS-005) |
| `tools/` | The touch firmware, the WSL USB catcher, the udev rules, the PC tests of `nt-update`, `nt-clock` and `nt-panel` |
| `requirements/` | REQ-NETTHINGS |

For FEL tests, `uboot/fel-nandtest.cmd` reads each NAND part and checks it,
with no writes. `uboot/fel-nandboot.cmd` boots from the NAND by way of FEL.
