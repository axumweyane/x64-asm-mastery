#!/usr/bin/env bash
# test.sh — build all hello-world variants and verify their output.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- variant 1: pure syscall -----------------------------------------
got=$(./hello_syscall)
[[ "$got" == "Hello, world!" ]] && ok "hello_syscall prints greeting" \
    || fail "hello_syscall: got '$got'"

# Verify it's static, no PIE
file ./hello_syscall | grep -q 'statically linked' \
    && ok "hello_syscall is statically linked" \
    || fail "hello_syscall not static: $(file ./hello_syscall)"

# ---- variant 2: libc -------------------------------------------------
got=$(./hello_libc)
[[ "$got" == "Hello, world!" ]] && ok "hello_libc prints greeting" \
    || fail "hello_libc: got '$got'"

file ./hello_libc | grep -q 'dynamically linked' \
    && ok "hello_libc is dynamically linked (uses libc)" \
    || fail "hello_libc should be dynamically linked"

# ---- variant 3: PIE --------------------------------------------------
got=$(./hello_pie)
[[ "$got" == "Hello, world! (PIE)" ]] && ok "hello_pie prints greeting" \
    || fail "hello_pie: got '$got'"

# Header type should be DYN for PIE
readelf -h ./hello_pie | grep -q 'Type:.*DYN' \
    && ok "hello_pie ELF Type == DYN (PIE)" \
    || fail "hello_pie should be DYN, got: $(readelf -h ./hello_pie | grep Type:)"

# ---- variant 4: inline asm in C --------------------------------------
got=$(./hello_inline)
[[ "$got" == "Hello, world! (inline asm)" ]] && ok "hello_inline prints greeting" \
    || fail "hello_inline: got '$got'"

# ---- challenge -------------------------------------------------------
# The challenge intentionally exits with status=argc, so capture without `set -e`.
set +e
out=$(./hello_syscall_hard alpha bravo charlie 2>&1); rc=$?
set -e
expected=$'./hello_syscall_hard\nalpha\nbravo\ncharlie'
[[ "$out" == "$expected" ]] && ok "challenge prints each argv on its own line" \
    || fail "challenge output: $(printf '%q' "$out")"

[[ $rc -eq 4 ]] && ok "challenge exit status == argc (4)" \
    || fail "challenge exit status: got $rc, want 4"

# Empty case: only argv[0]
set +e
out=$(./hello_syscall_hard); rc=$?
set -e
[[ "$out" == "./hello_syscall_hard" ]] && ok "challenge with no args prints argv[0] only" \
    || fail "challenge no-args output: $(printf '%q' "$out")"
[[ $rc -eq 1 ]] && ok "challenge no-args exit status == 1" \
    || fail "challenge no-args exit status: got $rc, want 1"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
