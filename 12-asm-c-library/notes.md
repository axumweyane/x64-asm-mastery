# Lecture 12 — notes for GDB

## SysV AMD64 ABI cheatsheet (the rules used in this lecture)

| topic                | rule                                           |
| -------------------- | ---------------------------------------------- |
| int/ptr args         | RDI, RSI, RDX, RCX, R8, R9, then stack (RTL)   |
| float/double args    | XMM0..XMM7, then stack                         |
| int/ptr return       | RAX (and RDX for the upper 64 bits of a 128b)  |
| float/double return  | XMM0                                           |
| callee-saved regs    | RBX, RBP, R12, R13, R14, R15                   |
| caller-saved regs    | RAX, RCX, RDX, RSI, RDI, R8..R11, all XMM      |
| stack alignment      | 16 mod 16 at every CALL site                   |
| red zone             | 128 bytes below RSP, scratch for leaf fns only |
| varargs              | AL = number of XMM regs used (printf, etc.)    |

## The two alignment gotchas

1. **Stack alignment at the CALL site.** When `main` is *entered*, RSP
   is already `8 mod 16` because the entry CALL pushed an 8-byte
   return address onto a 16-byte-aligned stack. To call something
   else, RSP must again be `0 mod 16` *just before the CALL*. Either
   push an even number of regs, or `sub rsp, 8`. Our challenge's main
   uses `push rbp; push rbx; sub rsp, 8` to land at `0 mod 16`.

2. **`AL` for variadic functions.** The ABI says: for any variadic
   function (printf, scanf, …), set AL to the number of XMM register
   parameters being passed. printf doesn't take any doubles in our
   calls, so `xor eax, eax` precedes every `call printf`. If you
   forget this on a printf that *would* take doubles, you get a quiet
   wrong answer or a crash on some implementations.

## Debugging the C/asm bridge under GDB

```bash
gdb ./libasm_demo
(gdb) b asm_strlen
(gdb) r
(gdb) info args         # GDB even decodes the asm fn args by ABI
(gdb) bt                # full backtrace, asm frames inline with C
```

DWARF unwinding works across the asm boundary because the asm has
`-g -F dwarf` so each routine gets a frame description.

## Building the basic demo by hand

```bash
nasm -f elf64 -g -F dwarf libasm.asm -o libasm.o
gcc  -O0 -g -no-pie -masm=intel -c c_driver.c -o c_driver.o
gcc  -O0 -g -no-pie -masm=intel -c callback.c -o callback.o
gcc  -no-pie libasm.o c_driver.o callback.o -o libasm_demo
./libasm_demo
```

The asm file has no `main`, no `_start`, no entry point — just a set
of globals that the linker resolves into c_driver.o's references.

## The asm-only main (challenge)

`challenge.asm` writes a `global main`, then links with `gcc` so the
C runtime (`_start` from glibc-crt1.o) invokes `main`. From asm's
perspective we call `printf wrt ..plt`, `malloc wrt ..plt`, etc. The
`wrt ..plt` suffix tells NASM/the linker that these are *external*
symbols routed through the Procedure Linkage Table.

## qsort vs `.rodata`

If you want a C library function to sort an array in place, that array
**must be writable**. The first version of the challenge had
`test_array` in `.rodata` and qsort segfaulted trying to swap two
elements. Moving it to `.data` fixed it. Worth remembering: `dd`/`db`
inside a `.rodata` section means *read-only* at runtime.
