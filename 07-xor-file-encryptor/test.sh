#!/usr/bin/env bash
# test.sh — round-trip the encryptor on a variety of inputs, then sanity-
# check against /dev/urandom-sized data.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# ---- helper: round-trip and verify ------------------------------------
round_trip() {
    local bin="$1" key="$2" data_src="$3" desc="$4"
    local plain="$TMP/plain.bin"
    local enc="$TMP/enc.bin"
    local dec="$TMP/dec.bin"
    cp "$data_src" "$plain"
    "./$bin" "$key" "$plain" "$enc"
    "./$bin" "$key" "$enc" "$dec"
    if cmp -s "$plain" "$dec"; then
        ok "$desc"
    else
        fail "$desc: round-trip differs"
        return
    fi
    # Make sure encryption actually changed the bytes (unless key XORs to 0)
    if cmp -s "$plain" "$enc"; then
        # Only a no-op key would do this; flag it.
        case "$key" in
            *$'\0'*) :;;  # NUL-only keys would be no-ops
            *) fail "$desc: ciphertext == plaintext (encryption didn't change anything)";;
        esac
    fi
}

# Inputs to test
echo -n "Hello, world!" > "$TMP/short.txt"
printf '%.0sA' {1..10000} > "$TMP/long_aaa.bin"          # 10 KB of 'A'
head -c 65536 /dev/urandom > "$TMP/random.bin"           # 64 KB random

# ---- basic xorcrypt --------------------------------------------------
round_trip xorcrypt   "key"        "$TMP/short.txt"    "xorcrypt: short text, 3B key"
round_trip xorcrypt   "longerkey"  "$TMP/short.txt"    "xorcrypt: short text, 9B key"
round_trip xorcrypt   "x"          "$TMP/long_aaa.bin" "xorcrypt: 10K A's, 1B key"
round_trip xorcrypt   "abcdefg"    "$TMP/random.bin"   "xorcrypt: 64K random, 7B key"

# ---- challenge: SIMD path (key length divides 16) --------------------
round_trip xorcrypt_hard "AB"     "$TMP/random.bin" "xorcrypt_hard SIMD: 2B key"
round_trip xorcrypt_hard "ABCD"   "$TMP/random.bin" "xorcrypt_hard SIMD: 4B key"
round_trip xorcrypt_hard "ABCDEFGH" "$TMP/random.bin" "xorcrypt_hard SIMD: 8B key"

# ---- challenge: scalar path (key length does NOT divide 16) ----------
round_trip xorcrypt_hard "abc"    "$TMP/random.bin" "xorcrypt_hard scalar: 3B key"
round_trip xorcrypt_hard "abcdefg" "$TMP/random.bin" "xorcrypt_hard scalar: 7B key"

# ---- pipe mode --------------------------------------------------------
out=$(echo -n "Hello, world!" | ./xorcrypt_hard pipe - - | ./xorcrypt_hard pipe - -)
[[ "$out" == "Hello, world!" ]] && ok "xorcrypt_hard pipe mode round-trips" \
    || fail "pipe mode output: '$out'"

# ---- key XORs to a known value ---------------------------------------
# With key 0x42 (single byte 'B'), every byte of /dev/zero becomes 0x42.
# Use `xxd -p -c 64` so the whole output stays on one line.
head -c 32 /dev/zero > "$TMP/zeros"
./xorcrypt B "$TMP/zeros" "$TMP/zeros.enc"
got=$(xxd -p -c 64 < "$TMP/zeros.enc")
want=$(printf '42%.0s' {1..32})
if [[ "$got" == "$want" ]]; then
    ok "xorcrypt: zeros XOR 'B' produces all 0x42"
else
    fail "expected 32 bytes of 0x42, got '$got'"
fi

# ---- error paths -----------------------------------------------------
set +e
./xorcrypt key /nonexistent /tmp/nope 2>/dev/null; rc=$?
set -e
[[ $rc -eq 2 ]] && ok "missing input file -> rc=2" || fail "expected rc=2, got $rc"

set +e
./xorcrypt 2>/dev/null; rc=$?
set -e
[[ $rc -eq 1 ]] && ok "no args -> rc=1 (usage)" || fail "expected rc=1, got $rc"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
