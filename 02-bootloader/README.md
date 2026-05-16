# 02 — bootloader (16-bit, BIOS)

The only lecture in the course that drops out of long mode entirely.
512 bytes, real mode, BIOS interrupts, the 0xAA55 magic. Welcome to 1981.

## What you'll learn

- **Real-mode model**: `bits 16`, `org 0x7C00`, segment:offset addressing.
- **Why 0x7C00**: it's where the BIOS dumps the first sector and jumps.
- **The boot signature**: without `0xAA55` at offset 510, the BIOS refuses
  to even try the sector.
- **BIOS services via software interrupts**:
  - `INT 0x10` (video): teletype, set mode, set cursor, draw with attr.
  - `INT 0x16` (keyboard): blocking key read.
  - `INT 0x1A` (timer): tick count since midnight.
- **NASM `-f bin`**: flat binary, no ELF headers, no relocations.

## Files

| file              | what it builds  | what it does                             |
| ----------------- | --------------- | ---------------------------------------- |
| `boot.asm`        | `boot.bin`      | banner + wait for key + halt             |
| `challenge.asm`   | `boot_hard.bin` | clear screen, draw box, live tick counter |

## Build & test

```bash
make           # builds both 512-byte images
./test.sh      # checks size + signature + qemu accepts the image
make run       # boot boot.bin in qemu (serial)
make run-hard  # boot boot_hard.bin in qemu (graphical)
```

## Quick poke

```bash
$ xxd boot.bin | tail -1
000001f0: 0000 0000 0000 0000 0000 0000 0000 55aa  ..............U.
```

The last two bytes are the magic. The image is exactly 512 bytes.

See `notes.md` for how to attach GDB to QEMU and step through real-mode
code.
