; challenge.asm — 128-bit unsigned add/sub/mul, demonstrating the carry
; chain via ADC and SBB. Overflow on the *128-bit* result is reported.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o ofcalc_hard
; Run:     ./ofcalc_hard 0xFFFFFFFFFFFFFFFF + 0xFFFFFFFFFFFFFFFF
;          ./ofcalc_hard 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF + 1
;          ./ofcalc_hard 0xDEADBEEFCAFEBABE0001000200030004 '*' 0x1234
;
; Input syntax: each operand is a hex string up to 32 hex digits (128
; bits), with mandatory "0x" prefix. The op character is one of +, -, *.
; Multiplication produces a 256-bit result; we report whether the upper
; 128 bits were nonzero.
;
; What this teaches:
;   * ADC / SBB build a carry chain across multiple 64-bit limbs.
;   * IMUL/MUL 64x64 -> 128 in RDX:RAX, used in textbook schoolbook
;     multiplication for the 128x128 case (a*b summed across 4 cross
;     products).

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .bss
align 16
a_lo:    resq 1
a_hi:    resq 1
b_lo:    resq 1
b_hi:    resq 1
r_0:     resq 1                       ; 256-bit result limb 0 (lowest)
r_1:     resq 1
r_2:     resq 1
r_3:     resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0

lbl_a:      db "a       = 0x", 0
lbl_b:      db "b       = 0x", 0
lbl_op:     db "op      = ", 0
lbl_res:    db "result  = 0x", 0
lbl_ovf:    db "overflow (upper limbs nonzero) = ", 0

usage_msg:  db "usage: ofcalc_hard <a> [+|-|*] <b>", 10
            db "       each operand: 0xHHHH... up to 32 hex digits (128 bit)", 10, 0
err_arg:    db "error: bad operand (need 0xHEX up to 32 digits)", 10, 0
err_op:     db "error: op must be +, -, or *", 10, 0

section .text
global _start

_start:
    pop     rcx
    pop     rax                       ; argv[0]
    cmp     rcx, 4
    jne     .usage

    pop     rdi
    lea     rsi, [a_lo]
    call    parse_hex128
    test    rax, rax
    jnz     .bad_arg

    pop     rdi
    movzx   ebx, byte [rdi]
    cmp     byte [rdi + 1], 0
    jne     .bad_op

    pop     rdi
    lea     rsi, [b_lo]
    call    parse_hex128
    test    rax, rax
    jnz     .bad_arg

    ; Print operands
    lea     rdi, [lbl_a]
    call    print_cstr
    mov     rdi, [a_hi]
    mov     rsi, [a_lo]
    call    print_hex128
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_b]
    call    print_cstr
    mov     rdi, [b_hi]
    mov     rsi, [b_lo]
    call    print_hex128
    lea     rdi, [nl]
    call    print_cstr

    ; Print op
    lea     rdi, [lbl_op]
    call    print_cstr
    sub     rsp, 16
    mov     [rsp], bl
    mov     byte [rsp + 1], 10
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 2
    syscall
    add     rsp, 16

    cmp     bl, '+'
    je      .do_add
    cmp     bl, '-'
    je      .do_sub
    cmp     bl, '*'
    je      .do_mul
    jmp     .bad_op

; ---- 128-bit unsigned add: a + b ------------------------------------
.do_add:
    mov     rax, [a_lo]
    add     rax, [b_lo]
    mov     [r_0], rax
    mov     rax, [a_hi]
    adc     rax, [b_hi]               ; propagate carry from lo limb
    mov     [r_1], rax
    setc    cl                        ; final carry-out (overflow into bit 128)
    movzx   eax, cl
    mov     [r_2], rax                ; treat carry-out as the next limb
    mov     qword [r_3], 0
    jmp     .print

; ---- 128-bit unsigned subtract: a - b -------------------------------
.do_sub:
    mov     rax, [a_lo]
    sub     rax, [b_lo]
    mov     [r_0], rax
    mov     rax, [a_hi]
    sbb     rax, [b_hi]
    mov     [r_1], rax
    setc    cl                        ; borrow-out = "result is negative"
    movzx   eax, cl
    mov     [r_2], rax
    mov     qword [r_3], 0
    jmp     .print

; ---- 128 x 128 -> 256-bit unsigned multiply (schoolbook) ------------
;
;     a = a_hi:a_lo
;     b = b_hi:b_lo
;   a*b = lo*lo  (128 bits) + (lo*hi + hi*lo)<<64 + hi*hi<<128
;
; We compute each cross product into RDX:RAX, then accumulate into the
; 4-limb r_0..r_3 buffer with ADC for carry propagation.
.do_mul:
    ; r = 0
    xor     eax, eax
    mov     [r_0], rax
    mov     [r_1], rax
    mov     [r_2], rax
    mov     [r_3], rax

    ; r += a_lo * b_lo  (occupies limbs 0,1)
    mov     rax, [a_lo]
    mul     qword [b_lo]
    add     [r_0], rax
    adc     [r_1], rdx
    adc     qword [r_2], 0
    adc     qword [r_3], 0

    ; r += (a_lo * b_hi) << 64
    mov     rax, [a_lo]
    mul     qword [b_hi]
    add     [r_1], rax
    adc     [r_2], rdx
    adc     qword [r_3], 0

    ; r += (a_hi * b_lo) << 64
    mov     rax, [a_hi]
    mul     qword [b_lo]
    add     [r_1], rax
    adc     [r_2], rdx
    adc     qword [r_3], 0

    ; r += (a_hi * b_hi) << 128
    mov     rax, [a_hi]
    mul     qword [b_hi]
    add     [r_2], rax
    adc     [r_3], rdx

.print:
    ; Print the lower 128 bits as the "main" result.
    lea     rdi, [lbl_res]
    call    print_cstr
    mov     rdi, [r_1]
    mov     rsi, [r_0]
    call    print_hex128
    lea     rdi, [nl]
    call    print_cstr

    ; Overflow flag = "upper limbs nonzero"
    lea     rdi, [lbl_ovf]
    call    print_cstr
    mov     rax, [r_2]
    or      rax, [r_3]
    setnz   al
    movzx   edi, al
    add     edi, '0'
    sub     rsp, 16
    mov     [rsp], dil
    mov     byte [rsp + 1], 10
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 2
    syscall
    add     rsp, 16

    mov     rax, [r_2]
    or      rax, [r_3]
    mov     edi, eax
    and     edi, 1
    mov     eax, SYS_EXIT
    syscall

.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.bad_arg:
    lea     rdi, [err_arg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.bad_op:
    lea     rdi, [err_op]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; ---- parse_hex128(rdi=cstring, rsi=&dst[lo,hi]) -> rax 0/1 (1=err) --
parse_hex128:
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
    ; Find end of string
    mov     rcx, rdi
.scan:
    cmp     byte [rcx], 0
    je      .got_end
    inc     rcx
    jmp     .scan
.got_end:
    mov     r8, rcx
    sub     r8, rdi                   ; r8 = number of hex digits
    test    r8, r8
    jz      .err
    cmp     r8, 32
    ja      .err

    ; Process digits from LEAST significant (right) to most (left).
    xor     r9, r9                    ; r9 = lo limb
    xor     r10, r10                  ; r10 = hi limb
    xor     r11d, r11d                ; r11 = digit index (0..31)
    ; rcx walks the digits from right-to-left. We need CL for SHL inside
    ; the loop, so save/restore rcx on the stack each iteration.
.loop:
    dec     rcx
    cmp     rcx, rdi
    jb      .done

    movzx   eax, byte [rcx]
    sub     eax, '0'
    cmp     eax, 9
    jbe     .digit
    sub     eax, 'a' - '0'
    cmp     eax, 5
    jbe     .alpha
    sub     eax, 'A' - 'a'
    cmp     eax, 5
    ja      .err
.alpha:
    add     eax, 10
.digit:
    push    rcx                      ; preserve digit walker
    ; nibble is in rax (0..15). Position = r11d (0..31).
    mov     ecx, r11d
    cmp     ecx, 16
    jae     .high
    shl     ecx, 2                    ; cl = bit position within lo limb
    shl     rax, cl                   ; rax now holds nibble shifted into place
    or      r9, rax
    jmp     .place_done
.high:
    sub     ecx, 16
    shl     ecx, 2                    ; cl = bit position within hi limb
    shl     rax, cl
    or      r10, rax
.place_done:
    pop     rcx
    inc     r11d
    jmp     .loop
.done:
    mov     [rsi],     r9
    mov     [rsi + 8], r10
    xor     rax, rax
    ret
.err:
    mov     rax, 1
    ret

; ---- print helpers ---------------------------------------------------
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

; print_hex128(rdi=hi, rsi=lo) -> 32 hex chars
; Callee-saved registers we touch: rbx -> save/restore.
print_hex128:
    push    rbx
    sub     rsp, 40
    lea     rbx, [rsp]
    lea     r8,  [rel hex_digits]
    ; Hi limb first
    mov     rax, rdi
    mov     ecx, 16
.hi_loop:
    mov     rdx, rax
    shr     rdx, 60
    movzx   edx, byte [r8 + rdx]
    mov     [rbx], dl
    inc     rbx
    shl     rax, 4
    dec     ecx
    jnz     .hi_loop
    ; Lo limb
    mov     rax, rsi
    mov     ecx, 16
.lo_loop:
    mov     rdx, rax
    shr     rdx, 60
    movzx   edx, byte [r8 + rdx]
    mov     [rbx], dl
    inc     rbx
    shl     rax, 4
    dec     ecx
    jnz     .lo_loop

    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 32
    syscall
    add     rsp, 40
    pop     rbx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
