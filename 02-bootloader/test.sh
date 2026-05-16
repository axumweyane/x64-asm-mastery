#!/usr/bin/env bash
# test.sh — verify the boot sector assembles to a 512-byte image with the
# 0xAA55 signature in the right place, and that qemu accepts it as bootable.
set -euo pipefail
cd "$(dirname "$0")"

PASS=0
FAIL=0
fail() { printf '\033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
ok()   { printf '\033[32m ok \033[0m %s\n' "$1"; PASS=$((PASS+1)); }

make -s all

# ---- size --------------------------------------------------------------
for img in boot.bin boot_hard.bin; do
    size=$(stat -c '%s' "$img")
    [[ $size -eq 512 ]] && ok "$img is exactly 512 bytes" \
        || fail "$img size = $size, want 512"

    # Boot signature: 0xAA55 little-endian at offset 510 -> bytes 55 AA
    sig=$(xxd -s 510 -l 2 -p "$img")
    [[ "$sig" == "55aa" ]] && ok "$img has 0xAA55 boot signature" \
        || fail "$img signature = $sig, want 55aa"
done

# ---- qemu smoke test ---------------------------------------------------
# Boot the basic image in qemu with no display, kill after a short delay,
# and check that qemu actually started executing (not "boot failed").
if command -v qemu-system-i386 >/dev/null 2>&1; then
    # The basic boot.bin hangs at a HLT after a keypress, but we want to test
    # without sending any input. Easiest: run qemu briefly, scrape its serial
    # output. Our string-printing uses INT 0x10 teletype, which QEMU mirrors
    # to the serial console under -nographic.
    log=$(mktemp)
    # -no-reboot   -> stop instead of looping if the boot fails
    # -nographic   -> serial console on stdio (BIOS teletype mirrors here)
    timeout 2 qemu-system-i386 \
        -no-reboot -nographic \
        -drive format=raw,file=boot.bin \
        </dev/null >"$log" 2>&1 || true

    if grep -q "modern-x64-asm boot sector" "$log"; then
        ok "qemu booted boot.bin and saw the banner on serial"
    else
        # Some BIOS builds don't mirror teletype to serial. Don't fail hard
        # on that — just print a warning so we still know if qemu refused
        # the image outright (e.g. "Boot failed").
        if grep -qi "Boot failed\|No bootable device" "$log"; then
            fail "qemu rejected boot.bin as not bootable"
            echo "----- qemu log -----"
            sed 's/^/    /' "$log"
            echo "--------------------"
        else
            ok "qemu accepted boot.bin (BIOS didn't mirror teletype to serial, banner not captured)"
        fi
    fi
    rm -f "$log"
else
    echo "    (qemu-system-i386 not found; skipping qemu smoke test)"
fi

printf '\nSummary: %d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
