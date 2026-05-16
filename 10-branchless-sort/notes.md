# Lecture 10 — notes for GDB

## The CMOVcc family

`CMOVcc dst, src` is the conditional MOV. Conditions are the same as
`Jcc`: `CMOVE` (equal), `CMOVNE`, `CMOVG`, `CMOVL`, `CMOVA`, `CMOVB`,
`CMOVS`, `CMOVNS`, `CMOVO`, etc. If the flag condition is false, the
instruction is a no-op (no register update, no memory access).

Important fine point: even when the condition is false, CMOV still
*reads* its source operand. If the source is memory and the address is
invalid, you'll fault even though the move "doesn't happen". So
```
    cmovne  rax, [rdi]     ; faults if rdi is bad, regardless of ZF
```
is unsafe; for guarded loads you still want a Jcc.

There is no `CMOVcc reg, imm`. Always reg-reg or reg-mem. Patterns:
```
    mov     r10, b          ; tentative result = b
    cmovg   r10, a          ; if a > b, use a   (max)
```

## SETcc — even more compact

`SETcc r/m8` writes 1 or 0 into the destination byte. Useful for
turning a flag bit into an integer for arithmetic:

```
    test    rdx, rdx
    setg    al
    movzx   eax, al
    add     count, rax       ; +1 if rdx > 0, else +0
```

## When branchless wins (the challenge)

The branch predictor is *very* good. With a structurally predictable
branch (insertion sort's inner loop is mostly "yes, keep shifting,
yes, yes, no"), the basic project's Jcc version beats the always-do-
the-work CMOV version.

The challenge sets up a *50/50* branch (count positives in random
data) where the predictor genuinely cannot do better than chance.
There the SETcc / CMOV versions are ~15× faster on the
Intel Core Ultra 9 285HX that ran the demo for this repo. Your
mileage will vary, but the order of magnitude is consistent across
modern x86.

## RDTSC, RDTSCP, CPUID

```asm
xor     eax, eax
cpuid                 ; serialize: drain the pipeline
rdtsc                 ; reads TSC into EDX:EAX
shl     rdx, 32
or      rax, rdx      ; combine
... measured code ...
rdtscp                ; reads TSC AND serializes on the right side
shl     rdx, 32
or      rax, rdx
xor     ecx, ecx
cpuid
```

- `RDTSC` reads the timestamp counter but does NOT serialize, so the
  CPU may issue it before earlier instructions or after later ones.
- `RDTSCP` is a partially serializing version (waits for prior
  instructions, but does not prevent later ones from passing it).
- The full pattern uses `CPUID` to serialize fully on both sides of
  the measurement.

Modern caveats:

- On NHM and newer, the TSC ticks at the **base frequency**, not the
  current core clock. So a 100,000-cycle measurement is real-time, not
  necessarily core-cycle real.
- Hyperthreading + virtualization can cause measurement skew, so for
  serious benchmarking pin to a core (`taskset -c 0 ./bsort`).

## Watching it under GDB

```bash
gdb ./bsort
(gdb) layout asm
(gdb) b sort_branchy
(gdb) b sort_branchless
(gdb) r 32 1
```

Step through and compare the inner loops side by side. The branchless
loop visibly has no `Jcc` inside the inner body (only the outer loop
back-edge has a branch).
