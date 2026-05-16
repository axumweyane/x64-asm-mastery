# 08 — bitmap-engine

A 1-bit-per-bit bitmap with `BTS`/`BTR`/`BTC`/`BT`, `POPCNT`, and
`TZCNT`. The challenge does set-bit enumeration via the
`x &= x-1` trick, and basic bitwise combinations.

## What you'll learn

- The `BT*` instruction family: each does word-and-mask math in one
  instruction. The flag CF carries the *old* value of the bit.
- `POPCNT r, r/m` for population count (BMI extension, single uop).
- `TZCNT r, r/m` for "find lowest set bit" with a defined result on
  zero (returns 64; BSF leaves dest undefined).
- The canonical "iterate every set bit" loop:
  `while (x) { i = tzcnt(x); use(i); x &= x - 1; }`
- Bitmap addressing: `word = bit / 64`, `mask = 1 << (bit % 64)`. The
  BT-family handles this for you when given `qword [buf]` and a
  register index.

## Files

| file              | builds         | what it does                          |
| ----------------- | -------------- | ------------------------------------- |
| `bitmap.asm`      | `bitmap`       | 256-bit bitmap with verb CLI + demo   |
| `challenge.asm`   | `bitmap_hard`  | enum / and / or / xor / diff over 64b |

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ ./bitmap demo
initial:  0000000000000000 0000000000000000 0000000000000000 0000000000000000
after set 5, 17, 200:  0000000000020020 0000000000000000 0000000000000000 0000000000000100
popcount: 3
ffs:      5
after setrange 64..72:  0000000000020020 00000000000001ff 0000000000000000 0000000000000100
popcount: 12
```

```
$ ./bitmap_hard enum 0xCAFE
1 2 3 4 5 6 7 9 11 14 15

$ ./bitmap_hard and 0xFF00 0x0FF0
0000000000000f00 (popcnt=4)
```

See `notes.md` for `BT/BTS/BTR/BTC`, `TZCNT` vs `BSF`, and the
"iterate every set bit" idiom.
