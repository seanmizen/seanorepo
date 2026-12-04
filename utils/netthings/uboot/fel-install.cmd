# The install, part 1 (REQ-NETTHINGS-002). install.sh loads this script over
# FEL with U-Boot, the kernel, the device tree and the install initramfs.
# It erases the whole NAND with U-Boot, then boots the install Linux, which
# writes the system (initramfs/nt-install).
# install.sh loads a second, small script at 0x43180000 (fel-pre, made at
# install time) that sets the chip values (REQ-NETTHINGS-008):
#   nt_block  the erase block size, nt_end  the chip size,
#   nt_bad    the factory bad blocks (offsets) from Allwinner's Android log.
# With nt_bad set (an install from Android): "nand scrub" of every block but
# the factory bad blocks. Scrub, because the data of Allwinner's NAND driver
# fails mainline ECC and mainline then reads those blocks as bad. The factory
# bad blocks keep their markers: a scrub would remove them for good.
# Without nt_bad (a tablet that runs this image): "nand erase.chip", which
# keeps every bad-block marker.
# The watchdog is off during the erase, and on again (16 s) before Linux
# starts. The result goes to Linux on the command line, as nt.scrub=...
mw.l 0x01c20cb4 0
if iminfo 0x43180000; then source 0x43180000; fi
# If U-Boot cannot read the NAND, erase nothing and go back to FEL. While
# Android's boot0 is on the NAND, a plain reset goes through Allwinner's
# boot1, which turns the tablet off at a battery gauge under 1 % (README.md,
# "Tablets that still run Android: resets"). So: wait until the gauge
# (PMIC register 0xB9) is 5 % or more, or the battery is 3.7 V or more
# (register 0x78 = the high 8 bits of 12, 1.1 mV per step: 0xd2 = 3.7 V).
# Then set PMIC register 0x0F = 0x0e (as Allwinner's
# restart does), set the RTC FEL flag, then reset. The PMIC (AXP223) is on
# the RSB bus at 0x01f03400, runtime address 0x2d.
setenv pmicgo 'setexpr.l c *0x01f03400 \| 0x80; mw.l 0x01f03400 ${c}; sleep 0.05'
setenv pmicrd 'mw.l 0x01f0340c 0xffffffff; mw.l 0x01f03430 0x002d0000; mw.l 0x01f03410 ${pr}; mw.l 0x01f0342c 0x8b; run pmicgo; setexpr.l pv *0x01f0341c \& 0xff'
setenv pmicwr 'mw.l 0x01f0340c 0xffffffff; mw.l 0x01f03430 0x002d0000; mw.l 0x01f03410 ${pr}; mw.l 0x01f0341c ${pw}; mw.l 0x01f0342c 0x4e; run pmicgo'
setenv nt_batok 'setenv pr 0xb9; run pmicrd; setexpr pp ${pv} \& 0x7f; setenv pr 0x78; run pmicrd; setenv bok 0; if itest ${pp} -ge 5; then setenv bok 1; fi; if itest ${pv} -ge 0xd2; then setenv bok 1; fi'
setenv nt_to_fel 'run nt_batok; while itest ${bok} -eq 0; do echo "netthings: battery 0x${pp} %, 0x${pv}: wait 60 s"; sleep 60; run nt_batok; done; setenv pr 0x0f; setenv pw 0x0e; run pmicwr; mw.l 0x01f00108 0x5aa5a55a; sleep 1; reset'
setenv r info
if nand info; then setenv r ${r}:ok; else
	echo "netthings: U-Boot cannot read this NAND: nothing erased, back to FEL"
	run nt_to_fel
fi
if test -n "${nt_erase}" && test "${nt_erase}" = keep-bad; then
	setenv ok ok
	setenv o 0
	for b in ${nt_bad} ${nt_end}; do
		setexpr n ${b} - ${o}
		if itest ${n} -gt 0; then
			if nand scrub -y ${o} ${n}; then echo "scrub ${o} +${n}: ok"; else setenv ok FAIL; fi
		fi
		setexpr o ${b} + ${nt_block}
	done
	setenv r ${r},scrub-keep:${ok}
elif nand erase.chip; then
	setenv r ${r},erase:ok
else
	setenv r ${r},erase:FAIL
fi
mw.l 0x01c20cb4 1
mw.l 0x01c20cb8 0xb1
echo "nt.scrub=${r}"
setenv bootargs console=tty0 loglevel=4 vt.global_cursor_default=0 rdinit=/init clk_ignore_unused regulator_ignore_unused nt.gadget=serial nt.install nt.scrub=${r}
bootz 0x42000000 0x43300000 0x43000000
