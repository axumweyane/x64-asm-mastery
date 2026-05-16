# Capstone 02 — aes-round

One round of AES-128 implemented two ways, cross-validated against each
other and against the FIPS-197 known-answer test vector.

## What's interesting

- **The full round in software**: S-box lookup for SubBytes, byte
  permutation table for ShiftRows, GF(2⁸) `xtime` + XOR for MixColumns,
  XOR for AddRoundKey. The straight-line code is ~150 instructions of
  branchless byte math.
- **The full round in hardware**: one `AESENC` instruction. Roughly
  20–35× faster than the table version on Sandy Bridge and later — the
  reason this instruction exists.
- **Order equivalence**: software AES is usually described as
  SubBytes → ShiftRows → MixColumns → AddRoundKey, while `AESENC`
  internally does ShiftRows → SubBytes → MixColumns → AddRoundKey.
  Since SubBytes is per-byte, the two orderings are mathematically
  identical.

## Test vector

The test fixes the state to FIPS-197 Appendix B's plaintext
`32 88 31 e0 43 5a 31 37 f6 30 98 07 a8 8d a2 34` (column-major) and
the round key to the standard cipher key
`2b 7e 15 16 28 ae d2 a6 ab f7 15 88 09 cf 4f 3c`. The expected output
after one round is `eae82cbbcb13806f95c72afbc30988f3` — both
implementations must produce it exactly.

## Files

| file              | builds         | what it does                          |
| ----------------- | -------------- | ------------------------------------- |
| `aesround.asm`    | `aesround`     | both implementations + cross-check + bench |

## Build & test

```bash
make
./test.sh
./aesround
```

## Quick poke

```
$ ./aesround
state : 328831e0435a3137f6309807a88da234
key   : 2b7e151628aed2a6abf7158809cf4f3c
table : eae82cbbcb13806f95c72afbc30988f3
aesni : eae82cbbcb13806f95c72afbc30988f3
diff  : 00000000000000000000000000000000
table == aesni: MATCH
iterations: 100000
table round cycles: 7232664
aesni round cycles: 204212
speedup table/aesni = 35.41
```

## A note on completeness

This capstone implements **one round**, not full AES. A complete
AES-128 cipher needs 10 rounds (with the last round omitting
MixColumns) and a key schedule. With `AESENC` and `AESKEYGENASSIST`,
that's about another ~30 lines. The pedagogy here is the single-round
mechanics, not the full cipher.
