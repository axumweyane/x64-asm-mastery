#!/usr/bin/env bash
# test.sh — drive both REPLs with scripted inputs and verify the
# computed flag deltas match what the ISA says.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- basic: INT64_MAX + 1 ---------------------------------------------
out=$(printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch | tail -2)
grep -q "OF=1" <<<"$out" && ok "add INT64_MAX+1: OF=1"     || fail "OF wrong"
grep -q "CF=0" <<<"$out" && ok "add INT64_MAX+1: CF=0"     || fail "CF wrong"
grep -q "SF=1" <<<"$out" && ok "add INT64_MAX+1: SF=1"     || fail "SF wrong"
grep -q "ZF=0" <<<"$out" && ok "add INT64_MAX+1: ZF=0"     || fail "ZF wrong"
grep -q "AF=1" <<<"$out" && ok "add INT64_MAX+1: AF=1"     || fail "AF wrong"
grep -q "PF=1" <<<"$out" && ok "add INT64_MAX+1: PF=1"     || fail "PF wrong"

# ---- basic: 0 + 0 ----------------------------------------------------
out=$(printf 'set a 0\nset b 0\nadd\n' | ./flagwatch | tail -2)
grep -q "ZF=1" <<<"$out" && ok "0 + 0: ZF=1" || fail "ZF should be 1"
grep -q "CF=0" <<<"$out" && ok "0 + 0: CF=0" || fail "CF should be 0"

# ---- basic: -1 + 1 (unsigned carry, no signed overflow) --------------
out=$(printf 'set a -1\nset b 1\nadd\n' | ./flagwatch | tail -2)
grep -q "CF=1" <<<"$out" && ok "-1 + 1: CF=1 (unsigned carry)" || fail "CF should be 1"
grep -q "OF=0" <<<"$out" && ok "-1 + 1: OF=0 (no signed ovf)" || fail "OF should be 0"
grep -q "ZF=1" <<<"$out" && ok "-1 + 1: ZF=1 (result is 0)"   || fail "ZF should be 1"

# ---- basic: xor a, a clears CF and OF --------------------------------
# (we don't have "xor a, a" — use a value equal to itself via set+set+xor)
out=$(printf 'set a 0x12345678\nset b 0x12345678\nxor\n' | ./flagwatch | tail -2)
grep -q "ZF=1" <<<"$out" && ok "xor of equal values: ZF=1" || fail "xor ZF wrong"
grep -q "CF=0" <<<"$out" && ok "xor always clears CF"      || fail "xor CF wrong"
grep -q "OF=0" <<<"$out" && ok "xor always clears OF"      || fail "xor OF wrong"

# ---- basic: cmp 5,3 (a > b unsigned and signed) ----------------------
out=$(printf 'set a 5\nset b 3\ncmp\n' | ./flagwatch | tail -2)
grep -q "ZF=0" <<<"$out" && ok "cmp 5,3 ZF=0"               || fail "ZF should be 0"
grep -q "CF=0" <<<"$out" && ok "cmp 5,3 CF=0 (a >= b unsigned)" || fail "CF wrong"

# ---- basic: cmp 3,5 (a < b unsigned) --------------------------------
out=$(printf 'set a 3\nset b 5\ncmp\n' | ./flagwatch | tail -2)
grep -q "CF=1" <<<"$out" && ok "cmp 3,5 CF=1 (a < b)"       || fail "CF wrong"
grep -q "SF=1" <<<"$out" && ok "cmp 3,5 SF=1 (3-5 negative)" || fail "SF wrong"

# ---- basic: inc INT64_MAX overflows but does NOT touch CF ----------
out=$(printf 'set a 0x7fffffffffffffff\ninc\n' | ./flagwatch | tail -1)
grep -q "OF=1" <<<"$out" && ok "inc INT64_MAX: OF=1" || fail "inc OF wrong"
# CF must not be marked changed (INC doesn't modify CF) — that's hard
# to verify directly here; we just check the OF flag did the right thing.

# ---- challenge: tabular trace output --------------------------------
out=$(printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch_hard)
grep -q "^op " <<<"$out" && ok "challenge prints column header" || fail "no header"
# Last line should have all 6 flag values; the changed column must
# include OF (signed overflow on add).
last=$(grep "^add" <<<"$out")
grep -qE "OF " <<<"$last" && ok "challenge: 'add' line lists OF in changed column" \
    || fail "challenge OF marker missing: '$last'"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
