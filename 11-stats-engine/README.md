# 11 — stats-engine

Read whitespace-separated integers from stdin and compute count, sum,
min, max, mean, median, variance, and stddev — all in pure asm using
SSE2 scalar doubles. The challenge swaps the naive two-pass variance
for Welford's single-pass online algorithm and adds the sample
(Bessel-corrected) variant.

## What you'll learn

- SSE2 scalar-double instructions: `CVTSI2SD`, `CVTTSD2SI`, `MULSD`,
  `ADDSD`, `SUBSD`, `DIVSD`, `SQRTSD`, `UCOMISD`.
- That FP compare results land in `CF/PF/ZF`, so FP branches use the
  *unsigned* condition codes (`JA`, `JB`, `JAE`, `JBE`).
- Printing a `double` by hand: split into whole + fractional, scale,
  truncate to int64, render as `W.FFFFFF`.
- Welford's online recurrence and why it's more numerically stable
  than the textbook two-pass.

## Files

| file              | builds        | what it does                       |
| ----------------- | ------------- | ---------------------------------- |
| `stats.asm`       | `stats`       | naive two-pass population stats    |
| `challenge.asm`   | `stats_hard`  | Welford one-pass + sample variance |

## Build & test

```bash
make
./test.sh
```

## Quick poke

```
$ echo "1 2 3 4 5 6 7 8 9 10" | ./stats
count    = 10
sum      = 55
min      = 1
max      = 10
mean     = 5.500000
median   = 5.500000
variance = 8.250000
stddev   = 2.872281
```

```
$ seq 1 100 | ./stats_hard
n            = 100
min          = 1
max          = 100
range        = 99
mean         = 50.500000
variance (population, /n)     = 833.250000
variance (sample,     /(n-1)) = 841.666667
stddev (population)           = 28.866070
stddev (sample)               = 29.011492
```

Cross-check with Python:

```bash
$ python3 -c 'import statistics; xs=list(range(1,101)); print(statistics.pvariance(xs), statistics.pstdev(xs), statistics.variance(xs), statistics.stdev(xs))'
833.25 28.86607004772212 841.6666666666666 29.011491975882016
```

Matches to 6 decimal places.

See `notes.md` for the FP-compare trap (`UCOMISD` sets CF/PF/ZF, not
SF/OF) and the Welford recurrence.
