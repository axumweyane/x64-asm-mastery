# 05 — memory-pattern-decoder

A `file(1)`-lite: open a file with raw syscalls, read the first 16
bytes, recognize the format from its magic. The challenge pushes deeper
and parses the ELF header.

## What you'll learn

- Argument walking off the stack at `_start` (no libc).
- `sys_open` / `sys_read` / `sys_close` via SYSCALL.
- Magic-byte comparison with `cmp dword [mem], imm32` and friends —
  little-endian byte order is what makes the immediate "just work".
- ELF header layout (challenge): EI_CLASS, EI_DATA, EI_OSABI, e_type,
  e_machine, e_entry.

## Files

| file              | builds          | what it does                       |
| ----------------- | --------------- | ---------------------------------- |
| `magicdec.asm`    | `magicdec`      | recognize 17 formats               |
| `challenge.asm`   | `magicdec_hard` | recognize + parse ELF header       |

Recognized formats: ELF, PE/MZ, ZIP (3 variants), PNG, BMP, GIF87a/89a,
JPEG, gzip, xz, 7z, bzip2, WebAssembly, PDF, Mach-O (32 / 64 / fat),
plus an "ASCII text" fallback for printable-only contents.

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ ./magicdec /bin/ls /etc/hosts /tmp/some.png /tmp/some.zip
/bin/ls:  ELF
/etc/hosts:  ASCII text (first 16 bytes printable)
/tmp/some.png:  PNG image
/tmp/some.zip:  ZIP archive

$ ./magicdec_hard /lib/x86_64-linux-gnu/libc.so.6
/lib/x86_64-linux-gnu/libc.so.6:  ELF
    class       = ELFCLASS64 (64-bit)
    data        = ELFDATA2LSB (little-endian)
    os/abi      = ELFOSABI_LINUX (3)
    type        = ET_DYN (shared object / PIE)
    machine     = EM_X86_64 (x86-64)
    entry       = 0x000000000002a390
```
