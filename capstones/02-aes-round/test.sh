#!/usr/bin/env bash
# test.sh — run the AES round capstone and check the cross-validation.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

# Check the host CPU has AES-NI before running anything.
if ! grep -qw aes /proc/cpuinfo; then
    echo "skip: host CPU lacks AES-NI"
    exit 0
fi
ok "host CPU advertises AES-NI"

make -s all

out=$(./aesround)

# Cross-check
grep -q "table == aesni: MATCH" <<<"$out" \
    && ok "table and AES-NI agree (XOR == 0)" \
    || fail "implementations disagree: $out"

# The FIPS-197 Appendix B test vector after one round of state =
# 328831e0... with key = 2b7e1516... is eae82cbbcb13806f95c72afbc30988f3.
grep -q "table : eae82cbbcb13806f95c72afbc30988f3" <<<"$out" \
    && ok "table round matches the FIPS-197 round-1 known answer" \
    || fail "table round wrong: $(grep '^table' <<<"$out")"
grep -q "aesni : eae82cbbcb13806f95c72afbc30988f3" <<<"$out" \
    && ok "AES-NI matches the FIPS-197 round-1 known answer" \
    || fail "AES-NI wrong: $(grep '^aesni' <<<"$out")"

# Speedup: AES-NI should win by at least 4x. (Mine usually wins by ~30x.)
ratio=$(awk -F'= ' '/speedup table\/aesni/{print $2}' <<<"$out" | cut -d. -f1)
[[ -n "$ratio" && $ratio -ge 4 ]] \
    && ok "AES-NI is at least 4x faster than the table version (got ${ratio}x)" \
    || fail "AES-NI speedup ${ratio} below 4x"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
