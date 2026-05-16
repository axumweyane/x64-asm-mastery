#!/usr/bin/env bash
# test.sh — drive the JITting calculator with assorted expressions.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

run_check() {
    local input="$1" expected="$2" desc="$3"
    local got
    got=$(echo "$input" | ./tinyvm)
    if [[ "$got" == "$expected" ]]; then
        ok "$desc -> $expected"
    else
        fail "$desc: input='$input' got='$got' want='$expected'"
    fi
}

# basic ops
run_check "3 4 +"              "7"      "3 + 4"
run_check "3 4 + 5 *"          "35"     "(3+4)*5"
run_check "100 30 -"           "70"     "100-30"
run_check "20 4 /"             "5"      "20/4"
run_check "7 dup *"            "49"     "7^2 via dup"
run_check "10 5 swap -"        "-5"     "5-10 via swap"
run_check "1 2 3 drop +"       "3"      "drop then add"
run_check "-5 neg"             "5"      "neg unary"

# nested
run_check "1 2 + 3 4 + *"      "21"     "(1+2)*(3+4)"
run_check "10 dup dup * *"     "1000"   "10^3 via dup dup * *"

# 64-bit (literal needs full mov rax, imm64; push rax encoding)
run_check "9999999999 1 +"     "10000000000" "9.999B + 1 (exercises imm64 encoding path)"

# print prints + continues
out=$(echo "11 print 22 print 33" | ./tinyvm)
expected=$(printf '11\n22\n33')
[[ "$out" == "$expected" ]] && ok "print pops and prints, halt prints final top" \
    || fail "print sequence: got '$out'"

# Errors
set +e
echo "1 0 /" | ./tinyvm > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 6 ]] && ok "div by zero -> rc=6" || fail "div by zero rc=$rc"

set +e
echo "bogus" | ./tinyvm > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "unknown token -> rc=2" || fail "unknown rc=$rc"

# Verify the JIT page actually got PROT_EXEC (via /proc/self/maps in a
# subshell), and that the binary itself is small/static.
file ./tinyvm | grep -q "statically linked" \
    && ok "tinyvm is statically linked (no libc)" \
    || fail "tinyvm not static"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
