# 06 — overflow-calculator

A four-function 64-bit integer calculator that reports BOTH signed and
unsigned overflow on each operation. The challenge extends this to a
128-bit calculator built around the ADC/SBB/MUL carry chain.

## What you'll learn

- `CF` (carry flag) is set on **unsigned** overflow / borrow.
- `OF` (overflow flag) is set on **signed** overflow.
- They are independent. The same `ADD` can set neither, one, or both.
- `IMUL r64, r64` sets `OF` (and `CF`) when the 128-bit signed product
  can't fit in 64 bits.
- `MUL r64` produces RDX:RAX (full 128-bit unsigned); CF/OF set when the
  upper 64 bits are nonzero.
- `IDIV` traps on `LONG_MIN / -1` — you must pre-check.
- `ADC` and `SBB` chain a single-limb operation across multiple limbs to
  build multi-precision arithmetic.

## Files

| file              | builds         | what it does                          |
| ----------------- | -------------- | ------------------------------------- |
| `ofcalc.asm`      | `ofcalc`       | 64-bit calc with CF/OF detection      |
| `challenge.asm`   | `ofcalc_hard`  | 128-bit calc with ADC/SBB/MUL chain   |

## Build & test

```bash
make
./test.sh    # 22 cases covering all interesting edge cases
```

## Quick poke

```
$ ./ofcalc 0x7fffffffffffffff + 1
a = 0x7fffffffffffffff (signed: 9223372036854775807, unsigned: ...)
b = 0x0000000000000001 (signed: 1, unsigned: 1)
op = +
result = 0x8000000000000000
  signed   interpretation: -9223372036854775808
  unsigned interpretation: 9223372036854775808
  CF (unsigned overflow/borrow): 0
  OF (signed overflow):          1     <- INT64_MAX + 1 = INT64_MIN: signed overflow
```

```
$ ./ofcalc 0xffffffffffffffff '*' 2
result = 0xfffffffffffffffe
  signed   interpretation: -2
  unsigned interpretation: 18446744073709551614
  CF (unsigned overflow/borrow): 1     <- UINT64_MAX * 2 wraps unsigned
  OF (signed overflow):          0     <- but -1 * 2 = -2 fits signed
```

```
$ ./ofcalc_hard 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF + 0x1
a       = 0xffffffffffffffffffffffffffffffff
b       = 0x00000000000000000000000000000001
op      = +
result  = 0x00000000000000000000000000000000
overflow (upper limbs nonzero) = 1
```

Exit status is nonzero whenever either overflow flag is set, so shell
scripts can wrap arithmetic in `if ./ofcalc ...`.

See `notes.md` for the actual boolean formulas behind CF/OF.
