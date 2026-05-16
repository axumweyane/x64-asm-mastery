# Lecture 09 — notes for GDB

## Driving the REPL from a one-liner

```bash
printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch
```

## Which flags does which op modify?

(Intel SDM Vol.1 §3.4.3 — paraphrased.)

| op    | CF | PF | AF | ZF | SF | OF |
| ----- | -- | -- | -- | -- | -- | -- |
| ADD/SUB | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| AND/OR/XOR | ←0 | ✓ | ? | ✓ | ✓ | ←0 |
| NOT   | — | — | — | — | — | — |  *(NOT touches no flags)*
| NEG   | * | ✓ | ✓ | ✓ | ✓ | ✓ |  *(CF = 0 iff source was 0)*
| INC/DEC | — | ✓ | ✓ | ✓ | ✓ | ✓ |  *(does NOT touch CF — surprise!)*
| MUL   | ✓ | ? | ? | ? | ? | ✓ |  *(CF/OF set iff result exceeds operand size)*
| SHL/SHR/SAR (count != 0) | ✓ | ✓ | ? | ✓ | ✓ | ?* |  *(OF only defined when count==1)*
| CMP/TEST | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |  *(CMP=SUB, TEST=AND; flags only)*

`?` = undefined, `←0` = forced to 0, `—` = unchanged, `*` = depends.

The big surprises:

1. **`INC` and `DEC` do not modify CF.** That's why ASM idioms for
   building counters use `ADD/SUB` when a CF-based loop break matters.
2. **`AND/OR/XOR` always clear CF and OF**, regardless of operands.
   Hence the common `xor eax, eax` to set both `RAX=0` *and* `CF=0,
   OF=0, ZF=1` in two bytes.
3. **`SHL`/`SHR`/`SAR` with a non-1 count leave OF undefined** — don't
   read it.

## Driving GDB

```bash
gdb --args ./flagwatch
(gdb) b _start.main_loop
(gdb) r
... type commands at the running REPL ...
(gdb) info reg eflags
```

You can also pipe the script in and break on a specific verb:

```bash
gdb --args ./flagwatch
(gdb) b _start.main_loop
(gdb) b _start         # easier: set a breakpoint near a specific op
```

## The PUSHFQ-immediately-after-op pattern

```asm
mov     rax, [saved_a]
mov     rbx, [saved_b]
add     rax, rbx        ; <-- the op
pushfq                  ; <-- nothing else between
pop     rcx
mov     [new_fl], rcx
```

It's tempting to print the result before snapshotting flags, but
*any* instruction between the op and `PUSHFQ` may scribble on RFLAGS.
Even `MOV` only leaves flags alone — `MOV` is rare in that respect;
most loads/stores happen to also produce flag side-effects in real
code. PUSHFQ first, *then* do bookkeeping.
