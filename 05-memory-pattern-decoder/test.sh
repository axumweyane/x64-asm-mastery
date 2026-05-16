#!/usr/bin/env bash
# test.sh — generate tiny sample files with known magic bytes and check
# magicdec identifies them.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Build sample files
printf '\x89PNG\r\n\x1a\n----'           > "$TMP/sample.png"
printf 'PK\x03\x04zzzzzzzzzzzz'          > "$TMP/sample.zip"
printf 'PK\x05\x06zzzzzzzzzzzz'          > "$TMP/empty.zip"
printf 'GIF87a----'                      > "$TMP/old.gif"
printf 'GIF89a----'                      > "$TMP/new.gif"
printf '\xFF\xD8\xFF\xE0...'             > "$TMP/sample.jpg"
printf '\x1f\x8b\x08\x00...'             > "$TMP/sample.gz"
printf '\xFD7zXZ\x00\x00\x00'            > "$TMP/sample.xz"
printf '7z\xBC\xAF\x27\x1C'              > "$TMP/sample.7z"
printf 'BZh91111'                        > "$TMP/sample.bz2"
printf '\x00asm\x01\x00\x00\x00'         > "$TMP/sample.wasm"
printf '%%PDF-1.4 some text'             > "$TMP/sample.pdf"
printf 'BMxxxxxxxxxxxx'                  > "$TMP/sample.bmp"
printf 'MZxxxxxxxxxxxx'                  > "$TMP/sample.exe"
printf '\xCE\xFA\xED\xFEjunk'            > "$TMP/macho32"
printf '\xCF\xFA\xED\xFEjunk'            > "$TMP/macho64"
printf 'just plain text, nothing more'   > "$TMP/text.txt"
printf '\xDE\xAD\xBE\xEF\x00\x01\x02\x03' > "$TMP/binary.dat"
printf ''                                > "$TMP/empty"

check() {
    local file="$1" expected_re="$2" desc="$3"
    local got
    got=$(./magicdec "$file" 2>&1)
    if grep -qE "$expected_re" <<<"$got"; then
        ok "$desc"
    else
        fail "$desc: got '$got'"
    fi
}

check "$TMP/sample.png"   "PNG image"          "PNG detected"
check "$TMP/sample.zip"   "ZIP archive"        "ZIP (PK\\x03\\x04) detected"
check "$TMP/empty.zip"    "ZIP archive"        "ZIP (PK\\x05\\x06) detected"
check "$TMP/old.gif"      "GIF image \(87a\)"  "GIF87a detected"
check "$TMP/new.gif"      "GIF image \(89a\)"  "GIF89a detected"
check "$TMP/sample.jpg"   "JPEG image"         "JPEG detected"
check "$TMP/sample.gz"    "gzip compressed"    "gzip detected"
check "$TMP/sample.xz"    "xz compressed"      "xz detected"
check "$TMP/sample.7z"    "7-Zip archive"      "7z detected"
check "$TMP/sample.bz2"   "bzip2 compressed"   "bzip2 detected"
check "$TMP/sample.wasm"  "WebAssembly module" "WebAssembly detected"
check "$TMP/sample.pdf"   "PDF document"       "PDF detected"
check "$TMP/sample.bmp"   "BMP image"          "BMP detected"
check "$TMP/sample.exe"   "PE/MZ"              "PE/MZ detected"
check "$TMP/macho32"      "Mach-O \(32-bit\)"  "Mach-O 32 detected"
check "$TMP/macho64"      "Mach-O \(64-bit\)"  "Mach-O 64 detected"
check "$TMP/text.txt"     "ASCII text"         "text fallback works"
check "$TMP/binary.dat"   "unknown / data"     "unknown data labelled"
check "$TMP/empty"        "\\(empty file\\)"   "empty file detected"

# ELF on a real binary
check /bin/ls "ELF" "ELF detected on /bin/ls"

# ---- challenge ELF parsing -------------------------------------------
out=$(./magicdec_hard /bin/ls)
grep -q "ELFCLASS64" <<<"$out"        && ok "challenge: ls is ELFCLASS64"        || fail "ls class wrong"
grep -q "ELFDATA2LSB" <<<"$out"       && ok "challenge: ls is little-endian"     || fail "ls endian wrong"
grep -q "EM_X86_64" <<<"$out"         && ok "challenge: ls machine is x86-64"    || fail "ls machine wrong"
grep -qE "type +.*ET_DYN" <<<"$out"   && ok "challenge: ls is ET_DYN (PIE)"      || fail "ls type wrong"
grep -qE "entry +.*0x[0-9a-f]+" <<<"$out" && ok "challenge: ls has entry addr"    || fail "no entry"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
