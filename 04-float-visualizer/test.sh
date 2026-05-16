#!/usr/bin/env bash
# test.sh — verify floatviz decomposes a handful of well-known float bit
# patterns correctly. Cross-checks against the Python float layout.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# helper: grep a class line out of a given binary's output for a given pattern
check_class() {
    local bin="$1" pattern="$2" want="$3" desc="$4"
    local got
    got=$(./"$bin" "$pattern" | awk -F': +' '/Class/{print $2}')
    if [[ "$got" == "$want" ]]; then ok "$desc"; else fail "$desc: got '$got' want '$want'"; fi
}

# ---- binary32 ---------------------------------------------------------
check_class floatviz 0x00000000 "zero" "+0 classified as zero"
check_class floatviz 0x80000000 "negative zero" "-0 classified"
check_class floatviz 0x3f800000 "normal" "+1.0 is normal"
check_class floatviz 0x7f800000 "+infinity" "+inf classified"
check_class floatviz 0xff800000 "-infinity" "-inf classified"
check_class floatviz 0x7fc00000 "NaN" "qNaN classified"
check_class floatviz 0x00000001 "denormal (subnormal)" "min denormal"
check_class floatviz 0x00800000 "normal" "min positive normal"

# Pi field check
out=$(./floatviz 0x40490fdb)
grep -q "Exponent (e)   : 1" <<<"$out" && ok "pi exponent unbiased = 1" \
    || fail "pi exponent wrong"
grep -q "Mantissa       : 0b10010010000111111011011" <<<"$out" \
    && ok "pi mantissa bits exact" \
    || fail "pi mantissa wrong"
grep -q "Significand    : 1.10010010000111111011011" <<<"$out" \
    && ok "pi significand prefixed with implicit 1" \
    || fail "pi significand wrong"

# Error path
set +e
./floatviz bogus >/dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "bad hex returns exit 2" || fail "bad hex rc=$rc want 2"

# Demo mode prints something for all 12 patterns
n=$(./floatviz | grep -c "^Float bits:")
[[ $n -eq 12 ]] && ok "demo mode dumps 12 patterns" \
    || fail "demo mode count: got $n want 12"

# ---- binary64 ---------------------------------------------------------
check_class floatviz_hard 0x0000000000000000 "zero"           "double +0"
check_class floatviz_hard 0x8000000000000000 "negative zero"  "double -0"
check_class floatviz_hard 0x3ff0000000000000 "normal"         "double +1.0"
check_class floatviz_hard 0x7ff0000000000000 "+infinity"      "double +inf"
check_class floatviz_hard 0xfff0000000000000 "-infinity"      "double -inf"
check_class floatviz_hard 0x7ff8000000000000 "NaN"            "double qNaN"
check_class floatviz_hard 0x0000000000000001 "denormal (subnormal)" "double min denormal"

# Pi double: exponent unbiased = 1, mantissa = 1001001000011111101101010100010001000010110100011000
out=$(./floatviz_hard 0x400921fb54442d18)
grep -q "Exponent (e)   : 1" <<<"$out" && ok "double pi exponent unbiased = 1" \
    || fail "double pi exponent wrong"
grep -q "Mantissa       : 0b1001001000011111101101010100010001000010110100011000" <<<"$out" \
    && ok "double pi mantissa bits exact" \
    || fail "double pi mantissa wrong"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
