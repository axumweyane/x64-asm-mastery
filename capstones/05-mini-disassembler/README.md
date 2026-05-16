# Capstone 05 — mini-disassembler

A pure-asm x86-64 disassembler. INTENTIONALLY partial — a full decoder
is thousands of lines, this one is a couple hundred and handles the
subset of opcodes the rest of the repo uses.

## Supported opcode subset

| bytes              | mnemonic                       |
| ------------------ | ------------------------------ |
| `40..4F`           | REX prefix (W and B decoded)   |
| `50+rd`            | push reg64                     |
| `58+rd`            | pop reg64                      |
| `68 imm32`         | push imm32                     |
| `6A imm8`          | push imm8                      |
| `90`               | nop                            |
| `C3`               | ret                            |
| `0F 05`            | syscall                        |
| `B8+rd ...`        | mov r32, imm32 / r64, imm64    |
| `01` /11           | add r/m, r (reg-reg only)      |
| `29` /11           | sub r/m, r (reg-reg only)      |
| `31` /11           | xor r/m, r (reg-reg only)      |
| `89` /11           | mov r/m, r (reg-reg only)      |
| `EB disp8`         | jmp short                      |
| `E8 disp32`        | call rel32                     |
| `E9 disp32`        | jmp near                       |
| `70..7F disp8`     | jcc short (jo, jno, jb, …, jg) |

For any other byte the disassembler prints `??` and advances one byte,
so it always makes forward progress and never spins.

## Files

| file              | what it builds | what it does                          |
| ----------------- | -------------- | ------------------------------------- |
| `minidis.asm`     | `minidis`      | disassembles a raw binary             |

## Build & test

```bash
make
./test.sh

# Disassemble one of capstone 04's shellcodes:
./minidis ../04-shellcode-toolkit/exit42.bin
./minidis ../04-shellcode-toolkit/execve.bin
```

## Quick poke

```
$ ./minidis ../04-shellcode-toolkit/exit42.bin
0000: 6a 2a                         push 0x2a
0002: 5f                            pop rdi
0003: 6a 3c                         push 0x3c
0005: 58                            pop rax
0006: 0f 05                         syscall

$ ./minidis ../04-shellcode-toolkit/execve.bin
0000: 31 c0                         xor rax, rax
0002: 50                            push rax
0003: 48 bb 2f 2f 62 69 6e 2f 73 68 mov rbx, 0x68732f6e69622f2f
000d: 53                            push rbx
000e: 48 89 e7                      mov rdi, rsp
0011: 31 f6                         xor rsi, rsi
0013: 31 d2                         xor rdx, rdx
0015: b0                            ??
0016: 3b                            ??
0017: 0f 05                         syscall
```

The two `??`s at the end are `mov al, 59` (B0 3B), which our decoder
doesn't handle (the `mov r8, imm8` family is opcode `B0+rd`). Adding
it is one extra `cmp`/`jb` block in `decode_one` — see the comments
in `minidis.asm`.

## A few real-world details

- **REX bits** decoded: `W` (operand size = 64) and `B` (extends the
  r/m or push/pop reg field). `R` is decoded for ALU reg-reg. `X` is
  ignored because we don't decode SIB.
- **No ModR/M displacement / SIB**: we only handle `mod=11`
  (register-direct) for ALU ops. Memory operands would need their
  own decoder.
- **Bug log**: an early version doubled `r14` per iteration because
  decode_one advanced `r14` directly AND returned the byte count,
  which the loop added to `r14` again. Fixed by treating decode_one's
  rax return as diagnostic only.

## Cross-checking with objdump

```bash
objdump -D -b binary -m i386:x86-64 -M intel ../04-shellcode-toolkit/exit42.bin
```

`objdump` is the gold standard; comparing outputs is the easiest way
to spot a decoding bug.
