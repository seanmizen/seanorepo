# FEL test of the whole NAND boot chain after U-Boot proper (boot.scr,
# kernel slots). Load only this U-Boot and this script:
#   sunxi-fel uboot out/u-boot-sunxi-with-spl.bin write 0x43100000 out/fel-nandboot.scr
# Note: in a FEL boot the env lives in FAT on the SD card, not in NAND.
# With no SD card saveenv fails, so boot.scr never starts a trial boot here.
run nt_nandboot
