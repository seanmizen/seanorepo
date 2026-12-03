# FEL test of this U-Boot against the NAND. Read only: no erase, no write.
# Load like cycle.sh, but with this U-Boot and this script:
#   sunxi-fel uboot out/u-boot-sunxi-with-spl.bin write 0x42000000 zImage
#     write 0x43000000 board.dtb write 0x43300000 initrd.uimg
#     write 0x43100000 out/fel-nandtest.scr
# It reads each region with U-Boot's NAND driver (HW BCH 40/1024, read
# retry), checks each image CRC, then boots the RAM kernel. Results are in
# /proc/cmdline as nt.ubtest=... ("-" = region not checked or empty).
setenv r nand
if nand info; then setenv r ${r}:ok; else setenv r ${r}:FAIL; fi
setenv a 0x44000000
if nand read ${a} 0x800000 0x100000 && iminfo ${a}; then setenv r ${r},uboot:ok; else setenv r ${r},uboot:FAIL; fi
if nand read ${a} 0xc00000 0x100000 && iminfo ${a}; then setenv r ${r},uboot2:ok; else setenv r ${r},uboot2:FAIL; fi
if nand read ${a} 0xa00000 0x2000 && iminfo ${a}; then setenv r ${r},scr:ok; else setenv r ${r},scr:FAIL; fi
if nand read ${a} 0xe00000 0x2000 && iminfo ${a}; then setenv r ${r},scr2:ok; else setenv r ${r},scr2:FAIL; fi
for s in 0x1000000 0x3000000; do
	if nand read ${a} ${s} 0x2000 && fdt addr -q ${a} && fdt header get sz totalsize && nand read ${a} ${s} ${sz} && iminfo ${a}; then setenv r ${r},k${s}:ok; else setenv r ${r},k${s}:-; fi
done
echo "nt.ubtest=${r}"
setenv bootargs console=tty0 loglevel=4 vt.global_cursor_default=0 rdinit=/init clk_ignore_unused regulator_ignore_unused nt.gadget=serial nt.ubtest=${r}
bootz 0x42000000 0x43300000 0x43000000
