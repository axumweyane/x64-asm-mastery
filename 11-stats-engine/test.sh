#!/usr/bin/env bash
# test.sh — verify computed stats against known-good values.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

check_field() {
    local out="$1" field="$2" expected="$3" desc="$4"
    local got
    got=$(awk -F'= *' "/^$field/{print \$2; exit}" <<<"$out" | tr -d ' ')
    if [[ "$got" == "$expected" ]]; then
        ok "$desc"
    else
        fail "$desc: got '$got' want '$expected'"
    fi
}

# ---- canonical 1..10 ----
out=$(echo "1 2 3 4 5 6 7 8 9 10" | ./stats)
check_field "$out" "count"    "10"       "1..10: count"
check_field "$out" "sum"      "55"       "1..10: sum"
check_field "$out" "min"      "1"        "1..10: min"
check_field "$out" "max"      "10"       "1..10: max"
check_field "$out" "mean"     "5.500000" "1..10: mean"
check_field "$out" "median"   "5.500000" "1..10: median (even N)"
check_field "$out" "variance" "8.250000" "1..10: variance"
check_field "$out" "stddev"   "2.872281" "1..10: stddev"

# ---- 1..9 (odd N, median is integer) ----
out=$(echo "1 2 3 4 5 6 7 8 9" | ./stats)
check_field "$out" "median"   "5"        "1..9: median is integer 5"

# ---- single value ----
out=$(echo "42" | ./stats)
check_field "$out" "count"    "1"        "singleton: count"
check_field "$out" "mean"     "42.000000" "singleton: mean"
check_field "$out" "variance" "0.000000"  "singleton: variance"
check_field "$out" "stddev"   "0.000000"  "singleton: stddev"

# ---- negative values ----
out=$(echo "-5 -3 -1 1 3 5" | ./stats)
check_field "$out" "mean"     "0.000000" "symmetric: mean 0"

# ---- large stream ----
out=$(seq 1 1000 | ./stats)
check_field "$out" "count"    "1000"     "seq 1..1000: count"
check_field "$out" "sum"      "500500"   "seq 1..1000: sum"
# For 1..n, variance (pop) = (n^2 - 1)/12 = 999999/12 = 83333.25
check_field "$out" "variance" "83333.250000" "seq 1..1000: variance"

# ---- whitespace tolerance: mixed separators ----
out=$(printf "1\t2 3\n4,5\n6 7 8 9 10\n" | ./stats)
check_field "$out" "count"    "10"       "mixed whitespace separators"
check_field "$out" "sum"      "55"       "mixed whitespace: sum"

# ---- error: no data ----
set +e
echo "" | ./stats > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "empty input rc=2" || fail "empty input rc=$rc"

# ---- challenge: population vs sample variance ----
out=$(echo "1 2 3 4 5 6 7 8 9 10" | ./stats_hard)
# pop variance = 8.25, sample variance = 8.25 * 10/9 = 9.166...
grep -q "variance (population, /n)     = 8.250000" <<<"$out" \
    && ok "challenge: 1..10 population variance = 8.250000" \
    || fail "challenge pop var wrong: $(grep population <<<"$out")"
grep -q "variance (sample,     /(n-1)) = 9.166667" <<<"$out" \
    && ok "challenge: 1..10 sample variance = 9.166667" \
    || fail "challenge samp var wrong: $(grep sample <<<"$out")"

# ---- challenge: singleton sample-variance is "undefined" ----
out=$(echo "42" | ./stats_hard)
grep -q "sample variance undefined" <<<"$out" \
    && ok "challenge: singleton sample variance flagged undefined" \
    || fail "challenge: singleton should flag undefined"

# ---- challenge agreement vs python (numerical sanity) -----
out=$(echo "1 2 3 4 5 6 7 8 9 10" | ./stats_hard)
basic_var=$(echo "1 2 3 4 5 6 7 8 9 10" | ./stats | awk -F'= *' '/variance/{print $2}' | tr -d ' ')
challenge_var=$(awk -F'= *' '/variance \(population/{print $2; exit}' <<<"$out" | tr -d ' ')
[[ "$basic_var" == "$challenge_var" ]] \
    && ok "basic and Welford give the same population variance on 1..10" \
    || fail "basic=$basic_var Welford=$challenge_var"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
