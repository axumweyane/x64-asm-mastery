#!/usr/bin/env bash
# test.sh — assemble small test cases, disassemble with minidis,
# and compare the mnemonics against what we wrote.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

assemble() {
    # assemble inline NASM source ($1) -> bin file ($2).
    # $1 may contain literal "\n" sequences that we expand to newlines.
    local src="$1" out="$2"
    {
        printf 'bits 64\norg 0\n'
        printf '%b\n' "$src"
    } > "$TMP/t.asm"
    nasm -f bin "$TMP/t.asm" -o "$out"
}

# ---- exit42 shellcode (already on disk) -----------------------------
out=$(./minidis ../04-shellcode-toolkit/exit42.bin)
grep -qE "push 0x2a" <<<"$out" && ok "decoded push imm8 (0x2a)" \
    || fail "exit42: no 'push 0x2a' in output: $out"
grep -qE "pop rdi" <<<"$out" && ok "decoded pop rdi (0x5f)" \
    || fail "exit42: no 'pop rdi'"
grep -qE "pop rax" <<<"$out" && ok "decoded pop rax (0x58)" \
    || fail "exit42: no 'pop rax'"
grep -qE "syscall" <<<"$out" && ok "decoded syscall (0F 05)" \
    || fail "exit42: no 'syscall'"

# ---- execve shellcode -----------------------------------------------
out=$(./minidis ../04-shellcode-toolkit/execve.bin)
grep -qE "xor rax, rax" <<<"$out" && ok "decoded xor rax, rax (REX.W + 31 C0)" \
    || fail "execve: no 'xor rax, rax'"
grep -qE "push rax" <<<"$out" && ok "decoded push rax (0x50)" \
    || fail "execve: no 'push rax'"
grep -qE "mov rbx, 0x68732f6e69622f2f" <<<"$out" \
    && ok "decoded mov rbx, imm64 (REX.W + B8+rd)" \
    || fail "execve: no mov rbx, imm64"
grep -qE "push rbx" <<<"$out" && ok "decoded push rbx" \
    || fail "execve: no 'push rbx'"
grep -qE "mov rdi, rsp" <<<"$out" \
    && ok "decoded mov rdi, rsp (REX.W + 89 + modrm)" \
    || fail "execve: no 'mov rdi, rsp'"

# ---- tiny inline cases ----------------------------------------------
assemble "nop"               "$TMP/nop.bin"
out=$(./minidis "$TMP/nop.bin")
grep -qE "^0000: 90 +nop" <<<"$out" && ok "single nop decoded"  || fail "nop wrong: $out"

assemble "ret"               "$TMP/ret.bin"
out=$(./minidis "$TMP/ret.bin")
grep -qE "^0000: c3 +ret" <<<"$out" && ok "single ret decoded"  || fail "ret wrong: $out"

assemble "mov eax, 0x12345678" "$TMP/mvi32.bin"
out=$(./minidis "$TMP/mvi32.bin")
grep -qE "mov eax, 0x12345678" <<<"$out" && ok "mov eax, imm32 decoded" \
    || fail "mov eax wrong: $out"

assemble "mov rdx, 0xDEADBEEFCAFEBABE" "$TMP/mvi64.bin"
out=$(./minidis "$TMP/mvi64.bin")
grep -qE "mov rdx, 0xdeadbeefcafebabe" <<<"$out" \
    && ok "mov rdx, imm64 decoded" \
    || fail "mov rdx imm64 wrong: $out"

assemble "jmp short \$+10"   "$TMP/jmps.bin"
out=$(./minidis "$TMP/jmps.bin")
grep -qE "jmp [0-9a-f]+" <<<"$out" && ok "jmp short decoded" \
    || fail "jmp short wrong: $out"

assemble "je short \$+5"     "$TMP/jcc.bin"
out=$(./minidis "$TMP/jcc.bin")
grep -qE "je " <<<"$out" && ok "jcc short decoded as je" \
    || fail "jcc wrong: $out"

# ---- ALU reg-reg ----------------------------------------------------
assemble "xor rbx, rcx"      "$TMP/xrr.bin"
out=$(./minidis "$TMP/xrr.bin")
grep -qE "xor rbx, rcx" <<<"$out" && ok "xor rbx, rcx decoded" \
    || fail "xor rbx, rcx wrong: $out"

assemble "mov r9, r15"       "$TMP/mvrr.bin"
out=$(./minidis "$TMP/mvrr.bin")
grep -qE "mov r9, r15" <<<"$out" && ok "mov r9, r15 (REX.W+R+B) decoded" \
    || fail "mov r9, r15 wrong: $out"

# Forward-progress on unknown opcodes
assemble "push r8\ndb 0xff"  "$TMP/junk.bin"
out=$(./minidis "$TMP/junk.bin")
grep -qE "push r8" <<<"$out" && ok "push r8 (REX.B + 50+0) decoded" \
    || fail "push r8 wrong: $out"
grep -qE "\?\?" <<<"$out" && ok "unknown byte 0xFF shows as ??" \
    || fail "unknown not labeled ??: $out"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
