# 12 — asm-c-library

The full System V AMD64 ABI bridge: asm routines callable from C, and
asm code that calls libc back. No magic — just the same calling
convention that GCC uses for everything.

## What you'll learn

- Argument/return register layout: RDI/RSI/RDX/RCX/R8/R9 for ints,
  XMM0..XMM7 for floats, RAX/XMM0 for the return.
- Callee-saved vs caller-saved registers and which group XMM falls into
  (caller-saved, all of them).
- Stack alignment: 16 mod 16 at every CALL — including the alignment
  drift from your own pushes.
- `AL = count of XMM regs used` for variadic functions.
- `extern symbol` + `call symbol wrt ..plt` to call into the dynamic
  linker's resolution stubs from pure asm.

## Files

| file              | builds              | what it does                          |
| ----------------- | ------------------- | ------------------------------------- |
| `libasm.asm`      | `libasm.o`          | strlen / memset / sum / popcount / hypot / callback runner |
| `libasm.h`        | (header)            | C declarations for the asm routines  |
| `c_driver.c`      | `c_driver.o`        | main() that exercises every routine  |
| `callback.c`      | `callback.o`        | C functions that asm calls back into |
| `challenge.asm`   | `libasm_demo_hard`  | asm program that calls libc directly |

The library `libasm.asm` is a generic translation unit — you can drop
it into any C project and call `asm_strlen()` etc. just like any other
function. The challenge inverts the relationship: asm provides `main`
and calls `printf` / `malloc` / `qsort` from libc.

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ ./libasm_demo
  ok  asm_strlen("") == 0
  ok  asm_strlen("hi") == 2
  ...
  ok  asm_call_back(squarer, 7) == 49
  ok  asm_call_back(triple_plus_one, 4) == 13
  (libc says strlen says 9, asm says 9)
  ok  libc strlen == asm_strlen on same buffer

15 passed, 0 failed
```

```
$ ./libasm_demo_hard
asm -> libc demo
asm strlen(hello, world) = 12
malloc(64) returned 0x53592b0; first 4 bytes after memset = 5a 5a 5a 5a
before qsort: 5 -2 7 1 0 -4 3 8 -1 6 | after qsort: -4 -2 -1 0 1 3 5 6 7 8
```

The last line is qsort doing the sort with our asm `cmp_int` as the
comparator — a clean demonstration of the bidirectional ABI bridge.

See `notes.md` for the ABI cheatsheet and the two alignment gotchas.
