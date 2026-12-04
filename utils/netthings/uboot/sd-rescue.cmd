# SD rescue for a NAND tablet that stops at the U-Boot prompt
# (REQ-NETTHINGS-004). Copy sd-rescue.scr as boot.scr to the first
# partition (FAT32) of a microSD card, put the card in the tablet, and
# power it. The boot ROM finds no SPL on the card and boots the NAND.
# When the NAND boot script does not run, distro_bootcmd finds this file
# on mmc0 and runs it.
#
# It erases the U-Boot env (env, env-redund) and the trial slot (kernel-b),
# then restarts. kernel-a, U-Boot, the boot scripts and /cfg do not change.
# Take the card out after the restart.
echo "netthings rescue: erase env, env-redund and kernel-b"
nand erase 0x400000 0x400000
nand erase 0x3000000 0x2000000
echo "netthings rescue: done. Take out the card. Restart in 5 s."
sleep 5
reset
