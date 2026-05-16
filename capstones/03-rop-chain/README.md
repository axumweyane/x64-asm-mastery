# Capstone 03 — rop-chain

A deliberately vulnerable C target plus a Python exploit that builds a
return-oriented programming (ROP) chain. The chain calls `sys_write`
(to print a success message) and then `sys_exit(42)` — all by stringing
together short instruction sequences ("gadgets") that already exist in
the binary.

## What's interesting

- **The classic stack overflow**: `vuln.c` does `read(0, buf, 256)`
  into a `char buf[64]`. With `-fno-stack-protector` and `-no-pie`,
  the saved RIP at `[rbp+8]` is at a known fixed offset from `buf`.
- **Why -no-pie matters**: the binary loads at `0x400000` and every
  symbol (`useful_gadgets`, `success_msg`) is at a fixed virtual
  address. The exploit reads them out of `nm vuln`.
- **Why we ship our own gadgets**: a real ROP attack scavenges the
  target binary for byte sequences (`5F C3` = `pop rdi; ret`, etc.).
  For pedagogy we put them in `gadgets.S` so the exploit always
  succeeds regardless of what the C compiler emitted for the rest
  of the program.
- **Frame layout**: `objdump -d vulnerable` shows `sub $0x50, %rsp` —
  so the local frame is 80 bytes, not 64. The exploit needs 88 bytes
  of padding (80 frame + 8 saved rbp) before the first gadget address.
  Disassembling the target to confirm offsets is a real-world
  exploit-development step.

## The chain

```
[88 bytes overflow padding to reach saved RIP]
[POP_RAX] [1]               rax = SYS_WRITE
[POP_RDI] [1]               rdi = fd (stdout)
[POP_RSI] [&success_msg]    rsi = buf
[POP_RDX] [msg_len]         rdx = count
[SYSCALL]                   sys_write(1, success_msg, msg_len)
[POP_RAX] [60]              rax = SYS_EXIT
[POP_RDI] [42]              rdi = status
[SYSCALL]                   sys_exit(42)
```

Each `[X]` is an 8-byte qword. Gadget addresses are
`useful_gadgets + 0, +2, +4, +6, +8`.

## Files

| file              | purpose                                       |
| ----------------- | --------------------------------------------- |
| `vuln.c`          | the vulnerable target program                |
| `gadgets.S`       | guaranteed `useful_gadgets` block            |
| `exploit.py`      | builds the ROP chain and pipes it to `vuln`  |

## Build & run

```bash
make
./test.sh

# or run the exploit manually:
python3 exploit.py
```

Expected output:

```
[*] useful_gadgets @ 0x4011c9
[*] success_msg    @ 0x404040
[*] payload length: 200 bytes
[*] child exit status: 42
[*] child stdout:
ready: send your payload
exploit successful: ROP chain executed
[+] both gadgets in the chain executed and exit code matches.
```

## What would change for a real target

- **PIE / ASLR**: addresses would be unknown until runtime. You'd need
  a leak (info-disclosure bug, or `ret2plt+puts(got)` to print
  libc's loaded base) before building the chain.
- **No conveniently-named gadget block**: you'd run `ROPgadget` or
  `ropper` on the binary to find scavenged byte sequences.
- **Stack canary**: `-fstack-protector-strong` (the default on
  modern distros) puts a random value between locals and saved RIP.
  Defeating it needs a separate leak.
- **CFI (`-fcf-protection=branch`)**: every `ret` is paired with an
  `endbr64` enforcement, but only for **indirect calls**. Ret-related
  CFI exists in some toolchains (shadow stacks) and breaks the basic
  ROP model entirely.

This capstone is the simplest possible end-to-end: turn off all of
the protections, do the attack, see how the chain executes.
