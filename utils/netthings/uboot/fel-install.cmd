# The install, part 1 (REQ-NETTHINGS-002). install.sh loads this script over
# FEL with U-Boot, the kernel, the device tree and the install initramfs.
# It erases the whole NAND with U-Boot, then boots the install Linux, which
# writes the system (initramfs/nt-install).
# "nand scrub" also erases the blocks that read as bad: on a factory tablet
# the data of Allwinner's NAND driver fails mainline ECC, so mainline marks
# those blocks bad. The tablets have no factory bad-block markers (each of
# the 2048 blocks reads ff ff raw).
# The watchdog is off during the erase, and on again (16 s) before Linux
# starts. The result goes to Linux on the command line, as nt.scrub=...
mw.l 0x01c20cb4 0
setenv r info
if nand info; then setenv r ${r}:ok; else setenv r ${r}:FAIL; fi
if nand scrub.chip -y; then setenv r ${r},scrub:ok; else setenv r ${r},scrub:FAIL; fi
mw.l 0x01c20cb4 1
mw.l 0x01c20cb8 0xb1
echo "nt.scrub=${r}"
setenv bootargs console=tty0 loglevel=4 vt.global_cursor_default=0 rdinit=/init clk_ignore_unused regulator_ignore_unused nt.gadget=serial nt.install nt.scrub=${r}
bootz 0x42000000 0x43300000 0x43000000
