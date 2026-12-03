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
2. U-Boot (`uboot/fel-install.cmd`) erases all of the NAND, with
   `nand scrub`. The data of the Android NAND driver fails mainline ECC, so
   a normal erase skips those blocks as bad.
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

All parts but the SPL use the hardware BCH ECC, 40 bits for each 1024 bytes,
with no randomizer. The SPL finds this ECC by itself. The device tree
(`dts/nand.dtsi`) gives Linux the same partitions.

## The settings (/cfg)

| File | Content | Written by |
|---|---|---|
| `wifi.conf`, `wifi.ssid` | The Wi-Fi network (wpa_supplicant) | The Wi-Fi setup screen (`wifi-apply`) |
| `panel-url` | The panel's server. Default: https://home.seanmizen.com | SSH |
| `panel-token` | The kiosk token. With no token, the panel shows the public view. | SSH |
| `ssh/authorized_keys` | The SSH keys for root | `install.sh`, SSH |
| `ssh/dropbear_ed25519_host_key` | The tablet's own host key (REQ-NETTHINGS-003) | `init`, at the first boot |

A long press (2 s) on the status corner of the panel opens the Wi-Fi
setup. The setup also opens by itself when the tablet has no network.

## Updates: kernel-a and kernel-b

A new image goes to kernel-b. The env must be erased too, so that the trial
count starts at 0. #1286 adds the update role. `boot.cmd` boots kernel-b as
a trial, at most 2 times, with the watchdog on (REQ-NETTHINGS-004). When the
panel's server answers, `nt-promote` copies kernel-b to kernel-a. With no
answer in 3 minutes, the tablet restarts. After 2 failed trials it boots
kernel-a again.

## Known faults (read before you change the kernel or U-Boot)

- **U-Boot needs `CONFIG_DM_MTD`.** Without it the sunxi_nand bind fails,
  the driver-model scan fails, and U-Boot stops before its console, with no
  output. `build-uboot.sh` checks it.
- **The NAND controller's internal DMA corrupts reads on the A23.** About 1
  page in 800 has 8 wrong bytes (one word dropped, the next one repeated),
  with no ECC error. `kernel/patches/0003-sunxi-nand-no-mdma.patch` turns it
  off (PIO reads, about 4.3 MB/s). The NAND node in the device tree must
  have no `dmas` property.
- **SLC mode needs the Micron pairing scheme**
  (`kernel/patches/0002-micron-20nm-pairing.patch`). MLC pages in pairs lose
  data at a power cut, so UBI uses only the safe page of each pair.
- **UBIFS needs the `zstd` and `deflate` modules.** `modprobe` does not find
  them from the symbols, so `build-initramfs.sh` names them.
- **Do not use kexec on this tablet.** It stops the Wi-Fi and the USB
  gadget. Change kernels with a restart, or over FEL.
- **`sunxi-fel` must not get `/dev/null` as a file.** It refuses the file,
  and FEL then stays stuck until a power cycle.
- **The rtl8xxxu driver finds no networks after its first load.** `init`
  loads it again, with `dma_aggregation=1`.

## Files

| Path | Content |
|---|---|
| `build.sh` | Builds everything into `~/.cache/netthings/out` |
| `install.sh` | Installs one tablet |
| `kernel/` | Linux 6.12.118: Debian's armmp config, the bootmap boot screen, the patches |
| `uboot/` | U-Boot v2026.04 for the NAND boot, `boot.cmd`, `fel-install.cmd`, the boot0 tools |
| `dts/` | The device tree: `netthings.dts` (the board) and `nand.dtsi` (the NAND) |
| `initramfs/` | `init`, the installer (`nt-install`), `nt-promote`, `wifi-apply` |
| `bootmapd-nt/` | The boot screen's step boxes (uses `utils/bootmap`) |
| `tools/` | The touch firmware, the WSL USB catcher, the udev rules |
| `requirements/` | REQ-NETTHINGS |

For FEL tests, `uboot/fel-nandtest.cmd` reads each NAND part and checks it,
with no writes. `uboot/fel-nandboot.cmd` boots from the NAND by way of FEL.
