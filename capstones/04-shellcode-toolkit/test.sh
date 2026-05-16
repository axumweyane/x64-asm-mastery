#!/usr/bin/env bash
# test.sh — verify each shellcode is NUL-free and (where safe) that it
# actually does what it claims.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

check_no_nuls() {
    local bin="$1"
    # grep with a literal NUL byte is unreliable in bash (shell strings
    # terminate at \0), so we use python.
    if python3 -c "import sys; sys.exit(0 if b'\\x00' in open(sys.argv[1],'rb').read() else 1)" "$bin"; then
        fail "$bin contains NUL byte(s)"
    else
        ok "$bin is NUL-free ($(stat -c %s "$bin") bytes)"
    fi
}

for sc in exit42.bin execve.bin reverse_tcp.bin staged.bin; do
    check_no_nuls "$sc"
done

# Spot-check sizes
[[ $(stat -c %s exit42.bin) -eq 8 ]]  && ok "exit42.bin is 8 bytes"  || fail "exit42 size $(stat -c %s exit42.bin)"
[[ $(stat -c %s execve.bin) -eq 25 ]] && ok "execve.bin is 25 bytes" || fail "execve size $(stat -c %s execve.bin)"

# ---- exit42: harness should exit 42 ---------------------------------
set +e
./sc_test exit42.bin >/dev/null 2>&1
rc=$?
set -e
[[ $rc -eq 42 ]] && ok "exit42 shellcode caused sc_test to exit 42" \
                 || fail "exit42 rc=$rc, want 42"

# ---- execve: pipe a command into the spawned /bin/sh -----------------
out=$(echo "echo PWN_OK" | ./sc_test execve.bin 2>&1)
grep -q "PWN_OK" <<<"$out" \
    && ok "execve shellcode launches /bin/sh which runs piped commands" \
    || fail "execve didn't spawn a working shell. got: $out"

# ---- staged: feed stage 1 first, then stage 2 (exit42) ---------------
# sc_test reads the SHELLCODE FILE from disk (staged.bin); stage1 then
# reads stage 2 from stdin. So we pipe exit42.bin into the harness.
set +e
./sc_test staged.bin < exit42.bin >/dev/null 2>&1
rc=$?
set -e
[[ $rc -eq 42 ]] && ok "staged: stage 1 read exit42 from stdin and jumped to it" \
                 || fail "staged shellcode rc=$rc, want 42"

# ---- reverse_tcp: only verify it's NUL-free and a reasonable size ---
size=$(stat -c %s reverse_tcp.bin)
[[ $size -ge 60 && $size -le 100 ]] \
    && ok "reverse_tcp.bin is in the expected size range ($size bytes)" \
    || fail "reverse_tcp.bin unexpected size $size"

# ---- ensure no shellcode embeds bytes outside expected range -------
# Most shellcodes use opcodes in 0x00..0xFF, but we want to confirm we
# can hexdump them all sanely.
for sc in exit42.bin execve.bin reverse_tcp.bin staged.bin; do
    if ! xxd -p "$sc" >/dev/null 2>&1; then
        fail "couldn't xxd $sc"
    fi
done
ok "all shellcodes hexdump cleanly"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
