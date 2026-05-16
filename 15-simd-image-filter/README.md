# 15 — simd-image-filter

The course's SIMD finale: grayscale (and brightness boost in the
challenge) of a 32-bit BGRA pixel buffer, implemented three ways —
scalar, SSE2, AVX2. Benchmarked with RDTSC + CPUID fencing; both
binaries also emit BMP files so you can visually verify the result.

## What you'll learn

- The SSE2/AVX2 saturating-arithmetic family (`PADDUSB`, `PSUBUSB`).
- The horizontal-arithmetic chain: `PMADDUBSW` (bytes × signed bytes,
  sum adjacent pairs) + `PHADDW` (horizontal add of adjacent words)
  is the standard small-dot-product idiom.
- `PSHUFB` with `0x80` high-bit byte = "set to zero" for free
  channel-broadcast.
- `VZEROUPPER` to avoid the AVX/SSE transition penalty.
- Why AVX2's win over SSE2 isn't always 2× (per-iteration data
  doubles, but instruction latencies don't always shrink).

## Files

| file              | builds          | what it does                          |
| ----------------- | --------------- | ------------------------------------- |
| `imgfilt.asm`     | `imgfilt`       | grayscale (scalar / SSE / AVX2)       |
| `challenge.asm`   | `imgfilt_hard`  | saturating brightness x2              |

Both binaries:

- generate an N×N gradient on the fly (no input file needed),
- run each variant K times and time it with RDTSC+CPUID,
- print per-pixel (or per-byte) cycle estimates and speedup ratios,
- emit `input.bmp` and `output.bmp` (or `brighten_input.bmp` /
  `brighten_output.bmp` for the challenge) as 32-bit BMPs that any
  viewer can display.

## Build & test

```bash
make
./test.sh
./imgfilt 1024 100
./imgfilt_hard 1024 100
xdg-open output.bmp           # eyeball the result
```

## Quick poke

```
$ ./imgfilt 1024 100
image: 1024x1024, iterations: 100, pixels: 1048576
scalar      cycles: 158938359  (per pixel: 1)
sse         cycles: 44151426   (per pixel: 0)
avx2        cycles: 30173690   (per pixel: 0)
speedup scalar/sse  = 3.59
speedup scalar/avx2 = 5.26
wrote input.bmp and output.bmp
```

```
$ ./imgfilt_hard 1024 50
scalar  cycles: 441660629  (per byte: 1)
sse     cycles: 25894046   (per byte: 0)
avx2    cycles: 27883420   (per byte: 0)
speedup scalar/sse  = 17.05
speedup scalar/avx2 = 15.83
```

The basic grayscale has a serial chain (`PMADDUBSW → PHADDW → ...`)
that limits the SIMD win to ~5×. The challenge's saturating x2 is a
single-cycle `PADDUSB` per chunk, so it lights up the SIMD path:
roughly 16× vs scalar.

See `notes.md` for the per-instruction cheatsheet and a `gdb` recipe
for inspecting XMM/YMM registers.
