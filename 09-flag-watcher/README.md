# 09 — flag-watcher

A tiny scripted REPL that simulates a 2-register ALU and shows you which
RFLAGS bits flipped after each instruction. The challenge runs the same
engine but prints a one-line TSV-style trace per op.

## What you'll learn

- Every ALU op has a documented "what flags do I modify" rule. The
  flag-watcher proves the rules by snapshotting RFLAGS with `PUSHFQ`
  immediately after the op (before anything else can disturb them).
- The big surprises in the table: `INC`/`DEC` do NOT touch CF,
  `AND/OR/XOR` always clear CF & OF, `SHL/SHR` with count ≠ 1 leave
  OF undefined.
- Why `xor reg, reg` is the canonical zero idiom: it sets the value
  AND clears CF and OF in two bytes.
- Building a one-shot REPL on top of plain `read(2)` with a token
  parser, dispatch table, and a NUL-poking trick to terminate verbs
  in-place.

## Files

| file             | builds          | what it does                          |
| ---------------- | --------------- | ------------------------------------- |
| `flagwatch.asm`  | `flagwatch`     | full-block output per op              |
| `challenge.asm` | `flagwatch_hard` | tabular trace output                  |

## Verbs

```
set a <int>   |  set b <int>
add | sub | and | or | xor
not | neg | inc | dec
mul                                  ; basic only
cmp | test                           ; flags only, no result
shl N | shr N | sar N                ; basic only
show
# any line starting with # is ignored
```

## Build & run

```bash
make
./test.sh

# pipe a script
printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch
```

## Quick poke

Basic mode:

```
$ printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch
  a = 0x7fffffffffffffff
  b = 0x0000000000000000
  flags: CF=0 PF=0 AF=0 ZF=0 SF=0 OF=0
  a = 0x7fffffffffffffff
  b = 0x0000000000000001
  flags: CF=0 PF=0 AF=0 ZF=0 SF=0 OF=0
  a = 0x8000000000000000
  b = 0x0000000000000001
  flags: CF=0 PF=1* AF=1* ZF=0 SF=1* OF=1*
```

The `*` marks bits that flipped relative to the previous op. INT64_MAX
+ 1 set OF (signed overflow) and SF (result is now "negative" as
signed) but did NOT set CF (no unsigned overflow).

Challenge mode (tabular):

```
$ printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch_hard
op                          a                  b                  CF PF AF ZF SF OF  changed
set a 0x7fffffffffffffff    0x7fffffffffffffff  0x0000000000000000  0  0  0  0  0  0
set b 1                     0x7fffffffffffffff  0x0000000000000001  0  0  0  0  0  0
add                         0x8000000000000000  0x0000000000000001  0  1  1  0  1  1   PF AF SF OF
```

See `notes.md` for the full table of which flags each op modifies and
the gotchas.
