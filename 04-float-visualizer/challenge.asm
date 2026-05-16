; challenge.asm — IEEE 754 binary64 (double-precision) decomposition.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o floatviz_hard
; Run:     ./floatviz_hard
;          ./floatviz_hard 0x400921fb54442d18      # ~pi as double
;
; binary64 layout (Intel SDM Vol.1 §4.2.1):
;   sign:1  exponent:11  mantissa:52   --- bias = 1023
;
; Bit positions: sign=63, exp=[62..52], mantissa=[51..0].
; Special raw exponents: 0 (zero / denormal), 0x7FF (inf / NaN).

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

%define BIAS 1023
%define EXP_BITS 11
%define MANT_BITS 52
%define EXP_MASK 0x7FF
%define MANT_MASK 0x000FFFFFFFFFFFFF
%define EXP_INF  0x7FF

section .rodata
hex_digits: db "0123456789abcdef"

prefix_input:  db "Double bits: 0x", 0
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

literal_one_pt:     db "1.", 0
literal_zero_pt:    db "0.", 0
str_inf_or_nan:     db "(inf/nan, undefined)", 10, 0
str_no_significand: db "(none -- infinity or NaN)", 0
minus_sign:         db "-", 0

usage_msg:     db "usage: floatviz_hard [0xHHHHHHHHHHHHHHHH]", 10, 0
parse_err:     db "error: expected up to 16 hex digits with 0x prefix", 10, 0

; Demo dataset (64-bit patterns).
demo_patterns:
    dq 0x0000000000000000            ; +0
    dq 0x8000000000000000            ; -0
    dq 0x3ff0000000000000            ; +1.0
    dq 0xbff0000000000000            ; -1.0
    dq 0x400921fb54442d18            ; pi
    dq 0x7ff0000000000000            ; +inf
    dq 0xfff0000000000000            ; -inf
    dq 0x7ff8000000000000            ; quiet NaN
    dq 0x0000000000000001            ; smallest positive denormal
    dq 0x000fffffffffffff            ; largest denormal
    dq 0x0010000000000000            ; smallest positive normal
    dq 0x7fefffffffffffff            ; largest finite
DEMO_COUNT equ ($ - demo_patterns) / 8

section .text
global _start

_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0] discard

    cmp     rcx, 1
    jle     .demo
    pop     rdi                      ; argv[1]
    call    parse_hex64
    test    rdx, rdx                 ; parse_hex64: rdx != 0 on error
    jnz     .bad_arg
    mov     rdi, rax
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
    mov     rdi, [demo_patterns + r12*8]
    call    visualize
    lea     rdi, [nl]
    call    print_cstr
    inc     r12
    jmp     .demo_loop

.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- visualize(rdi = 64-bit pattern) ---------------------------------
visualize:
    push    rbp
    mov     rbp, rsp
    push    rbx
    push    r12
    push    r13
    sub     rsp, 8                   ; keep 16-byte alignment

    mov     rbx, rdi                 ; rbx = raw bits

    lea     rdi, [prefix_input]
    call    print_cstr
    mov     rdi, rbx
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    ; sign
    lea     rdi, [lbl_sign]
    call    print_cstr
    mov     rax, rbx
    shr     rax, 63
    test    rax, rax
    jnz     .neg
    lea     rdi, [sign_pos]
    jmp     .sign_done
.neg:
    lea     rdi, [sign_neg]
.sign_done:
    call    print_cstr

    ; exponent raw (11 bits binary)
    lea     rdi, [lbl_exp_raw]
    call    print_cstr
    mov     rax, rbx
    shr     rax, MANT_BITS
    and     eax, EXP_MASK
    mov     r12d, eax                ; r12d = raw exponent (0..2047)
    mov     edi, eax
    mov     esi, EXP_BITS
    call    print_binN
    lea     rdi, [nl]
    call    print_cstr

    ; exponent unbiased
    lea     rdi, [lbl_exp_bias]
    call    print_cstr
    mov     eax, r12d
    test    eax, eax
    jz      .e_zero
    cmp     eax, EXP_INF
    je      .e_inf
    sub     eax, BIAS
    mov     edi, eax
    call    print_int32
    lea     rdi, [nl]
    call    print_cstr
    jmp     .e_after
.e_zero:
    mov     edi, -1022               ; denormal effective exponent
    call    print_int32
    lea     rdi, [nl]
    call    print_cstr
    jmp     .e_after
.e_inf:
    lea     rdi, [str_inf_or_nan]
    call    print_cstr
.e_after:

    ; mantissa (52 bits binary)
    lea     rdi, [lbl_mantissa]
    call    print_cstr
    mov     rax, rbx
    mov     rcx, MANT_MASK
    and     rax, rcx
    mov     r13, rax                 ; r13 = mantissa bits
    mov     rdi, rax
    mov     esi, MANT_BITS
    call    print_binN64
    lea     rdi, [nl]
    call    print_cstr

    ; significand prefix
    lea     rdi, [lbl_signif]
    call    print_cstr
    mov     eax, r12d
    test    eax, eax
    jz      .sd_denormal
    cmp     eax, EXP_INF
    je      .sd_inf
    lea     rdi, [literal_one_pt]
    call    print_cstr
    jmp     .sd_print_mant
.sd_denormal:
    lea     rdi, [literal_zero_pt]
    call    print_cstr
    jmp     .sd_print_mant
.sd_inf:
    lea     rdi, [str_no_significand]
    call    print_cstr
    jmp     .sd_done
.sd_print_mant:
    mov     rdi, r13
    mov     esi, MANT_BITS
    call    print_binN64
.sd_done:
    lea     rdi, [nl]
    call    print_cstr

    ; class
    lea     rdi, [lbl_class]
    call    print_cstr
    ; arguments to classify: r12d=raw exp, r13=mantissa, rbx=raw bits
    mov     eax, r12d
    test    eax, eax
    jnz     .c1
    test    r13, r13
    jnz     .c_denorm
    test    rbx, rbx
    js      .c_neg_zero
    lea     rdi, [cls_zero]
    jmp     .c_out
.c_neg_zero:
    lea     rdi, [cls_neg_zero]
    jmp     .c_out
.c_denorm:
    lea     rdi, [cls_denormal]
    jmp     .c_out
.c1:
    cmp     eax, EXP_INF
    jne     .c_normal
    test    r13, r13
    jnz     .c_nan
    test    rbx, rbx
    js      .c_neg_inf
    lea     rdi, [cls_inf]
    jmp     .c_out
.c_neg_inf:
    lea     rdi, [cls_neg_inf]
    jmp     .c_out
.c_nan:
    lea     rdi, [cls_nan]
    jmp     .c_out
.c_normal:
    lea     rdi, [cls_normal]
.c_out:
    call    print_cstr

    add     rsp, 8
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
    ret

; ---- helpers (64-bit versions where needed) --------------------------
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

print_hex64:
    sub     rsp, 24
    mov     rax, rdi
    lea     rsi, [rsp]
    lea     r8,  [rel hex_digits]
    mov     ecx, 16
.next:
    mov     rdx, rax
    shr     rdx, 60
    movzx   edx, byte [r8 + rdx]
    mov     [rsi], dl
    inc     rsi
    shl     rax, 4
    dec     ecx
    jnz     .next
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 16
    syscall
    add     rsp, 24
    ret

; print_binN(edi=value 32-bit, esi=bit count 1..32)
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
    setc    byte [rdx]
    add     byte [rdx], '0'
    inc     rdx
    jmp     .next
.out:
    mov     rsi, rsp
    sub     rdx, rsp
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    leave
    ret

; print_binN64(rdi=value 64-bit, esi=bit count 1..64) — for the mantissa
print_binN64:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 80
    mov     rax, rdi
    mov     ecx, esi
    lea     rdx, [rsp]
.next:
    test    ecx, ecx
    jz      .out
    dec     ecx
    bt      rax, rcx                  ; 64-bit BT
    setc    byte [rdx]
    add     byte [rdx], '0'
    inc     rdx
    jmp     .next
.out:
    mov     rsi, rsp
    sub     rdx, rsp
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    leave
    ret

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
    lea     rsi, [rsp + 24]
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
    sub     rax, rsi
    mov     rdx, rax
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
    leave
    ret

; parse_hex64(rdi=cstring) -> rax(value), rdx(0=ok, 1=err)
parse_hex64:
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
    xor     rax, rax
    xor     r8d, r8d
.next:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .done
    inc     rdi
    inc     r8d
    cmp     r8d, 16
    ja      .err
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    jbe     .hex
    sub     ecx, 'A' - 'a'
    cmp     ecx, 5
    ja      .err
.hex:
    add     ecx, 10
.digit:
    shl     rax, 4
    or      rax, rcx
    jmp     .next
.done:
    test    r8d, r8d
    jz      .err
    xor     rdx, rdx
    ret
.err:
    xor     rax, rax
    mov     rdx, 1
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
