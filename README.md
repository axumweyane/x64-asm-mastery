# modern-x64-asm

Working through Creel's _Modern x64 Assembly_ YouTube playlist on Ubuntu 24.04
with NASM (Intel syntax), GDB, and GCC. Every lecture has a project, a
challenge variant, a build, and an automated `test.sh`.

## Toolchain

```
nasm  2.16.x        # assembler
gcc   13.x          # C driver / inline-asm host
ld    2.42          # linker (binutils)
gdb   15.x          # debugger
qemu-system-i386    # for the 16-bit bootloader lecture (02)
```

All assembly is **Intel syntax**, all 64-bit programs follow the **System V
AMD64 ABI**.

## Layout

```
common.mk                   shared toolchain flags
NN-topic/                   one folder per lecture
    README.md               what this lecture covers
    *.asm                   project + challenge sources
    Makefile                include ../common.mk; build/test/clean
    test.sh                 verifies behavior end-to-end
    notes.md                what to watch in gdb
capstones/NN-name/          end-of-course mini projects
```

## How to use

```bash
cd 01-hello-world
make             # build everything in this lecture
./test.sh        # run + verify
make clean
```

A top-level convenience target:

```bash
make -C 03-register-inspector test
```

## Progress

### Lectures
- [x] 01 — hello-world (4 variants: syscall, libc, PIE, inline-asm-in-C)
- [ ] 02 — bootloader (16-bit, BIOS INT 0x10)
- [ ] 03 — register-inspector (GPR + RFLAGS dump)
- [ ] 04 — float-visualizer (IEEE 754 single decomposition)
- [ ] 05 — memory-pattern-decoder (ELF/PE/ZIP/PNG magic)
- [ ] 06 — overflow-calculator (signed + unsigned overflow detection)
- [ ] 07 — xor-file-encryptor (`./xorcrypt key in out`)
- [ ] 08 — bitmap-engine (1bpp bitmap, POPCNT + TZCNT)
- [ ] 09 — flag-watcher (REPL printing RFLAGS deltas)
- [ ] 10 — branchless-sort (Jcc vs CMOV, RDTSC bench)
- [ ] 11 — stats-engine (mean/median/stddev, pure asm)
- [ ] 12 — asm-c-library (asm↔C calling)
- [ ] 13 — mini-interpreter (postfix VM, dispatch table)
- [ ] 14 — elf-parser (readelf-style, pure asm)
- [ ] 15 — simd-image-filter (BMP grayscale: scalar / SSE / AVX)

### Capstones
- [ ] 01 — tinyvm-jit (x64 JIT via `mmap(PROT_EXEC)`)
- [ ] 02 — aes-round (AES-128 round: table + AES-NI)
- [ ] 03 — rop-chain (vuln C target + pwntools exploit)
- [ ] 04 — shellcode-toolkit (execve / reverse-TCP / staged, NULL-free)
- [ ] 05 — mini-disassembler (partial x86-64 in pure asm)

## Notes

Every lecture builds with debug info (`-g -F dwarf`), so:

```
gdb ./<binary>
(gdb) layout asm
(gdb) starti
(gdb) si
```

drops you onto the first instruction with the source file visible. The
`notes.md` in each folder lists the specific things worth watching during
that lecture's gdb session.
