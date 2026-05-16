#!/usr/bin/env bash
# test.sh — verify both sorts succeed (assert_sorted passes), and the
# challenge confirms branchless wins on unpredictable data.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- basic: sorts produce correct results ----------------------------
for n in 1 2 8 16 64 256 1024; do
    out=$(./bsort "$n" 5 2>&1)
    rc=$?
    [[ $rc -eq 0 ]] || { fail "bsort n=$n rc=$rc"; continue; }
    grep -q "branchy" <<<"$out" && grep -q "branchless" <<<"$out" \
        && ok "bsort n=$n: both routines ran, output sorted (assert_sorted passed)" \
        || fail "bsort n=$n missing routine output"
done

# ---- basic: invalid N rejected ----------------------------------------
set +e
./bsort 9999 5 >/dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "N > MAX_N rejected with rc=2" || fail "N > MAX_N rc=$rc"

# ---- basic: output mentions both speedup formats ---------------------
out=$(./bsort 32 100)
grep -qE "speedup .* = [0-9]+\.[0-9]{2}" <<<"$out" \
    && ok "basic speedup formatted as X.YY" \
    || fail "speedup format wrong: $out"

# ---- challenge: correctness (all 3 routines agree) -------------------
out=$(./bsort_hard 65536 50 2>&1)
rc=$?
[[ $rc -eq 0 ]] && ok "challenge: all 3 count routines agree" \
    || fail "challenge rc=$rc (disagree?): $out"

# ---- challenge: branchless beats branchy on 50/50 data ---------------
# Extract the integer-part of the ratios
setcc_ratio=$(awk -F'= ' '/branchy \/ setcc/{print $2}' <<<"$out" | cut -d. -f1)
cmov_ratio=$(awk -F'= ' '/branchy \/ cmov/{print $2}' <<<"$out" | cut -d. -f1)

if [[ -n "$setcc_ratio" && $setcc_ratio -ge 2 ]]; then
    ok "challenge: SETG branchless is at least 2x branchy (got ${setcc_ratio}x)"
else
    fail "challenge: SETG ratio = ${setcc_ratio}, want >= 2"
fi

if [[ -n "$cmov_ratio" && $cmov_ratio -ge 2 ]]; then
    ok "challenge: CMOV branchless is at least 2x branchy (got ${cmov_ratio}x)"
else
    fail "challenge: CMOV ratio = ${cmov_ratio}, want >= 2"
fi

# Per-element should be in the same order of magnitude as cycles
grep -q "per element cycles:" <<<"$out" \
    && ok "challenge prints per-element cost lines" \
    || fail "no per-element line"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
