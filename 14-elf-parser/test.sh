#!/usr/bin/env bash
# test.sh — verify asmelf output against a couple of trustworthy binaries.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- basic: /bin/ls --------------------------------------------------
out=$(./asmelf /bin/ls)
grep -q "Class:.*ELFCLASS64" <<<"$out"      && ok "ls is ELFCLASS64"        || fail "no ELFCLASS64"
grep -q "Data:.*little-endian" <<<"$out"     && ok "ls is little-endian"     || fail "endian wrong"
grep -q "Machine:.*x86_64" <<<"$out"         && ok "ls machine x86_64"       || fail "machine"
grep -q "Type:.*DYN" <<<"$out"               && ok "ls is DYN (PIE)"         || fail "type wrong"
grep -q "Program Headers" <<<"$out"          && ok "has Program Headers"     || fail "no PH"
grep -q "Section Headers" <<<"$out"          && ok "has Section Headers"     || fail "no SH"
grep -qE "LOAD .* R-X" <<<"$out"             && ok "found R-X LOAD segment"  || fail "no R-X load"

# Section names: every interesting section should show up
for sec in .interp .text .rodata .data .bss .dynamic .symtab .strtab .shstrtab; do
    if grep -q "$sec" <<<"$out"; then
        ok "section name visible: $sec"
    else
        # Some sections (like .symtab) may be absent on a stripped binary; not fatal.
        case "$sec" in
            .symtab|.strtab) : ;;  # stripped ls won't have these
            *) fail "section missing: $sec" ;;
        esac
    fi
done

# ---- basic: parse ourselves ---------------------------------------
out=$(./asmelf ./asmelf)
grep -q "Class:.*ELFCLASS64" <<<"$out" \
    && ok "asmelf can parse its own ELF" \
    || fail "self-parse failed"

# ---- error handling -----------------------------------------------
set +e
./asmelf /nonexistent > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "missing file -> rc=2" || fail "missing file rc=$rc"

set +e
./asmelf /etc/hosts > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 4 ]] && ok "non-ELF -> rc=4 (magic mismatch)" \
    || fail "non-ELF rc=$rc (want 4)"

set +e
./asmelf > /dev/null 2>&1; rc=$?
set -e
[[ $rc -eq 1 ]] && ok "no args -> rc=1" || fail "no args rc=$rc"

# ---- challenge: dump symbols --------------------------------------
out=$(./asmelf_hard /bin/ls 2>&1)
grep -q "Symbol Tables" <<<"$out"  && ok "challenge prints Symbol Tables" || fail "no header"

# /bin/ls's .dynsym should include these (modern Ubuntu's ls uses
# FORTIFY's __printf_chk, not plain printf, so we don't check printf).
for sym in abort getenv strncmp __libc_start_main; do
    grep -qE "[[:space:]]$sym$" <<<"$out" && ok "challenge sees libc symbol '$sym' in /bin/ls" \
        || fail "missing $sym"
done

# Self-parse with debug symbols should yield more symbols
nsyms=$(./asmelf_hard ./asmelf_hard 2>&1 | grep -cE "^[[:space:]]+[0-9]+ ")
[[ $nsyms -ge 1 ]] && ok "challenge: self-parse emits $nsyms symbol lines" \
    || fail "challenge self-parse: $nsyms symbols"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
