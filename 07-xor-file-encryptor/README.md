# 07 — xor-file-encryptor

Repeating-key XOR over a file. The challenge adds SIMD (PXOR over 16
bytes at a time) and pipe mode.

## What you'll learn

- Streaming I/O: `read` → transform → `write` loop with a 4 KB buffer.
- Argv handling for a 3-argument tool.
- A correct repeating-key XOR that handles arbitrary key length via a
  rolling index (no power-of-two restriction).
- (Challenge) Tiling a short key into 16 bytes and using `PXOR` /
  `MOVDQU` to process 16 plaintext bytes per instruction.
- (Challenge) Treating `-` as stdin/stdout for unix-pipe composability.
- The classic SYSCALL gotcha: it clobbers RCX and R11, so save anything
  in those registers across the call.

## Files

| file              | builds          | what it does                          |
| ----------------- | --------------- | ------------------------------------- |
| `xorcrypt.asm`    | `xorcrypt`      | scalar XOR, file→file                 |
| `challenge.asm`   | `xorcrypt_hard` | SIMD or scalar; `-` means stdio       |

## Build & test

```bash
make
./test.sh    # round-trips text + 64 KB random + 10 KB filler
```

## Quick poke

```bash
$ echo -n "Hello, world!" > /tmp/plain
$ ./xorcrypt secret /tmp/plain /tmp/cipher
$ xxd /tmp/cipher
00000000: 3b00 0e1f 0a44 530c 1d0f 0b1d 41
$ ./xorcrypt secret /tmp/cipher /tmp/decoded
$ cat /tmp/decoded
Hello, world!
```

```bash
$ echo -n "compose me" | ./xorcrypt_hard k - - | ./xorcrypt_hard k - -
compose me
```

**Not** a real cipher — see `notes.md` for the textbook attacks against
repeating-key XOR.
