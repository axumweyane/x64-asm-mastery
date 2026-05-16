include ../common.mk

QEMU ?= qemu-system-i386

TARGETS := boot.bin boot_hard.bin

.PHONY: all clean test run run-hard

all: $(TARGETS)

boot.bin: boot.asm
	$(NASM) $(NASMFLAGS_BIN) $< -o $@

boot_hard.bin: challenge.asm
	$(NASM) $(NASMFLAGS_BIN) $< -o $@

# Headless boot: pipes serial to stdout if BIOS supports it (most don't for
# graphics-mode output). Mostly used by test.sh to confirm the BIOS accepts
# the image and reaches the boot vector.
run: boot.bin
	$(QEMU) -nographic -drive format=raw,file=boot.bin

run-hard: boot_hard.bin
	$(QEMU) -drive format=raw,file=boot_hard.bin

test: all
	./test.sh

clean:
	rm -f $(TARGETS)
