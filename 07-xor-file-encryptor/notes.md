# Lecture 07 — notes for GDB

## Watching syscalls

```bash
strace -e trace=read,write,open,close ./xorcrypt key in out
```

You should see one open per file, then alternating read/write pairs of
≤4096 bytes, then two closes.

## GDB breakpoints worth setting

```
(gdb) b _start.read_loop
(gdb) b _start.xor_loop
(gdb) r
(gdb) x/16xb &io_buf
```

Step through the XOR loop and you'll see the buffer mutate in-place
byte by byte.

## SIMD path (challenge)

```
(gdb) b _start.simd_chunk
(gdb) r
(gdb) info reg xmm0       # the tiled key
(gdb) info reg xmm1       # one 16-byte plaintext chunk
(gdb) ni                  # over the PXOR
(gdb) info reg xmm1       # now contains ciphertext
```

XMM is 128 bits, so `info reg xmm0` will show `v4_int32`, `v8_int16`,
etc. — pick the view that matches what you're decoding.

## Why we only take the SIMD path when keylen | 16

When the buffer length is a multiple of 16 AND the key length divides
16, the byte at position `n` in any chunk maps to the same byte of the
key as the byte at position `n % 16` in the **tile** — so a single
`movdqu xmm0, key16; pxor xmm1, xmm0` covers it cleanly.

If the key length does *not* divide 16 (say keylen = 7), then the key
phase rotates between successive 16-byte chunks (chunk 0 starts at key
byte 0, chunk 1 starts at byte 16 mod 7 = 2, …). Doable, but the
bookkeeping is messier than the rest of the lecture, so we fall back to
scalar — still demonstrating the SIMD path on the common case.

## Why this isn't real crypto

XOR with a repeating key is broken by:

- **Known-plaintext attacks** — if you know any plaintext byte, you
  recover the corresponding key byte, and modulo the key length you
  recover the whole key.
- **Frequency analysis** — split ciphertext into `keylen` columns; each
  column is a Caesar cipher and falls instantly.

The lesson here is **stream I/O + byte loop + SIMD intro**, not
cryptography.
