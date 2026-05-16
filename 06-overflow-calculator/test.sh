#!/usr/bin/env bash
# test.sh — exercise both flag-detection paths.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# Run ofcalc and pluck CF and OF values out of the output.
extract_flags() {
    local out="$1"
    local cf of
    cf=$(awk -F': +' '/CF .*overflow.*borrow/{print $2}' <<<"$out")
    of=$(awk -F': +' '/OF .*signed/{print $2}' <<<"$out")
    echo "$cf $of"
}

check() {
    local a="$1" op="$2" b="$3" want_cf="$4" want_of="$5" desc="$6"
    set +e
    out=$(./ofcalc "$a" "$op" "$b" 2>&1)
    set -e
    read got_cf got_of < <(extract_flags "$out")
    if [[ "$got_cf" == "$want_cf" && "$got_of" == "$want_of" ]]; then
        ok "$desc -> CF=$got_cf OF=$got_of"
    else
        fail "$desc: got CF=$got_cf OF=$got_of, want CF=$want_cf OF=$want_of"
    fi
}

# ---- addition ---------------------------------------------------------
check 12 + 30 0 0 "12 + 30 fits both"
check 0x7fffffffffffffff + 1 0 1 "INT64_MAX + 1: signed overflow"
check -1 + 1 1 0 "-1 + 1: unsigned carry"
check -1 + -1 1 0 "-1 + -1: unsigned carry, signed -2"
check 0x7fffffffffffffff + 0x7fffffffffffffff 0 1 "INT64_MAX + INT64_MAX"

# ---- subtraction ------------------------------------------------------
check 0 - 1 1 0 "0 - 1: unsigned borrow"
check 0x8000000000000000 - 1 0 1 "INT64_MIN - 1: signed overflow"
check 5 - 3 0 0 "5 - 3 fits both"
# INT64_MAX - (-1) = INT64_MIN: CF=1 (0x7FFF... < 0xFFFF... unsigned, so borrow),
# AND OF=1 (signed overflow: positive minus negative landed on negative)
check 0x7fffffffffffffff - -1 1 1 "INT64_MAX - (-1) = INT64_MIN: both CF & OF set"

# ---- multiplication ---------------------------------------------------
check 2 '*' 3 0 0 "2 * 3 fits"
check 0xffffffffffffffff '*' 2 1 0 "UINT64_MAX * 2 unsigned-overflows but fits signed (-2)"
check 0x4000000000000000 '*' 2 0 1 "2^62 * 2 signed-overflows but fits unsigned"

# ---- division ---------------------------------------------------------
out=$(./ofcalc 10 / 3 2>&1)
read got_cf got_of < <(extract_flags "$out")
[[ "$got_cf$got_of" == "00" ]] && ok "10 / 3 has no overflow flags set" \
    || fail "10 / 3 flags: $got_cf $got_of"

# Division by zero detected
set +e
./ofcalc 10 / 0 >/dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "div by zero -> rc=2" || fail "div by zero rc=$rc"

# LONG_MIN / -1 detected
set +e
./ofcalc 0x8000000000000000 / -1 >/dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "INT64_MIN / -1 -> rc=2" || fail "LONG_MIN/-1 rc=$rc"

# ---- exit-code contract -----------------------------------------------
set +e
./ofcalc 1 + 1 >/dev/null; rc=$?
set -e
[[ $rc -eq 0 ]] && ok "no overflow -> rc=0" || fail "expected rc=0 got $rc"
set +e
./ofcalc -1 + 1 >/dev/null; rc=$?
set -e
[[ $rc -eq 1 ]] && ok "any overflow -> rc=1" || fail "expected rc=1 got $rc"

# ---- challenge 128-bit -----------------------------------------------
# ofcalc_hard exits non-zero on overflow (same convention as the
# basic ofcalc), so command substitutions die under `set -e`. Wrap.
set +e
out=$(./ofcalc_hard 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF + 0x1)
set -e
grep -q "result  = 0x00000000000000000000000000000000" <<<"$out" \
    && ok "challenge: UINT128_MAX + 1 wraps to 0" \
    || fail "UINT128_MAX+1 result wrong"
grep -q "overflow .* = 1" <<<"$out" \
    && ok "challenge: UINT128_MAX + 1 overflow=1" \
    || fail "UINT128_MAX+1 overflow flag wrong"

set +e
out=$(./ofcalc_hard 0xFFFFFFFFFFFFFFFF '*' 0xFFFFFFFFFFFFFFFF)
set -e
# (2^64 - 1)^2 = 2^128 - 2^65 + 1 = 0xFFFFFFFFFFFFFFFE0000000000000001
grep -q "result  = 0xfffffffffffffffe0000000000000001" <<<"$out" \
    && ok "challenge: (2^64-1)^2 has expected low 128 bits" \
    || fail "(2^64-1)^2 wrong: $(grep result <<<"$out")"
grep -q "overflow .* = 0" <<<"$out" \
    && ok "challenge: (2^64-1)^2 fits in 128 bits (no upper limbs)" \
    || fail "(2^64-1)^2 overflow flag wrong"

# Borrow chain on subtract: 0 - 1 = -1 in two's complement 128-bit
set +e
out=$(./ofcalc_hard 0x0 - 0x1)
set -e
grep -q "result  = 0xffffffffffffffffffffffffffffffff" <<<"$out" \
    && ok "challenge: 0 - 1 = all-ones in 128 bits (borrow chain works)" \
    || fail "128-bit 0-1 wrong"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
