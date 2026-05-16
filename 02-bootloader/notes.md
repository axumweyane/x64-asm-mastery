# Lecture 02 — notes for GDB / QEMU

## Debugging a 16-bit boot sector

QEMU runs in real mode for the first few instructions of any BIOS boot.
We can attach GDB to it:

```bash
# terminal 1
qemu-system-i386 -drive format=raw,file=boot.bin -S -gdb tcp::1234

# terminal 2
gdb -nh -ex "set architecture i8086" \
    -ex "target remote :1234" \
    -ex "break *0x7c00" \
    -ex "continue"
```

When the BIOS jumps to `0x7C00`, GDB will halt on the first instruction.

Things to watch:

- `info reg cs ip ds es ss sp` immediately at `0x7C00`. On most BIOSes
  CS=0, IP=0x7C00, DS=0, ES=0; `boot_drive` lives in DL.
- After `mov sp, 0x7C00` the stack grows *downward into our own code* if
  we ever push more than ~512 bytes — fine for this lecture, important
  to know later.
- Step through `print_string` and watch `LODSB` advance SI by 1 each call
  (because the direction flag is clear).

## Why this won't run as a regular ELF

This is *not* an ELF binary. `-f bin` tells NASM to emit a flat sequence
of bytes (with no headers). The CPU at boot time has no concept of ELF;
it just reads 512 bytes from sector 0 and starts decoding.

## INT 0x10 cheatsheet (used in the challenge)

| AH | Service                       |
| -- | ----------------------------- |
| 00 | Set video mode (AL = mode)    |
| 02 | Set cursor position (DH=row, DL=col, BH=page) |
| 09 | Write char + attr N times     |
| 0E | Teletype output (AL = char)   |
