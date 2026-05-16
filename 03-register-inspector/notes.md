# Lecture 03 — notes for GDB

## Basic project

```bash
gdb ./reginsp
(gdb) starti
(gdb) layout reg
(gdb) si
```

- The first 16 instructions are the `mov rXX, 0x00cafebabe000000+N` seeds.
  Step through and watch each register get its tag value.
- At `xor eax, eax`, watch ZF flip 1 (and CF cleared by XOR).
- At `stc`, watch CF flip 1.
- At `pushfq`, `x/gx $rsp` shows the 64-bit RFLAGS image on the stack.

## Why `pushfq` + pop is the canonical snapshot

There is no `mov rax, rflags` instruction. PUSHFQ writes the 64-bit
RFLAGS image to `[RSP-8]` and decrements RSP. Pop it into a GPR to make
the bits inspectable.

## Reading individual flags in code

A common pattern:

```asm
    pushfq
    pop     rax
    bt      rax, 6         ; CF <- (RAX >> 6) & 1  --> here, ZF bit
    jc      .zero_was_set
```

`BT reg, imm` and `BT reg, reg` shift the selected bit into CF without
modifying anything else. We did the manual `SHR/AND` version in the dump
loop because it's easier to read.

## Challenge

- The vendor string layout (EBX:EDX:ECX) is the classic CPUID gotcha:
  *not* alphabetical, and EDX comes before ECX.
- The brand string is reassembled across three leaves, EAX:EBX:ECX:EDX
  per leaf. Trailing spaces are part of the spec; we keep them.
- `STMXCSR` writes a 4-byte image to memory. The default value at
  process start is `0x1F80` — all exception masks set, round-to-nearest,
  FZ/DAZ off.
