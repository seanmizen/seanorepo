# NetThings boot script for the internal NAND. build-in-docker.sh makes
# boot.scr from it (comment lines are removed first). U-Boot reads it from
# 0xA00000 (copy at 0xE00000); see README.md for the layout.
#
# kernel-a (0x1000000) holds the known-good kernel, kernel-b (0x3000000) a
# trial kernel. Each slot holds one FIT image (zImage + board.dtb + initrd,
# crc32 per part) made by mkfit.sh. A trial is pending when kernel-b holds a
# FIT. It boots at most twice (counter "tries" in the U-Boot env in NAND,
# 0x400000 and copy 0x600000), with the hardware watchdog armed, like
# sd-boot.cmd. Linux must then promote it (copy to kernel-a, erase
# kernel-b, reset the env) or erase it. nt.boot tells Linux which case ran:
#   nand     = kernel-a, normal boot
#   try      = kernel-b, trial boot
#   fallback = kernel-b, because kernel-a did not load (do not erase b!)
setenv nt_scr_done 1
# The last step when nothing boots (REQ-NETTHINGS-010). U-Boot's default env
# has it too. A saved env from an older U-Boot does not, so it is set here.
setenv nt_fel 'echo "netthings: nothing to boot: go to FEL"; mw.l 0x01c20cb8 0; dcache off; icache off; go 0xffff0020'
setenv nt_kernel_a 0x1000000
setenv nt_kernel_b 0x3000000
setenv nt_fit 0x44000000
# The FIT has one configuration per NAND chip (mkfit.sh, REQ-NETTHINGS-008).
# nt_chip is in U-Boot's default env (build-uboot.sh). A U-Boot without it is
# a cbada build. An older FIT has only its default configuration: then the
# second bootm boots that.
if test -z "${nt_chip}"; then setenv nt_chip cbada; fi
setenv nt_bootm 'bootm ${nt_fit}#conf-${nt_chip}; bootm ${nt_fit}'
setenv nt_args console=tty0 loglevel=4 vt.global_cursor_default=0 rdinit=/init clk_ignore_unused regulator_ignore_unused nt.gadget=serial
# Read the first page, take the FIT size from its header, read the rest,
# check all hashes. Fails on an erased slot or a corrupt image.
setenv nt_load 'nand read ${nt_fit} ${nt_slot} 0x2000 && fdt addr -q ${nt_fit} && fdt header get nt_size totalsize && nand read ${nt_fit} ${nt_slot} ${nt_size} && iminfo ${nt_fit}'
setenv nt_slot ${nt_kernel_a}
setenv mode nand
if nand read ${nt_fit} ${nt_kernel_b} 0x2000 && fdt addr -q ${nt_fit}; then
	if test -z "${tries}"; then setenv tries 0; fi
	if test ${tries} -lt 2; then
		setexpr tries ${tries} + 1
		# No trial if the counter cannot be stored: it could never stop.
		# saveenv stores every variable. nt_scr_done must not go into the
		# env: with it, nt_nandboot does not run this script at the next
		# boot, and the tablet stops at the U-Boot prompt (REQ-NETTHINGS-004).
		setenv nt_scr_done
		if saveenv; then
			setenv nt_scr_done 1
			setenv nt_slot ${nt_kernel_b}
			setenv mode try
			# A23 watchdog (0x01c20ca0): CFG = whole-system reset, MODE = 16 s + enable.
			mw.l 0x01c20cb4 1
			mw.l 0x01c20cb8 0xb1
			echo "netthings: trial boot ${tries} of 2"
		else
			setenv nt_scr_done 1
			echo "netthings: saveenv failed: no trial boot"
		fi
	fi
fi
if run nt_load; then
	setenv bootargs ${nt_args} nt.boot=${mode}
	run nt_bootm
fi
if test "${mode}" = try; then
	# Trial image did not load: disarm the watchdog, boot kernel-a.
	mw.l 0x01c20cb8 0
	echo "netthings: kernel-b did not load: boot kernel-a"
	setenv nt_slot ${nt_kernel_a}
	setenv mode nand
	if run nt_load; then
		setenv bootargs ${nt_args} nt.boot=${mode}
		run nt_bootm
	fi
fi
echo "netthings: kernel-a did not load: try kernel-b"
setenv nt_slot ${nt_kernel_b}
if run nt_load; then
	setenv bootargs ${nt_args} nt.boot=fallback
	run nt_bootm
fi
echo "netthings: no kernel in NAND loaded"
# No SD rescue here: a tablet with a rescue card boots it from its own SPL.
run nt_fel
