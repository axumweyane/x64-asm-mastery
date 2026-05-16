#!/usr/bin/env bash
# test.sh — run a battery of postfix programs through both VMs.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# basic: bin "$1" with input "$2" and expected output line "$3"
run_check() {
    local bin="$1" input="$2" expected="$3" desc="$4"
    local got
    got=$(echo "$input" | ./"$bin")
    if [[ "$got" == "$expected" ]]; then
        ok "$desc -> $expected"
    else
        fail "$desc: got '$got' want '$expected'"
    fi
}

# ---- basic project ---------------------------------------------------
run_check postvm "3 4 +"               "7"   "3 4 +"
run_check postvm "3 4 + 5 *"           "35"  "(3+4)*5"
run_check postvm "10 2 / 3 -"          "2"   "10/2 - 3"
run_check postvm "17 5 mod"            "2"   "17 mod 5"
run_check postvm "7 dup *"             "49"  "7 * 7 via dup"
run_check postvm "-5 abs"              "5"   "abs(-5)"
run_check postvm "3 4 swap -"          "1"   "swap then sub"
run_check postvm "10 20 over"          "10"  "over duplicates 2nd of 3 (top is 10)"
run_check postvm "1 2 3 depth"         "3"   "depth reports 3"
run_check postvm "5 drop 7"            "7"   "drop removes top"
run_check postvm "1 2 3 clear 42"      "42"  "clear empties stack"
run_check postvm "1 2 3 swap2 print print print" "$(printf '2\n1\n3')" "swap2 rotates top 3"

# Errors:
set +e
echo "+ +" | ./postvm > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 3 ]] && ok "underflow exit code 3" || fail "underflow rc=$rc"

set +e
echo "wat" | ./postvm > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "unknown token exit code 2" || fail "unknown rc=$rc"

set +e
echo "1 0 /" | ./postvm > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 4 ]] && ok "div by zero exit code 4" || fail "div0 rc=$rc"

# ---- challenge -------------------------------------------------------
run_check postvm_hard "3 4 +"          "7"   "challenge: 3 4 +"
run_check postvm_hard "3 4 + 5 *"      "35"  "challenge: compound expr"
run_check postvm_hard "7 dup *"        "49"  "challenge: 7 dup *"
run_check postvm_hard "1 2 3 swap print print print" "$(printf '2\n3\n1')" "challenge: swap + 3x print"

# Comparing two VMs on the same input
out1=$(echo "100 200 + 50 - 4 *" | ./postvm)
out2=$(echo "100 200 + 50 - 4 *" | ./postvm_hard)
[[ "$out1" == "$out2" ]] && ok "both VMs agree on (100+200-50)*4" \
    || fail "VMs disagree: basic=$out1 challenge=$out2"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
