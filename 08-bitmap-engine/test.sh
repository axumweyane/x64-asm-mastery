#!/usr/bin/env bash
# test.sh — exercise bitmap and bitmap_hard.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- basic bitmap (each invocation starts fresh) ---------------------
[[ "$(./bitmap count)" == "0" ]] && ok "empty bitmap popcount=0" \
    || fail "expected 0 got $(./bitmap count)"
[[ "$(./bitmap ffs)" == "-1" ]] && ok "empty ffs == -1" \
    || fail "ffs expected -1"
[[ "$(./bitmap test 0)" == "0" ]] && ok "test 0 of empty == 0" \
    || fail "test of empty wrong"

# Demo verb output sanity
demo=$(./bitmap demo)
grep -q "initial:  0000000000000000 0000000000000000 0000000000000000 0000000000000000" <<<"$demo" \
    && ok "demo: initial bitmap is all zeros" \
    || fail "demo initial wrong"
grep -q "after set 5, 17, 200:.*0000000000020020" <<<"$demo" \
    && ok "demo: bits 5,17 produce word0 = 0x20020" \
    || fail "demo word0 after sets wrong"
grep -q "after set 5, 17, 200:.*0000000000000100" <<<"$demo" \
    && ok "demo: bit 200 lands in word3 bit 8 (0x100)" \
    || fail "demo word3 after sets wrong"
grep -q "popcount: 3" <<<"$demo" && ok "demo: popcount after 3 sets = 3" \
    || fail "demo popcount wrong"
grep -q "ffs:      5" <<<"$demo" && ok "demo: ffs after 3 sets = 5" \
    || fail "demo ffs wrong"
grep -q "after setrange 64..72:.*00000000000001ff" <<<"$demo" \
    && ok "demo: setrange 64..72 sets 9 bits in word1 (0x1FF)" \
    || fail "demo setrange wrong"
# Final popcount = 3 (first sets) + 9 (range) = 12
grep -q "popcount: 12" <<<"$demo" \
    && ok "demo: final popcount = 12" \
    || fail "demo final popcount wrong"

# Range checks
set +e
./bitmap set 256 2>/dev/null; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "set 256 (out of range) rejected" || fail "OOR not detected"

# ---- challenge: enum -------------------------------------------------
out=$(./bitmap_hard enum 0x0)
[[ "$out" == "" ]] && ok "enum 0x0 emits no bits" || fail "enum 0x0: '$out'"

out=$(./bitmap_hard enum 0x1)
[[ "$out" == "0 " ]] && ok "enum 0x1 == '0 '" || fail "enum 0x1: '$out'"

out=$(./bitmap_hard enum 0xCAFE)
expected="1 2 3 4 5 6 7 9 11 14 15 "
[[ "$out" == "$expected" ]] && ok "enum 0xCAFE matches expected indices" \
    || fail "enum 0xCAFE: got '$out' want '$expected'"

# Highest bit
out=$(./bitmap_hard enum 0x8000000000000000)
[[ "$out" == "63 " ]] && ok "enum highest bit (bit 63)" \
    || fail "enum 0x8000... '$out'"

# ---- challenge: AND / OR / XOR / DIFF -------------------------------
out=$(./bitmap_hard and  0xff00 0x0ff0)
grep -q "0000000000000f00" <<<"$out" && grep -q "popcnt=4" <<<"$out" \
    && ok "AND 0xFF00 & 0x0FF0 == 0x0F00 popcnt 4" \
    || fail "AND wrong: $out"

out=$(./bitmap_hard or   0xff00 0x0ff0)
grep -q "000000000000fff0" <<<"$out" && grep -q "popcnt=12" <<<"$out" \
    && ok "OR  0xFF00 | 0x0FF0 == 0xFFF0 popcnt 12" \
    || fail "OR wrong: $out"

out=$(./bitmap_hard xor  0xff00 0x0ff0)
grep -q "000000000000f0f0" <<<"$out" && grep -q "popcnt=8" <<<"$out" \
    && ok "XOR 0xFF00 ^ 0x0FF0 == 0xF0F0 popcnt 8" \
    || fail "XOR wrong: $out"

out=$(./bitmap_hard diff 0xffff 0x0f0f)
grep -q "000000000000f0f0" <<<"$out" && grep -q "popcnt=8" <<<"$out" \
    && ok "DIFF 0xFFFF & ~0x0F0F == 0xF0F0 popcnt 8" \
    || fail "DIFF wrong: $out"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
