# 13 — mini-interpreter

A postfix (RPN) integer calculator implemented as a tiny stack VM,
with a dispatch table doing the heavy lifting. The challenge replaces
the call-per-op style with true direct-threaded code — each handler
ends with an indirect-jump to the next opcode.

## What you'll learn

- A token-stream tokenizer that NUL-terminates in place and walks the
  buffer with two pointers.
- A two-array dispatch table (name + handler) and `streq` to match a
  token to a verb.
- The interpreter inner loop: fetch opcode byte → look up handler →
  indirect jump. No CALL/RET overhead per op.
- The classic interpreter shapes:
  - **basic**: call each handler, ret returns to the main loop.
  - **challenge**: handler ends with the same `fetch + jmp` sequence
    via a `NEXT` macro. There is no main loop; every handler IS the
    main loop.

## Verbs

```
+  -  *  /  mod    arithmetic
neg abs            unary
dup drop swap over swap2   stack manipulation
print  .           pop and print top of stack
clear              empty stack
depth              push current stack depth
```

The challenge supports a smaller set (no mod/abs/over/swap2/clear/
depth) and uses a 1-byte opcode encoding with a separate 8-byte
PUSH immediate.

## Files

| file              | builds         | what it does                       |
| ----------------- | -------------- | ---------------------------------- |
| `postvm.asm`      | `postvm`       | basic VM with name-based dispatch  |
| `challenge.asm`   | `postvm_hard`  | compile-then-threaded-execute VM   |

## Build & test

```bash
make
./test.sh

echo "10 20 + 4 *" | ./postvm        # 120
echo "100 dup *"   | ./postvm_hard   # 10000
```

## Quick poke

```
$ echo "3 4 + 5 *" | ./postvm
35

$ echo "1 2 3 swap2 print print print" | ./postvm   # rotate then dump
2
1
3
```

The two binaries auto-print the top of stack at end of input if non-
empty. `print` (alias `.`) pops AND prints.

See `notes.md` for the dispatch idiom, the NASM-semicolon trap that
ate two hours of debugging, and notes on extending the language.
