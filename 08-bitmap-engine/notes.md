# Lecture 08 — notes for GDB

## The four BT-family instructions

| insn  | meaning                            | result side-effect    |
| ----- | ---------------------------------- | --------------------- |
| `BT`  | bit test                           | CF ← bit              |
| `BTS` | bit test and set (to 1)            | CF ← old bit, bit ← 1 |
| `BTR` | bit test and reset (to 0)          | CF ← old bit, bit ← 0 |
| `BTC` | bit test and complement            | CF ← old bit, bit ← ¬bit |

All four exist in `r/m, r/imm` form. When the index is a register *and*
the destination is memory, the CPU is allowed to access bytes *beyond*
the operand-size you'd guess — `bts qword [buf], rdi` happily reads
`buf[rdi/64]`. We use this so that one instruction handles the
word-and-mask math.

## POPCNT vs alternatives

```bash
(gdb) p/x $rax       # before popcnt
$1 = 0xcafebabe
(gdb) ni             # over popcnt rdx, rax
(gdb) p $rdx
$2 = 22              # popcount(0xCAFEBABE)
```

POPCNT is a single-uop instruction on every modern x86. The legacy
"SWAR" software implementations (the `__builtin_popcount` body if no
hardware support) take ~20 ops. Use the hardware version.

## TZCNT vs BSF

| input  | TZCNT      | BSF                  |
| ------ | ---------- | -------------------- |
| zero   | 64, ZF=1   | dest undefined, ZF=1 |
| nonzero | index of lowest set bit | same              |

TZCNT is a BMI1 extension. If you need to support pre-Haswell CPUs,
guard `TZCNT` with a `BSF` fallback. We don't bother in this lecture.

## The classic "iterate every set bit" idiom

```asm
.loop:
    test    rax, rax
    jz      .done
    tzcnt   rdx, rax      ; rdx = index of lowest bit
    ; ... use rdx ...
    blsr    rax, rax      ; rax &= rax - 1, clears lowest set bit
    jmp     .loop
```

`BLSR` is BMI1 too — `x &= x - 1` directly. We do the same thing with
two explicit instructions in the challenge so it's readable.

## Watch a bitmap as a struct in GDB

```
(gdb) x/4gx &bits_buf
(gdb) display/4gx &bits_buf
```

Then every `si` after the BTS will show the relevant word changing.

## Address arithmetic that BTS hides

You can also do it by hand:

```asm
mov     rax, rdi
shr     rax, 6           ; word index = bit / 64
mov     rcx, rdi
and     rcx, 63          ; bit-in-word = bit % 64
mov     rdx, 1
shl     rdx, cl
or      [bits_buf + rax*8], rdx
```

`bts qword [bits_buf], rdi` is just a shorter, faster spelling of all
of that.
