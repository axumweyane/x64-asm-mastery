# Lecture 06 — notes for GDB

## CF vs OF, the actual rules

After `ADD a, b` producing `r`:

| operands               | unsigned overflow (CF) | signed overflow (OF) |
| ---------------------- | ---------------------- | -------------------- |
| both fit unsigned but `a+b` ≥ 2^64 | 1            | depends              |
| both same sign, result other sign  | depends      | 1                    |

Equivalent boolean expressions (textbook):

- `CF = (r < a)` interpreting all values as unsigned.
- `OF = (sign(a) == sign(b)) && (sign(r) != sign(a))`.

After `SUB a, b` producing `r = a - b`:

- `CF = (a < b)` unsigned (it acts as a *borrow*).
- `OF = (sign(a) != sign(b)) && (sign(r) == sign(b))`.

## Quick GDB recipe

```bash
gdb --args ./ofcalc 0x7fffffffffffffff + 1
(gdb) b _start.do_add
(gdb) r
(gdb) si           # step through ADD
(gdb) info reg eflags
```

After `ADD`: CF=0, OF=1, SF=1, ZF=0, PF=1, AF=0. That's the
fingerprint of INT64_MAX + 1.

## Why the calc exits with `rc=1` on overflow

So you can drive it from shell tests:

```bash
if ./ofcalc "$a" "$op" "$b" > out 2>&1; then
    echo "no overflow"
else
    echo "overflow happened"
fi
```

## The `LONG_MIN / -1` curse

`IDIV` raises `#DE` (divide error) on:

- divisor == 0, OR
- result doesn't fit in the destination size.

`LONG_MIN / -1 = -LONG_MIN`, which is `0x8000000000000000` — that
doesn't fit in a *signed* 64-bit value. So `IDIV` would trap. We
pre-check and bail with a friendly message instead.

## 128-bit carry chain (challenge)

```
ADD  rax, [b_lo]       ; sets CF based on the lo-limb add
ADC  rdx, [b_hi]       ; "add with carry": ADC = ADD + CF
SETC cl                ; carry-out of the *128-bit* operation
```

The same trick scales: 256-bit add is two more ADC instructions. This
is exactly how big-integer libraries like GMP do it (with some SIMD
sugar on top).

For the 128×128→256 multiplication, we use the schoolbook identity:

```
(A_hi * 2^64 + A_lo) * (B_hi * 2^64 + B_lo)
  = A_lo*B_lo
  + (A_lo*B_hi + A_hi*B_lo) << 64
  + A_hi*B_hi << 128
```

Each cross product is computed with `MUL`, which gives 128-bit product
in `RDX:RAX`. Accumulating into the 256-bit result with `ADC` propagates
the carry across all four limbs cleanly.
