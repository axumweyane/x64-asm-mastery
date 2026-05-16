# Lecture 01 — notes for GDB

## hello_syscall

```bash
gdb ./hello_syscall
(gdb) layout asm
(gdb) starti                # stop on the very first instruction
(gdb) info reg rax rdi rsi rdx
(gdb) si                    # single-step instruction
```

Things to watch:

- Just before `syscall`: RAX=1, RDI=1, RSI=address-of-msg, RDX=14.
- After `syscall` returns: RAX should be 14 (bytes written) on success,
  negative on error. RCX and R11 are clobbered by the SYSCALL instruction
  itself (RCX = saved RIP, R11 = saved RFLAGS).
- `info proc mappings` shows no heap and no shared libraries — the binary
  is fully static.

## hello_libc

- Set `b main`. The CRT (`_start` → `__libc_start_main`) runs before main.
  Notice the stack already has argc/argv when main is entered.
- Run `info reg rsp` immediately on entering main. RSP & 0xF should be 0x8
  (we just got CALLed; RBP push fixes it to 0x0).
- After `call puts` you'll see a PLT stub the first time, then the real
  libc address resolved by the dynamic linker (lazy binding via `_dl_runtime_resolve`).

## hello_pie

- `readelf -h hello_pie` → Type **DYN** (vs EXEC for non-PIE).
- `objdump -d hello_pie | grep -A1 _start` → `lea rsi,[rip+0x...]` instead
  of `mov rsi, 0x40...`.
- Run twice with `setarch -R` vs without — ASLR will pick a different load
  address each invocation (visible in `/proc/$$/maps`).

## hello_inline

- Compile with `-S` (`gcc -S -masm=intel hello_inline.c`) to see how GCC
  lowered the inline asm: the constraint letters became real registers.
- Compare the resulting `syscall` site to the one in `hello_syscall.asm`.

## challenge

- Set `b _start` then `info frame` — RSP points at argc, not a saved frame.
- After the first `pop r12` you can `x/16gx $rsp` to dump the argv array.
- After argv terminates (NULL), `envp[]` follows — useful to know for the
  ELF parser lecture later on.
