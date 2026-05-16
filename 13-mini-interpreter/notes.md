# Lecture 13 — notes for GDB

## The dispatch idiom

```asm
    movzx   rax, byte [r12]      ; fetch opcode
    inc     r12                   ; advance instruction pointer
    jmp     [r13 + rax*8]         ; indirect jump through table
```

This is what compiled-language interpreters use under the hood (CPython
opcode dispatch, Lua VM, the WebKit JS interpreter's fallback path,
…). It avoids the overhead of a `switch` (compiled to a chain of cmps
+ jccs) by paying *one* indirect-jump per op.

The basic project uses a slower call-per-op style (a CALL/RET pair per
token). The challenge uses true direct-threaded dispatch — each handler
ends with the same `fetch + indirect-jmp` sequence (the `NEXT` macro),
never returns.

## Watching dispatch in GDB

```bash
gdb ./postvm_hard
(gdb) b op_add_h
(gdb) b op_push_h
(gdb) r < some_script.rpn
(gdb) info reg r12 r13          # instruction pointer & dispatch base
(gdb) x/16bx $r12               # the next 16 opcode bytes
```

## The semicolon trap

NASM treats `;` as the start of a comment, **not** as a statement
separator. So the line

```asm
.add: mov eax, OP_ADD; ret
```

assembles to just `mov eax, OP_ADD` — the `ret` becomes part of the
comment! This caused the first version of the challenge's
`name_to_opcode` to fall through from `.eq` into `.neq`, zeroing the
returned opcode. Always put the `ret` on its own line, even for tiny
handlers. (GAS does treat `;` as separator — easy to import muscle
memory and burn yourself.)

## .data vs .rodata vs .bss

- `.text` — read-execute. Code goes here.
- `.rodata` — read-only data. Strings, lookup tables that don't change.
- `.data` — read/write, initialized. **The challenge's dispatch_table
  starts in .rodata-style initialization but lives in .data so we can
  patch it at startup** with the actual handler addresses.
- `.bss` — read/write, zero-initialized. Big scratch buffers.

If you find a `mov [mem], …` triggering a segfault, the first thing
to check is whether `mem` is in `.rodata`.

## How to extend the language

To add `^` (exponent) you need to:
1. Add `op_pow_str: db "^", 0` to .rodata.
2. Add to `op_table` (basic) or `dispatch_table` patcher (challenge).
3. Write the handler (in basic, ends with `ret`; in challenge, ends
   with `NEXT`).

The structure of both VMs makes adding ops mechanical.
