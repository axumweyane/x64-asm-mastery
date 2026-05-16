; floatviz.asm — decompose an IEEE 754 binary32 (single-precision) float.
;
; Build:   nasm -f elf64 -g -F dwarf floatviz.asm -o floatviz.o
;          ld -no-pie floatviz.o -o floatviz
; Run:     ./floatviz                  # demo a curated set of bit patterns
;          ./floatviz 0x40490fdb       # decompose a custom pattern (~pi)
;
; What this teaches:
;   * IEEE 754 binary32 layout: [sign:1][exponent:8][mantissa:23] = 32 bits.
;   * The exponent is biased: stored = true + 127. Stored 0 and 255 are
;     reserved (zero/denormal, infinity/NaN).
;   * The "implicit 1" in normal numbers: significand = 1.mantissa.
;     For denormals (stored exponent 0, mantissa != 0) it's 0.mantissa.
;   * Special classes: ±0 (exp=0, mant=0), denormal (exp=0, mant!=0),
;     ±inf (exp=255, mant=0), NaN (exp=255, mant!=0).
;
; We don't compute the decimal value (that's its own rabbit hole). We
; print the field decomposition; cross-check with `python3 -c 'import
; struct; print(struct.unpack("f", bytes.fromhex("..."))[0])'`.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .rodata
hex_digits: db "0123456789abcdef"

prefix_input:  db "Float bits: 0x", 0
nl:            db 10, 0

lbl_sign:      db "  Sign           : ", 0
sign_pos:      db "0 (positive)", 10, 0
sign_neg:      db "1 (negative)", 10, 0

lbl_exp_raw:   db "  Exponent (raw) : 0b", 0
lbl_exp_bias:  db "  Exponent (e)   : ", 0
lbl_mantissa:  db "  Mantissa       : 0b", 0
lbl_signif:    db "  Significand    : ", 0
lbl_class:     db "  Class          : ", 0

cls_zero:      db "zero", 10, 0
cls_neg_zero:  db "negative zero", 10, 0
cls_denormal:  db "denormal (subnormal)", 10, 0
cls_normal:    db "normal", 10, 0
cls_inf:       db "+infinity", 10, 0
cls_neg_inf:   db "-infinity", 10, 0
cls_nan:       db "NaN", 10, 0

decimal_signed_sep: db " (= ", 0
decimal_signed_end: db ")", 10, 0
literal_one_pt: db "1.", 0
literal_zero_pt: db "0.", 0
times_two_pow:  db " * 2^", 0

usage_msg:     db "usage: floatviz [0xHHHHHHHH]    (omit for demo run)", 10, 0
parse_err:     db "error: expected 0xHHHHHHHH (32-bit hex)", 10, 0

; Demo dataset. Each entry: 32-bit pattern + label.
demo_patterns:
    dd 0x00000000                    ; +0
    dd 0x80000000                    ; -0
    dd 0x3f800000                    ; +1.0
    dd 0xbf800000                    ; -1.0
    dd 0x40490fdb                    ; pi-ish
    dd 0x7f800000                    ; +inf
    dd 0xff800000                    ; -inf
    dd 0x7fc00000                    ; canonical NaN
    dd 0x00000001                    ; smallest positive denormal
    dd 0x007fffff                    ; largest denormal
    dd 0x00800000                    ; smallest positive normal
    dd 0x7f7fffff                    ; largest finite
DEMO_COUNT equ ($ - demo_patterns) / 4

section .text
global _start

_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0] (discard)

    cmp     rcx, 1
    jle     .demo
    pop     rdi                      ; argv[1]
    call    parse_hex32
    test    rax, rax
    js      .bad_arg                 ; parse error returns negative
    mov     edi, eax
    call    visualize
    jmp     .done

.bad_arg:
    lea     rdi, [parse_err]
    call    print_cstr
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

.demo:
    xor     r12, r12
.demo_loop:
    cmp     r12, DEMO_COUNT
    jae     .done
    mov     edi, [demo_patterns + r12*4]
    call    visualize
    lea     rdi, [nl]
    call    print_cstr
    inc     r12
    jmp     .demo_loop

.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- visualize(edi = bit pattern) -------------------------------------
visualize:
    push    rbp
    mov     rbp, rsp
    push    rbx
    push    r12
    push    r13
    sub     rsp, 8                   ; keep 16-byte alignment

    mov     ebx, edi                 ; ebx = raw bits (kept)

    ; "Float bits: 0xHHHHHHHH\n"
    lea     rdi, [prefix_input]
    call    print_cstr
    mov     edi, ebx
    call    print_hex32
    lea     rdi, [nl]
    call    print_cstr

    ; sign
    lea     rdi, [lbl_sign]
    call    print_cstr
    mov     eax, ebx
    shr     eax, 31
    test    eax, eax
    jnz     .neg
    lea     rdi, [sign_pos]
    jmp     .sign_done
.neg:
    lea     rdi, [sign_neg]
.sign_done:
    call    print_cstr

    ; exponent (raw, 8 bits in binary)
    lea     rdi, [lbl_exp_raw]
    call    print_cstr
    mov     eax, ebx
    shr     eax, 23
    and     eax, 0xff
    mov     r12d, eax                ; r12d = raw exponent (kept)
    mov     edi, eax
    mov     esi, 8
    call    print_binN
    lea     rdi, [nl]
    call    print_cstr

    ; exponent (unbiased) — also handles the denormal special case
    lea     rdi, [lbl_exp_bias]
    call    print_cstr
    mov     eax, r12d
    cmp     eax, 0
    je      .e_zero
    cmp     eax, 0xff
    je      .e_inf
    sub     eax, 127                 ; normal: e = raw - 127
    mov     edi, eax
    call    print_int32
    jmp     .e_after
.e_zero:
    ; denormal/zero: effective e = -126
    mov     edi, -126
    call    print_int32
    jmp     .e_after
.e_inf:
    ; infinite/NaN: no meaningful e
    lea     rdi, [str_inf_or_nan]
    call    print_cstr
    jmp     .e_after_nl
.e_after:
    lea     rdi, [nl]
    call    print_cstr
.e_after_nl:

    ; mantissa (23 bits in binary)
    lea     rdi, [lbl_mantissa]
    call    print_cstr
    mov     eax, ebx
    and     eax, 0x7fffff
    mov     r13d, eax                ; r13d = mantissa bits
    mov     edi, eax
    mov     esi, 23
    call    print_binN
    lea     rdi, [nl]
    call    print_cstr

    ; significand: "1.<mant>" or "0.<mant>" depending on raw exponent
    lea     rdi, [lbl_signif]
    call    print_cstr
    mov     eax, r12d
    test    eax, eax
    jz      .signif_denormal
    cmp     eax, 0xff
    je      .signif_inf
    lea     rdi, [literal_one_pt]
    call    print_cstr
    jmp     .signif_print_mant
.signif_denormal:
    lea     rdi, [literal_zero_pt]
    call    print_cstr
    jmp     .signif_print_mant
.signif_inf:
    lea     rdi, [str_no_significand]
    call    print_cstr
    jmp     .signif_done
.signif_print_mant:
    mov     edi, r13d
    mov     esi, 23
    call    print_binN
.signif_done:
    lea     rdi, [nl]
    call    print_cstr

    ; class
    lea     rdi, [lbl_class]
    call    print_cstr
    call    classify_and_print

    add     rsp, 8
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    ret

; ---- classify_and_print -----------------------------------------------
; Uses r12d (raw exponent), r13d (mantissa), ebx (raw bits).
classify_and_print:
    mov     eax, r12d
    test    eax, eax
    jne     .not_zero_or_denormal
    ; raw exp = 0
    test    r13d, r13d
    jne     .denormal
    ; mantissa = 0 -> zero (signed)
    test    ebx, ebx
    js      .neg_zero
    lea     rdi, [cls_zero]
    jmp     .out
.neg_zero:
    lea     rdi, [cls_neg_zero]
    jmp     .out
.denormal:
    lea     rdi, [cls_denormal]
    jmp     .out
.not_zero_or_denormal:
    cmp     eax, 0xff
    jne     .normal
    ; raw exp = 255
    test    r13d, r13d
    jne     .nan
    test    ebx, ebx
    js      .neg_inf
    lea     rdi, [cls_inf]
    jmp     .out
.neg_inf:
    lea     rdi, [cls_neg_inf]
    jmp     .out
.nan:
    lea     rdi, [cls_nan]
    jmp     .out
.normal:
    lea     rdi, [cls_normal]
.out:
    call    print_cstr
    ret

; ---- helpers ----------------------------------------------------------
section .rodata
str_inf_or_nan:       db "(inf/nan, undefined)", 10, 0
str_no_significand:   db "(none — infinity or NaN)", 0
minus_sign:           db "-", 0

section .text

; print_cstr(rdi=ptr)
print_cstr:
    push    rdi
    mov     rsi, rdi
    mov     rcx, rdi
.scan:
    cmp     byte [rcx], 0
    je      .got
    inc     rcx
    jmp     .scan
.got:
    mov     rdx, rcx
    sub     rdx, rdi
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    pop     rdi
    ret

; print_hex32(edi=value) — 8 hex chars
print_hex32:
    sub     rsp, 16
    mov     eax, edi
    lea     rsi, [rsp]
    lea     r8,  [rel hex_digits]
    mov     ecx, 8
.next:
    mov     edx, eax
    shr     edx, 28
    and     edx, 0xF
    movzx   edx, byte [r8 + rdx]
    mov     [rsi], dl
    inc     rsi
    shl     eax, 4
    dec     ecx
    jnz     .next
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 8
    syscall
    add     rsp, 16
    ret

; print_binN(edi=value, esi=bit count 1..32)
;
; Writes ASCII bits into a 48-byte stack scratch buffer, then write(2)s
; them in one go. Important: we do NOT touch rbx/bl here — the caller
; (visualize) keeps the raw bit pattern in rbx and assumes it's callee-
; saved, so an earlier version using `setc bl` corrupted the mantissa
; read on the next iteration. Writing directly to memory via `setc m8`
; sidesteps that entirely.
print_binN:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 48
    mov     eax, edi
    mov     ecx, esi
    lea     rdx, [rsp]
.next:
    test    ecx, ecx
    jz      .out
    dec     ecx
    bt      eax, ecx
    setc    byte [rdx]               ; store 0 or 1 directly
    add     byte [rdx], '0'          ; convert to ASCII in place
    inc     rdx
    jmp     .next
.out:
    mov     rsi, rsp
    sub     rdx, rsp                 ; rdx = count of bytes written
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    leave
    ret

; print_int32(edi=signed) — decimal, with leading '-' if negative
print_int32:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32

    mov     eax, edi
    test    eax, eax
    jns     .pos
    push    rax
    lea     rdi, [minus_sign]
    call    print_cstr
    pop     rax
    neg     eax
.pos:
    lea     rsi, [rsp + 24]          ; build digits backwards from this end
    mov     byte [rsi], 0
    mov     ecx, 10
.next:
    xor     edx, edx
    div     ecx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    eax, eax
    jnz     .next

    mov     rax, rsp
    add     rax, 24
    sub     rax, rsi                 ; rax = digit count
    mov     rdx, rax
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
    leave
    ret

; parse_hex32(rdi=cstring) -> eax (32-bit) ; on error eax = -1 (with high bits set)
parse_hex32:
    ; require leading "0x" or "0X"
    cmp     byte [rdi], '0'
    jne     .err
    inc     rdi
    mov     al, [rdi]
    cmp     al, 'x'
    je      .ok
    cmp     al, 'X'
    je      .ok
    jmp     .err
.ok:
    inc     rdi
    xor     eax, eax
    xor     r8d, r8d                 ; digit count
.next:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .done
    inc     rdi
    inc     r8d
    cmp     r8d, 8
    ja      .err
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    jbe     .hex_lower
    sub     ecx, 'A' - 'a'
    cmp     ecx, 5
    jbe     .hex_upper
    jmp     .err
.hex_lower:
.hex_upper:
    add     ecx, 10
.digit:
    shl     eax, 4
    or      eax, ecx
    jmp     .next
.done:
    test    r8d, r8d
    jz      .err
    ret
.err:
    ; Sign-extend -1 into all 64 bits so the caller's `js` test triggers.
    ; (Writing `mov eax, -1` would zero-extend and look positive in rax.)
    mov     rax, -1
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
