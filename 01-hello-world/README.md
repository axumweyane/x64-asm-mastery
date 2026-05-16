# 01 — hello-world, four ways

> Creel's first lecture: print "Hello, world!" from x64 assembly. Every
> later lecture builds on the toolchain shape established here.

## What you'll learn

- **NASM Intel syntax**: `mov dst, src`, sections, `default rel`, labels.
- **The Linux x86-64 syscall ABI**: RAX = number, RDI/RSI/RDX/R10/R8/R9
  = args, return in RAX. (Different from the *function* ABI, which uses
  RCX in slot 4.)
- **Two entry-point styles**: bare `_start` linked with `ld` (no libc),
  vs. `main` linked with `gcc` (CRT calls main with argc/argv).
- **Position-Independent Executables**: same code, different ELF type,
  RIP-relative addressing required.
- **Inline asm in C**: GCC's `__asm__ volatile` with constraint letters
  ("a"=RAX, "D"=RDI, "S"=RSI, "d"=RDX, …) and the SYSCALL clobber list
  (`rcx`, `r11`, `memory`).

## Files

| file                  | what it builds         | how                        |
| --------------------- | ---------------------- | -------------------------- |
| `hello_syscall.asm`   | `hello_syscall`        | `nasm` + `ld -no-pie`      |
| `hello_libc.asm`      | `hello_libc`           | `nasm` + `gcc -no-pie`     |
| `hello_pie.asm`       | `hello_pie`            | `nasm` + `ld -pie`         |
| `hello_inline.c`      | `hello_inline`         | `gcc -masm=intel`          |
| `challenge.asm`       | `hello_syscall_hard`   | print each argv, exit=argc |

## Build & test

```bash
make           # builds all five
./test.sh      # verifies output and a couple ELF properties
make clean
```

## Quick sanity check

```bash
$ ./hello_syscall
Hello, world!
$ ./hello_libc
Hello, world!
$ ./hello_pie
Hello, world! (PIE)
$ ./hello_inline
Hello, world! (inline asm)
$ ./hello_syscall_hard alpha bravo charlie
./hello_syscall_hard
alpha
bravo
charlie
$ echo $?
4
```

See `notes.md` for what to watch in GDB.
