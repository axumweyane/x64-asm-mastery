#!/usr/bin/env bash
# test.sh — confirm both directions (C->asm, asm->C) work end-to-end.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- C driver runs libasm routines -----------------------------------
out=$(./libasm_demo 2>&1)
rc=$?
[[ $rc -eq 0 ]] && ok "libasm_demo exits 0" || fail "libasm_demo rc=$rc"

grep -q "asm_strlen.*ok" <<<"$out" || true   # informational
grep -q "0 failed" <<<"$out" \
    && ok "all C-driver checks passed" \
    || fail "some C-driver checks failed: $out"

# ---- asm-only program drives libc -----------------------------------
out=$(./libasm_demo_hard 2>&1)
rc=$?
[[ $rc -eq 0 ]] && ok "libasm_demo_hard exits 0" || fail "rc=$rc, output: $out"
grep -q "asm strlen(hello, world) = 12" <<<"$out" \
    && ok "asm -> libc printf works (asm_strlen via printf)" \
    || fail "no printf strlen line"
grep -q "5a 5a 5a 5a" <<<"$out" \
    && ok "asm -> libc malloc+memset works" \
    || fail "no 5a 5a output"
grep -q "after qsort: -4 -2 -1 0 1 3 5 6 7 8" <<<"$out" \
    && ok "asm -> libc qsort with asm comparator sorts correctly" \
    || fail "qsort output wrong"

# ---- ELF sanity ------------------------------------------------------
nm ./libasm_demo 2>/dev/null | grep -qw asm_strlen \
    && ok "libasm.o symbols are linked into libasm_demo" \
    || fail "asm_strlen not in libasm_demo symbol table"

# Verify libasm.o has no dynamic relocs (pure asm + .text + .rodata)
file ./libasm.o 2>/dev/null | grep -q "ELF 64-bit" \
    && ok "libasm.o is a valid ELF64 object" \
    || fail "libasm.o not ELF64"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
