#!/usr/bin/env bash
# test.sh — build the vuln target and run the ROP exploit.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ELF must NOT be PIE (we hardcoded gadget addresses)
file ./vuln | grep -q 'ELF 64-bit LSB executable' \
    && ok "vuln is a non-PIE executable" \
    || fail "vuln should be ET_EXEC (not PIE)"

# Symbols must be visible
nm ./vuln 2>/dev/null | grep -qw useful_gadgets \
    && ok "useful_gadgets symbol is present" \
    || fail "useful_gadgets not exported"
nm ./vuln 2>/dev/null | grep -qw success_msg \
    && ok "success_msg symbol is present" \
    || fail "success_msg not exported"

# The "behaved" path: feed a short input, expect "returned safely"
out=$(printf "hi\n" | ./vuln 2>&1)
grep -q "returned safely" <<<"$out" \
    && ok "vuln runs benign input without crashing" \
    || fail "benign input went sideways: $out"

# Run the exploit
out=$(python3 exploit.py 2>&1)
rc=$?
echo "----- exploit output -----"
sed 's/^/  /' <<<"$out"
echo "--------------------------"
[[ $rc -eq 0 ]] && ok "exploit.py exited 0" || fail "exploit.py rc=$rc"

grep -q "exploit successful: ROP chain executed" <<<"$out" \
    && ok "ROP write() syscall printed the flag" \
    || fail "no success message in exploit output"

grep -q "child exit status: 42" <<<"$out" \
    && ok "ROP exit() syscall produced status 42" \
    || fail "child didn't exit 42"

grep -q "both gadgets in the chain executed" <<<"$out" \
    && ok "exploit declared success" \
    || fail "exploit didn't declare success"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
