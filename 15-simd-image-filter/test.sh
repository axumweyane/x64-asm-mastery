#!/usr/bin/env bash
# test.sh — exercise the SIMD lecture binaries.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- basic: 256x256 grayscale ---------------------------------------
out=$(./imgfilt 256 20)
rc=$?
[[ $rc -eq 0 ]] && ok "imgfilt 256 20 exits 0" || fail "rc=$rc"

# All three lines should be present
grep -q "scalar      cycles:" <<<"$out" && ok "scalar cycles line printed" || fail "no scalar"
grep -q "sse         cycles:" <<<"$out" && ok "sse cycles line printed"    || fail "no sse"
grep -q "avx2        cycles:" <<<"$out" && ok "avx2 cycles line printed"   || fail "no avx2"

# Speedups should be >= 1 (SIMD shouldn't be SLOWER)
sse_ratio=$(awk -F'= ' '/scalar\/sse/{print $2}' <<<"$out" | cut -d. -f1)
avx2_ratio=$(awk -F'= ' '/scalar\/avx2/{print $2}' <<<"$out" | cut -d. -f1)
[[ -n "$sse_ratio"  && $sse_ratio  -ge 1 ]] && ok "SSE  speedup >= 1x  (got ${sse_ratio}x)"  || fail "sse  speedup ${sse_ratio}"
[[ -n "$avx2_ratio" && $avx2_ratio -ge 1 ]] && ok "AVX2 speedup >= 1x  (got ${avx2_ratio}x)" || fail "avx2 speedup ${avx2_ratio}"

# BMP files written, valid
[[ -f input.bmp  ]] && ok "input.bmp  created"  || fail "no input.bmp"
[[ -f output.bmp ]] && ok "output.bmp created" || fail "no output.bmp"
file input.bmp  | grep -q "PC bitmap"          && ok "input.bmp  is a valid BMP" || fail "input.bmp not BMP"
file output.bmp | grep -q "PC bitmap"          && ok "output.bmp is a valid BMP" || fail "output.bmp not BMP"

# Header check: 256x256 x 32-bit
file input.bmp | grep -q "256 x 256 x 32" \
    && ok "input.bmp dims correct (256x256 32-bit)" \
    || fail "input.bmp dim wrong: $(file input.bmp)"

# Output bytes should be gray (B == G == R for each pixel).
# Read pixel bytes from offset 54.
python3 - <<'PY' || fail "output is not actually grayscale"
import struct
data = open("output.bmp","rb").read()[54:]
ok = True
for i in range(0, min(len(data), 1024), 4):
    b, g, r, a = data[i], data[i+1], data[i+2], data[i+3]
    if not (b == g == r):
        ok = False; break
if ok:
    print("  (python confirms output BMP is grayscale)")
else:
    raise SystemExit(1)
PY
ok "output.bmp pixels are all grayscale (R == G == B)"

# ---- bad args --------------------------------------------------------
set +e
./imgfilt 7 5 > /dev/null 2>&1; rc=$?    # 7 isn't a multiple of 8
set -e
[[ $rc -eq 2 ]] && ok "non-multiple-of-8 N rejected with rc=2" || fail "bad N rc=$rc"

# ---- challenge: brighten benchmark ---------------------------------
out=$(./imgfilt_hard 256 20)
rc=$?
[[ $rc -eq 0 ]] && ok "imgfilt_hard runs" || fail "challenge rc=$rc"
sse_ratio=$(awk -F'= ' '/scalar\/sse/{print $2}' <<<"$out" | cut -d. -f1)
avx2_ratio=$(awk -F'= ' '/scalar\/avx2/{print $2}' <<<"$out" | cut -d. -f1)
[[ -n "$sse_ratio"  && $sse_ratio  -ge 4 ]] && ok "challenge SSE  >= 4x  (got ${sse_ratio}x)"  || fail "challenge sse ${sse_ratio}"
[[ -n "$avx2_ratio" && $avx2_ratio -ge 4 ]] && ok "challenge AVX2 >= 4x  (got ${avx2_ratio}x)" || fail "challenge avx2 ${avx2_ratio}"

# Brightened output BMP should have brighter values than the input
python3 - <<'PY' || fail "brighten didn't make image brighter"
inp  = open("brighten_input.bmp","rb").read()[54:]
outp = open("brighten_output.bmp","rb").read()[54:]
# Sum of all bytes
sum_in  = sum(inp)
sum_out = sum(outp)
if sum_out <= sum_in:
    print(f"  in_sum={sum_in} out_sum={sum_out}")
    raise SystemExit(1)
PY
ok "challenge: brighten_output is strictly brighter than input"

# Saturation: any byte that was already > 127 must clamp to 255 in output
python3 - <<'PY' || fail "saturation behavior wrong"
inp  = open("brighten_input.bmp","rb").read()[54:]
outp = open("brighten_output.bmp","rb").read()[54:]
for i in range(min(len(inp), 65536)):
    expected = min(255, inp[i] * 2)
    if outp[i] != expected:
        print(f"  byte {i}: inp={inp[i]} out={outp[i]} want={expected}")
        raise SystemExit(1)
PY
ok "challenge: every byte satisfies saturating x2"

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
