# Lecture 05 — notes for GDB

## Watching the syscall sequence

```bash
gdb --args ./magicdec /bin/ls
(gdb) catch syscall open read close
(gdb) r
```

You'll see three syscalls per file: open, read, close.

## Looking at the buffer

After read returns, inspect the magic:

```
(gdb) x/16bx &buf
```

For `/bin/ls` you should see `7f 45 4c 46` first.

## Why `cmp dword [r9], 0x464C457F` works

NASM stores immediates in source order; the CPU is little-endian, so
the 4-byte literal `0x464C457F` at compile time is the same byte
sequence as `7F 45 4C 46` at runtime in memory. That means the
`cmp dword [mem], imm32` compares the two correctly without any byte
swapping.

For multi-byte magic that doesn't fit a single dword (e.g. PNG's 8
bytes), use a 64-bit immediate via a register intermediate:

```asm
mov rcx, 0x0A1A0A0D474E5089   ; PNG magic in little-endian order
cmp [mem], rcx
```

## ELF header offsets you used (challenge)

| offset | size | field      | meaning                                 |
| -----: | ---: | ---------- | --------------------------------------- |
| 0      | 4    | e_ident[0..3] | "\x7FELF" magic                      |
| 4      | 1    | EI_CLASS   | 1=ELF32, 2=ELF64                        |
| 5      | 1    | EI_DATA    | 1=little, 2=big                         |
| 7      | 1    | EI_OSABI   | 0=SYSV, 3=LINUX, 9=FreeBSD, 12=OpenBSD  |
| 16     | 2    | e_type     | 1=REL, 2=EXEC, 3=DYN, 4=CORE            |
| 18     | 2    | e_machine  | 3=386, 62=x86-64, 183=AARCH64, 243=RISCV |
| 24     | 8    | e_entry    | virtual address of entry point          |

## Common gotchas

- **`/bin/ls` on Ubuntu is `ET_DYN` not `ET_EXEC`.** Modern distros ship
  PIE binaries, so `Type:` says `DYN (Position-Independent Executable)`.
- **`libc.so.6` has `EI_OSABI = 3` (Linux)**, while most user binaries
  have `EI_OSABI = 0` (System V) — the kernel accepts either.
- A file starting with `MZ` is *probably* a PE binary, but technically
  it's "DOS executable". The real PE header is at `e_lfanew = [0x3C]`
  — we don't follow it in this lecture, but it's worth knowing.
