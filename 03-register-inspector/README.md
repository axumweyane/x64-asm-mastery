# 03 — register-inspector

Dump every GPR with a labeled hex value, then decode RFLAGS bit by bit.
The challenge extends this to CPUID identity strings and MXCSR.

## What you'll learn

- The full set of 64-bit GPRs and their narrower aliases.
- How to take a snapshot of RFLAGS: `PUSHFQ` then `POP rax`.
- The named flag bits and where they live (CF=0, PF=2, AF=4, ZF=6,
  SF=7, TF=8, IF=9, DF=10, OF=11, NT=14, RF=16, VM=17, AC=18, ID=21).
- The classic "set a known flag state, observe it" pattern.
- (Challenge) `CPUID` for identity, `STMXCSR` for the SSE control word,
  and how the rounding-mode bits (RC) are decoded.

## Files

| file              | what it builds  | what it does                          |
| ----------------- | --------------- | ------------------------------------- |
| `reginsp.asm`     | `reginsp`       | seed + save + print all GPRs + RFLAGS |
| `challenge.asm`   | `reginsp_hard`  | CPUID vendor/brand + MXCSR decode     |

## Build & test

```bash
make
./test.sh
```

## Sample run

```
$ ./reginsp
== General-purpose registers ==
RAX  = 0x00cafebabe000000
RBX  = 0x00cafebabe000001
...
== RFLAGS (bit by bit) ==
CF (carry)         1
PF (parity)        1
ZF (zero)          1
...
```

```
$ ./reginsp_hard
== CPU identity ==
Vendor: GenuineIntel
Brand:  Intel(R) Core(TM) Ultra 9 285HX

== MXCSR ==
 = 0x00001f80
IM  (invalid masked)      1
ZM  (div-by-zero masked)  1
...
Rounding mode (RC) = 00 nearest
```

See `notes.md` for GDB tips and CPUID's quirks.
