# Lecture 15 — notes for GDB

## SSE2 / AVX2 instructions used here

| insn        | purpose                                  | width  |
| ----------- | ---------------------------------------- | ------ |
| `MOVDQU`    | unaligned 128-bit load/store             | XMM    |
| `PMADDUBSW` | bytes × signed-bytes, sum adjacent pairs | XMM    |
| `PHADDW`    | horizontal add of adjacent 16-bit words  | XMM    |
| `PSRLW`     | shift right logical (each word)          | XMM    |
| `PACKUSWB`  | pack signed words to unsigned bytes      | XMM    |
| `PSHUFB`    | per-byte shuffle, with 0x80→zero          | XMM    |
| `PADDUSB`   | byte-wise add, **saturating** to 255     | XMM    |
| `VMOVDQU`   | AVX 256-bit load/store                   | YMM    |
| `VPADDUSB`  | AVX2 saturating add                      | YMM    |
| `VZEROUPPER`| clear high halves of YMM (transition)    | -      |

The basic project's grayscale pipeline does:

```asm
movdqu    xmm0, [rdi]            ; 4 BGRA pixels = 16 bytes
pmaddubsw xmm0, xmm6             ; 8 words: pairs (B+2G), (R+0) per pixel
phaddw    xmm0, xmm0             ; 4 words: per-pixel B+2G+R
psrlw     xmm0, 2                ; /4
packuswb  xmm0, xmm0             ; 4 gray bytes
pshufb    xmm0, xmm7             ; broadcast to (g,g,g,0) x4
movdqu    [rdi], xmm0
```

PMADDUBSW + PHADDW is the canonical way to do a small per-element dot
product when you don't have AVX-512 VNNI's VPDPBUSD.

## VZEROUPPER

When you mix legacy SSE code with AVX-encoded code, the CPU keeps the
upper 128 bits of YMM and you can pay a "AVX/SSE transition penalty"
(false dependency stalls). Always emit `vzeroupper` at the end of an
AVX-using routine before returning to scalar code that might touch
XMM regs. We do this in both AVX2 routines.

## The aligned-vs-unaligned distinction

We use `MOVDQU` / `VMOVDQU` (unaligned) so the routines work on any
input. With `MOVDQA` you must guarantee 16-byte (or 32-byte for
AVX2) alignment. On Sandy Bridge and later there is no actual
performance gap if the data IS aligned, but a misaligned MOVDQA
faults — not worth the risk in tutorial code.

## Why AVX2's win over SSE is sometimes small

AVX2 doubles the per-iteration data but doesn't double per-iteration
throughput, because:

1. Some AVX2 ops have higher latency than their SSE2 equivalents.
2. Cache-miss costs are the same regardless of register width.
3. `VPHADDW` (and any inter-lane shuffle) is more expensive than
   `PHADDW`.
4. For very small images the loop overhead dominates.

The challenge's `VPADDUSB` is a single-cycle instruction with no
inter-lane shuffles, so AVX2 *is* roughly 2× SSE there.

## Watching SIMD in GDB

```bash
gdb ./imgfilt
(gdb) b gs_sse
(gdb) r 256 1
(gdb) layout asm
(gdb) ni                           # step through one iteration
(gdb) p $xmm0.v16_int8             # view xmm0 as 16 signed bytes
(gdb) p $xmm0.v4_int32             # view xmm0 as 4 dwords
```

GDB's xmm views are super useful — pick the type alias that matches
what the instruction expects.
