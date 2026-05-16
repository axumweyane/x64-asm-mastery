# 10 — branchless-sort

Jcc vs CMOV, benchmarked with `RDTSC`. The basic project shows the
non-obvious truth that branchless code is *not* automatically faster;
the challenge sets up a case where it is.

## What you'll learn

- The CMOVcc family: same condition codes as Jcc, but conditionally
  COPY the source instead of branching.
- SETcc: turn a flag bit into a 0/1 byte for branch-free arithmetic.
- `RDTSC` / `RDTSCP` for cycle measurement, with `CPUID` as a
  pipeline serialization fence.
- The teaching point: **branchless ≠ faster**. CMOV pays a fixed cost
  (always do the work); Jcc pays branch-mispredict cost only when the
  predictor is wrong. On *predictable* branches, Jcc wins. On 50/50
  unpredictable branches, CMOV wins by an order of magnitude.

## Files

| file              | builds        | what it does                          |
| ----------------- | ------------- | ------------------------------------- |
| `bsort.asm`       | `bsort`       | insertion sort, Jcc vs CMOV         |
| `challenge.asm`   | `bsort_hard`  | count positives, Jcc vs SETcc vs CMOV |

Both binaries:
- accept `N K` on argv (defaults differ),
- seed an xorshift64 PRNG from RDTSC,
- run each variant K times and report cycles + a per-element estimate,
- assert correctness so a regression in either routine produces a
  nonzero exit.

## Build & run

```bash
make
./test.sh          # exercises N=1,2,8,...,1024 and the challenge

./bsort 64 1000    # insertion sort shootout
./bsort_hard       # unpredictable-branch shootout
```

## Quick poke

```
$ ./bsort 64 1000
n=64 iterations=1000
branchy   total cycles: 1087426  (per element: 16)
branchless total cycles: 3020766  (per element: 47)
speedup (branchy / branchless) = 0.35
```

Insertion sort: the branchless version is **slower** because the inner
loop branch is predictable AND the branchless version does more total
work. Useful lesson.

```
$ ./bsort_hard
n=65536 iterations=200 positive=32745
branchy (JG)        total cycles: 147830553  (per element cycles: 11)
branchless (SETG)   total cycles: 9788078  (per element cycles: 0)
branchy / setcc  ratio = 15.10
branchless (CMOV)   total cycles: 8705158  (per element cycles: 0)
branchy / cmov   ratio = 16.98
```

50/50 random branch → branch predictor can't help → CMOV / SETcc win
by ~15-17× on the Core Ultra 9 285HX used to develop this repo.

See `notes.md` for `CMOVcc` operand pitfalls (it still *reads* the
source even when the condition is false) and the RDTSC fencing recipe.
