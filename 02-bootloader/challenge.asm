; challenge.asm — harder bootloader: clear the screen, draw a coloured
; box of text, and update a tiny seconds counter using INT 0x1A.
;
; Build:   nasm -f bin challenge.asm -o boot_hard.bin
; Run:     qemu-system-i386 -drive format=raw,file=boot_hard.bin
;
; Adds over the basic project:
;   * INT 0x10 / AH=0x00: set video mode 0x03 (80x25 colour text).
;   * INT 0x10 / AH=0x02: explicit cursor positioning (no teletype CR/LF
;     dance).
;   * INT 0x10 / AH=0x09: write a character with attribute (colour) N
;     times — used to draw the border.
;   * INT 0x1A / AH=0x00: read BIOS tick count (18.2 ticks/sec). We print
;     a live "ticks" counter in the bottom-right of the box.

bits 16
org 0x7C00

start:
    cli
    xor     ax, ax
    mov     ds, ax
    mov     es, ax
    mov     ss, ax
    mov     sp, 0x7C00
    sti

    ; Set video mode 0x03 (80x25, 16 colour text). This also clears.
    mov     ax, 0x0003
    int     0x10

    ; Draw the border: a 40-col x 5-row box starting at (row=8, col=20).
    call    draw_box

    ; Write the title text inside the box.
    mov     dh, 9
    mov     dl, 24
    call    set_cursor
    mov     si, title
    call    print_string

    mov     dh, 11
    mov     dl, 22
    call    set_cursor
    mov     si, hint
    call    print_string

.tick_loop:
    ; Read tick count (CX:DX = total ticks since midnight)
    mov     ah, 0x00
    int     0x1A

    ; Format DX (low word of ticks) as 5 decimal digits.
    mov     ax, dx
    mov     di, tick_buf + 4
    mov     cx, 5
.fmt:
    xor     dx, dx
    mov     bx, 10
    div     bx                        ; DX = AX % 10, AX = AX / 10
    add     dl, '0'
    mov     [di], dl
    dec     di
    loop    .fmt

    mov     dh, 11
    mov     dl, 49
    call    set_cursor
    mov     si, tick_buf
    call    print_string

    ; Crude delay (~tens of ms) before the next refresh.
    mov     cx, 0x000F
.outer: mov dx, 0xFFFF
.inner: dec dx
    jnz     .inner
    loop    .outer
    jmp     .tick_loop

; ---- draw_box ---------------------------------------------------------
draw_box:
    pusha
    ; Top edge: row=8, col=20, 40 chars, attr=0x1F (white on blue)
    mov     dh, 8
    mov     dl, 20
    call    set_cursor
    mov     al, '='
    mov     bl, 0x1F
    mov     cx, 40
    call    fill_char

    ; Bottom edge: row=12
    mov     dh, 12
    mov     dl, 20
    call    set_cursor
    mov     al, '='
    mov     cx, 40
    call    fill_char

    ; Sides: rows 9..11
    mov     bh, 9
.side:
    cmp     bh, 12
    jae     .done
    mov     dh, bh
    mov     dl, 20
    call    set_cursor
    mov     al, '|'
    mov     cx, 1
    call    fill_char
    mov     dh, bh
    mov     dl, 59
    call    set_cursor
    mov     al, '|'
    mov     cx, 1
    call    fill_char
    inc     bh
    jmp     .side
.done:
    popa
    ret

; ---- fill_char --------------------------------------------------------
; In:  AL=char, BL=attribute, CX=count, cursor already positioned.
fill_char:
    push    bx
    mov     ah, 0x09
    mov     bh, 0
    int     0x10
    pop     bx
    ret

; ---- set_cursor -------------------------------------------------------
; In: DH=row, DL=col
set_cursor:
    push    ax
    push    bx
    mov     ah, 0x02
    mov     bh, 0
    int     0x10
    pop     bx
    pop     ax
    ret

; ---- print_string -----------------------------------------------------
print_string:
    pusha
    mov     ah, 0x0E
    mov     bx, 0x000F
.next:
    lodsb
    test    al, al
    jz      .done
    int     0x10
    jmp     .next
.done:
    popa
    ret

; ---- data -------------------------------------------------------------
title:   db "modern-x64-asm boot challenge", 0
hint:    db "BIOS ticks: ", 0
tick_buf: db "00000", 0

times 510 - ($ - $$) db 0
dw 0xAA55
