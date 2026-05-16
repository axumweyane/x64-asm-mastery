# Lecture 11 — notes for GDB

## SSE2 scalar-double cheatsheet

Throughout this lecture we treat XMM registers as holding one
`double` each — that's "scalar double precision":

| op        | meaning                                |
| --------- | -------------------------------------- |
| `cvtsi2sd xmm, r/m64` | int64 -> double                |
| `cvttsd2si r/m64, xmm` | double -> int64, truncate       |
| `movsd xmm, [mem]`     | load one double                |
| `movsd [mem], xmm`     | store one double               |
| `addsd / subsd / mulsd / divsd` | scalar double arithmetic |
| `sqrtsd xmm, xmm`       | scalar double sqrt           |
| `ucomisd xmm, xmm`      | unordered compare; sets flags |

`ucomisd` sets `CF`, `PF`, `ZF` (not the usual signed flags) — that's
why floating-point compares use the *unsigned* condition codes:

| ucomisd result | branch        |
| -------------- | ------------- |
| a > b          | `JA`          |
| a >= b         | `JAE`         |
| a < b          | `JB`          |
| a <= b         | `JBE`         |
| unordered (NaN) | `PF` is set  |

## Watching the stats build up

```bash
gdb --args ./stats
(gdb) b _start.smm_done
(gdb) r < <(echo "1 2 3 4 5 6 7 8 9 10")
(gdb) p/x $xmm0          # mean_d as we go (after cvtsi2sd)
(gdb) p (double[1])$xmm0 # the same thing with GDB type-coercing
```

## Why use Welford in the challenge?

The "naive" two-pass version computes `sum((x-mean)^2)` after a
separate pass computes the mean. With huge `x` values that are tightly
clustered (e.g. `1e15 + small_int`), each `(x - mean)` is a *relative*
quantity that survives subtraction, but in the naive recurrence the
intermediate `sum_of_squares` can lose precision because the squared
terms are huge.

Welford keeps the running mean and a running `M2 = sum((x_i - mean_i)^2)`
in terms of the *current* mean estimate. It's stable, single-pass, and
the right tool for streaming.

Single-pass Welford recurrence (already in the code):

```
n      += 1
delta   = x - mean_prev
mean   += delta / n
delta2  = x - mean_curr
M2     += delta * delta2
```

After all values:

- population variance = M2 / n
- sample variance     = M2 / (n - 1)    *(Bessel correction)*

## Median for even N

For 10 values sorted: median = (sorted[4] + sorted[5]) / 2. We add the
two middle int64s, divide by 2.0 in floating point, and print as a
double. Hence the `5.500000` in the demo output above.

## Printing doubles by hand

We split a positive double into:

- whole = `cvttsd2si` (truncates towards zero)
- frac = (x - whole) * 1_000_000, rounded half-up, then truncated

Edge case: rounding can bump the fraction to 1_000_000 exactly. We
handle this by subtracting one million and incrementing whole.
