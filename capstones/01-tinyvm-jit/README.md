# Capstone 01 — tinyvm-jit

A postfix calculator with a real x86-64 JIT. We `mmap` an executable
page, emit machine-code byte sequences for each token, then *call*
the buffer. The VM stack lives on the host CPU stack, so PUSH is a
real `push imm`, ADD is `pop rax; add [rsp], rax`, and HALT is just
`pop rax; ret`.

## What's interesting

- **Executable memory the right way**: `mmap(NULL, sz, PROT_READ |
  PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0)`. We
  don't need `mprotect` because we ask for RWX up front. (For a
  production JIT, prefer W^X — write then mprotect to RX — but for a
  tutorial this is fine.)
- **Hand-encoded x86-64**: each opcode handler emits a fixed byte
  sequence. Building these from `objdump -d` is a great way to learn
  the instruction encoding.
- **Calling into host code from JIT**: `print` and `/` emit a
  `mov rax, imm64; call rax` pair that drops back into asm helpers
  (`print_helper` and `div_helper`). Those helpers don't depend on
  16-byte stack alignment because they use raw syscalls.

## Build & run

```bash
make
./test.sh

echo "3 4 + 5 *"     | ./tinyvm    # 35
echo "9999999999 1 +" | ./tinyvm   # 10000000000 (exercises full imm64 push)
echo "42 print 99"    | ./tinyvm   # 42 then 99
```

## How the JIT looks

For `3 4 + 5 *` we emit something like (objdumped):

```
push 3              ; 6A 03
push 4              ; 6A 04
pop  rax            ; 58
add  [rsp], rax     ; 48 01 04 24
push 5              ; 6A 05
pop  rax            ; 58
imul rax, [rsp]     ; 48 0F AF 04 24
mov  [rsp], rax     ; 48 89 04 24
pop  rax            ; 58           (HALT)
ret                 ; C3
```

You can verify by adding a `objdump -D -M intel -b binary -m i386:x86-64`
dump of the JIT page (the lecture's `notes.md` shows how).

## Limitations

- The basic VM has 9 verbs. The "challenge" for this capstone would
  be adding control flow (conditional branches, loops) by emitting
  forward and backward `Jcc` opcodes — see the comment in
  `tinyvm.asm` near the end for a sketch.
- No function definitions; the program is one big inline expression.
