#!/usr/bin/env bash
# test.sh — verify reginsp produces the expected dump.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

out=$(./reginsp)

# All 16 register names should appear, each with our seeded pattern
# (except RSP, which we left alone and only logged).
for reg in RAX RBX RCX RDX RSI RDI RBP R8 R9 R10 R11 R12 R13 R14 R15; do
    grep -q "^$reg" <<<"$out" && ok "reginsp lists $reg" \
        || fail "reginsp missing $reg"
done

# Seeded pattern check: RAX should end in ...000000 (index 0)
grep -q "RAX .* = 0x00cafebabe000000" <<<"$out" \
    && ok "RAX shows seeded pattern (low byte 0x00)" \
    || fail "RAX seed pattern wrong"

# R15 (index 15) should end in 0f
grep -q "R15 .* = 0x00cafebabe00000f" <<<"$out" \
    && ok "R15 shows seeded pattern (low byte 0x0f)" \
    || fail "R15 seed pattern wrong"

# RSP should be a stack-y address, not the seed
if grep -q "RSP .* = 0x00cafebabe" <<<"$out"; then
    fail "RSP appears to have been clobbered with seed"
else
    ok "RSP preserved (real stack pointer logged)"
fi

# Flag table: forced ZF=1 and CF=1 prior to PUSHFQ.
grep -qE "ZF \(zero\) +1" <<<"$out" && ok "ZF=1 in dump" \
    || fail "ZF should be 1"
grep -qE "CF \(carry\) +1" <<<"$out" && ok "CF=1 in dump" \
    || fail "CF should be 1"

# All 14 flag names should appear.
for f in CF PF AF ZF SF TF IF DF OF NT RF VM AC ID; do
    grep -q "^$f " <<<"$out" && ok "flag table includes $f" \
        || fail "flag table missing $f"
done

# ---- challenge -------------------------------------------------------
out2=$(./reginsp_hard)

grep -q "^Vendor: " <<<"$out2" && ok "challenge prints vendor" || fail "no vendor"
grep -q "^Brand:  " <<<"$out2" && ok "challenge prints brand string" || fail "no brand"
grep -q "MXCSR" <<<"$out2" && ok "challenge prints MXCSR section" || fail "no MXCSR"
# default MXCSR after process start is 0x1F80
grep -q "0x00001f80" <<<"$out2" && ok "MXCSR == 0x1F80 (default)" \
    || fail "MXCSR not 0x1F80; default may differ on this CPU (informational only)"
grep -q "Rounding mode" <<<"$out2" && ok "challenge prints rounding mode" || fail "no rounding mode"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
