# 04 — float-visualizer

Decompose an IEEE 754 binary32 (and, in the challenge, binary64) into
sign / exponent / mantissa / significand / class, all in pure assembly.

## What you'll learn

- **IEEE 754 layout**: 1 sign, 8 exp (bias 127), 23 mantissa for binary32.
- **Implicit leading 1**: normals have an unstored `1.` in front of the
  mantissa; denormals use `0.` instead.
- **Special class rules**: raw exp = 0 → zero or denormal; raw exp =
  all-ones → inf or NaN, decided by mantissa.
- **Bit manipulation in asm**: `BT r/m32, r32`, `SETcc m8` (we write the
  bit straight to memory to avoid clobbering a callee-saved register —
  see notes.md for the bug story).
- **Argv parsing**: a small `parse_hex32` that yields `-1` on error so
  the caller can detect it via `js` (after sign-extending to rax).

## Files

| file              | builds          | what it does                              |
| ----------------- | --------------- | ----------------------------------------- |
| `floatviz.asm`    | `floatviz`      | binary32 decomposition + demo set         |
| `challenge.asm`   | `floatviz_hard` | binary64 decomposition + demo set         |

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ ./floatviz 0x40490fdb
Float bits: 0x40490fdb
  Sign           : 0 (positive)
  Exponent (raw) : 0b10000000
  Exponent (e)   : 1
  Mantissa       : 0b10010010000111111011011
  Significand    : 1.10010010000111111011011
  Class          : normal
```

```
$ ./floatviz_hard 0x400921fb54442d18
Double bits: 0x400921fb54442d18
  Sign           : 0 (positive)
  Exponent (raw) : 0b10000000000
  Exponent (e)   : 1
  Mantissa       : 0b1001001000011111101101010100010001000010110100011000
  Significand    : 1.1001001000011111101101010100010001000010110100011000
  Class          : normal
```

No-arg mode iterates a curated set of 12 patterns covering all the
special cases.
