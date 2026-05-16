; boot.asm — a 512-byte legacy BIOS boot sector.
;
; Build:   nasm -f bin boot.asm -o boot.bin
; Run:     qemu-system-i386 -nographic -drive format=raw,file=boot.bin
;          (or with a graphical window: drop -nographic and add -display gtk)
;
; What this does:
;   The PC BIOS reads sector 0 of the boot drive (512 bytes) into physical
;   address 0x7C00 and jumps there in 16-bit real mode. CS=0, IP=0x7C00 (on
;   most BIOSes). We then use INT 0x10 (BIOS video services) to print a
;   banner, INT 0x16 to wait for a key, and INT 0x10 again to clear, then
;   loop forever.
;
; What Creel covers in this lecture:
;   - Real-mode 16-bit assembly: `bits 16`, `org 0x7C00`.
;   - Segment:offset memory model (CS, DS, ES). We zero DS for our data.
;   - BIOS teletype (INT 0x10, AH=0x0E) to print one character at a time.
;   - The 0xAA55 boot signature at offset 510-511 — without it, the BIOS
;     refuses to boot the sector.
;   - The whole thing must fit in 512 bytes, including signature.

bits 16
org 0x7C00                           ; BIOS loads us here

; ---- entry ------------------------------------------------------------
start:
    cli                              ; disable interrupts while we set seg regs
    xor     ax, ax
    mov     ds, ax                   ; DS = 0 so [msg] resolves from 0x7C00
    mov     es, ax
    mov     ss, ax
    mov     sp, 0x7C00               ; stack grows downward from 0x7C00
    sti

    ; Save the BIOS-supplied boot drive number (DL) for any later disk IO.
    mov     [boot_drive], dl

    mov     si, banner
    call    print_string

    ; Wait for a keypress: INT 0x16, AH=0
    xor     ax, ax
    int     0x16
    ; AL now contains ASCII of the key. Echo it back surrounded by quotes.
    mov     [pressed_ch], al
    mov     si, after_msg
    call    print_string

    ; Hang forever so QEMU's "boot failed" timer doesn't kick in.
.hang:
    hlt
    jmp     .hang

; ---- print_string -----------------------------------------------------
; In:  DS:SI = NUL-terminated string
; Out: -
; Uses BIOS teletype (INT 0x10, AH=0x0E). BH=page=0, BL=color=0x07.
print_string:
    pusha
    mov     ah, 0x0E
    mov     bx, 0x0007
.next:
    lodsb                            ; AL <- [DS:SI], SI++
    test    al, al
    jz      .done
    int     0x10
    jmp     .next
.done:
    popa
    ret

; ---- data -------------------------------------------------------------
banner:
    db "modern-x64-asm boot sector", 13, 10
    db "Press any key to continue...", 13, 10, 0

after_msg:
    db 13, 10, "You pressed: '"
pressed_ch:
    db 0                             ; patched by start
    db "'", 13, 10
    db "Halted.", 13, 10, 0

boot_drive:
    db 0

; ---- pad + boot signature --------------------------------------------
times 510 - ($ - $$) db 0            ; pad with zeros up to offset 510
dw    0xAA55                         ; magic boot signature
