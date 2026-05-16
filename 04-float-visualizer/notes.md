# Lecture 04 — notes for GDB

## Decoding a float in GDB without floatviz

If you have the bit pattern in a register, you can ask GDB to reinterpret:

```
(gdb) printf "%a\n", *(float*)&$eax
(gdb) printf "%a\n", *(double*)&$rax
```

`%a` is C99 hex-float: e.g. `0x1.921fbep+1` for pi. Each hex digit after
the `.` is 4 bits of mantissa.

## Cross-checking patterns

```bash
python3 -c 'import struct; print(struct.unpack("f", bytes.fromhex("db0f4940"))[0])'
# bytes are little-endian -> 0x40490fdb == 3.1415927
```

(Or use the canonical hex with `struct.pack(">f", x).hex()`.)

## Field offsets cheatsheet

| format    | bits | sign | exponent | mantissa | bias  |
| --------- | ---- | ---- | -------- | -------- | ----- |
| binary16  | 16   | 1    | 5        | 10       | 15    |
| binary32  | 32   | 1    | 8        | 23       | 127   |
| binary64  | 64   | 1    | 11       | 52       | 1023  |
| binary128 | 128  | 1    | 15       | 112      | 16383 |

## Watch out for

- **Min-positive-normal**: `0x00800000` is the smallest *normal* binary32
  (exponent = 1 raw, effective e = -126). Anything with raw exponent 0
  is denormal.
- **Denormal effective exponent**: it's `1 - bias` (i.e. `-126` for
  binary32, `-1022` for binary64), *not* `0 - bias`. Burning that into
  muscle memory saves a lot of off-by-one bugs.
- **Signed zero**: `-0` and `+0` compare equal (`==`) but have different
  bit patterns. Useful for detecting "this division produced zero from
  the negative side" without losing the sign.

## Visualize with GDB

```bash
gdb ./floatviz
(gdb) starti
(gdb) b visualize
(gdb) r 0x40490fdb
(gdb) info args     # parse_hex32's return is in eax
(gdb) ni            # step over each call
```
