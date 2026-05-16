; ofcalc.asm — a four-function 64-bit integer calculator that reports
; BOTH signed and unsigned overflow on each operation.
;
; Build:   nasm -f elf64 -g -F dwarf ofcalc.asm -o ofcalc.o
;          ld -no-pie ofcalc.o -o ofcalc
; Run:     ./ofcalc 12 + 30
;          ./ofcalc 0x7fffffffffffffff + 1
;          ./ofcalc -1 + 1
;          ./ofcalc 0x8000000000000000 - 1
;          ./ofcalc 0xffffffffffffffff '*' 2
;          ./ofcalc 10 / 3
;
; Output format (example):
;   a = 0x7fffffffffffffff (signed: 9223372036854775807, unsigned: 9223372036854775807)
;   b = 0x0000000000000001 (signed: 1, unsigned: 1)
;   op = +
;   result = 0x8000000000000000
;     signed   interpretation: -9223372036854775808
;     unsigned interpretation: 9223372036854775808
;     CF (unsigned overflow/borrow): 0
;     OF (signed overflow):           1
;
; What this teaches:
;   * The difference between CF (unsigned overflow/borrow) and OF
;     (signed overflow).
;   * For ADD: CF = (result < either operand, unsigned); OF set when the
;     two operand signs match but the result sign differs.
;   * For SUB (a - b): CF acts as a *borrow* (set if a < b unsigned);
;     OF set when operand signs differ AND the result's sign matches b.
;   * For IMUL r64, r64: CF and OF are both set when the full 128-bit
;     product can't fit in 64 bits (the upper bits aren't just the sign
;     extension of the lower).
;   * For MUL r64: CF and OF are both set when the upper 64 bits of the
;     128-bit unsigned product are nonzero.
;   * For DIV / IDIV: no flag indicates overflow — the CPU raises #DE
;     (divide error) instead. We pre-check.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1
%define STDERR    2

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
space_ch:   db " ", 0

lbl_a:        db "a = 0x", 0
lbl_b:        db "b = 0x", 0
lbl_op:       db "op = ", 0
lbl_result:   db "result = 0x", 0
lbl_signed:   db "  signed   interpretation: ", 0
lbl_unsigned: db "  unsigned interpretation: ", 0
lbl_cf:       db "  CF (unsigned overflow/borrow): ", 0
lbl_of:       db "  OF (signed overflow):          ", 0
lbl_div_zero: db "error: division by zero", 10, 0
lbl_div_ovf:  db "  signed overflow (LONG_MIN / -1)", 10, 0
lbl_signed_open:   db " (signed: ", 0
lbl_unsigned_sep:  db ", unsigned: ", 0
lbl_close:         db ")", 10, 0

usage_msg: db "usage: ofcalc <a> [+|-|*|/] <b>", 10
           db "       integers may be decimal, 0xHEX, or negative (e.g. -1)", 10, 0
err_arg:   db "error: bad operand", 10, 0
err_op:    db "error: op must be +, -, *, or /", 10, 0

section .bss
align 8
val_a:    resq 1
val_b:    resq 1
val_res:  resq 1
flag_cf:  resq 1
flag_of:  resq 1

section .text
global _start

; ---- entry -----------------------------------------------------------
_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0] discard
    cmp     rcx, 4
    jne     .usage

    ; argv[1] = a
    pop     rdi
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    mov     [val_a], rax

    ; argv[2] = op  (single ASCII char in [+, -, *, /])
    pop     rdi
    movzx   ebx, byte [rdi]          ; ebx = first char of op
    cmp     byte [rdi + 1], 0        ; ensure it's a single-char string
    jne     .bad_op

    ; argv[3] = b
    pop     rdi
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    mov     [val_b], rax

    ; print operands
    lea     rdi, [lbl_a]
    call    print_cstr
    mov     rdi, [val_a]
    call    print_hex64_with_decs
    lea     rdi, [lbl_b]
    call    print_cstr
    mov     rdi, [val_b]
    call    print_hex64_with_decs

    ; print op
    lea     rdi, [lbl_op]
    call    print_cstr
    sub     rsp, 16
    mov     [rsp], bl
    mov     byte [rsp + 1], 10        ; newline
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 2
    syscall
    add     rsp, 16

    ; dispatch on op char
    cmp     bl, '+'
    je      .do_add
    cmp     bl, '-'
    je      .do_sub
    cmp     bl, '*'
    je      .do_mul
    cmp     bl, '/'
    je      .do_div
    jmp     .bad_op

.do_add:
    mov     rax, [val_a]
    add     rax, [val_b]
    setc    cl
    seto    dl
    mov     [val_res], rax
    movzx   eax, cl
    mov     [flag_cf], rax
    movzx   eax, dl
    mov     [flag_of], rax
    jmp     .print_result

.do_sub:
    mov     rax, [val_a]
    sub     rax, [val_b]
    setc    cl                       ; CF = borrow flag here
    seto    dl
    mov     [val_res], rax
    movzx   eax, cl
    mov     [flag_cf], rax
    movzx   eax, dl
    mov     [flag_of], rax
    jmp     .print_result

.do_mul:
    ; We compute both signed and unsigned products; ideally we'd report
    ; both kinds of overflow. We use IMUL r64, r64 (low 64 bits of the
    ; signed product) and a separate MUL r64 (full 128-bit unsigned).
    ; OF after IMUL r/m64 form on a register-register IMUL r64, r64
    ; reflects signed overflow.
    mov     rax, [val_a]
    imul    rax, [val_b]
    seto    dl                       ; OF after IMUL r64, r64
    mov     [val_res], rax
    movzx   eax, dl
    mov     [flag_of], rax

    ; MUL r64 produces RDX:RAX = unsigned 128-bit product. CF/OF set if
    ; the upper 64 bits are nonzero.
    mov     rax, [val_a]
    mul     qword [val_b]            ; unsigned
    setc    cl
    movzx   eax, cl
    mov     [flag_cf], rax
    jmp     .print_result

.do_div:
    mov     rax, [val_b]
    test    rax, rax
    jnz     .div_ok
    lea     rdi, [lbl_div_zero]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.div_ok:
    ; Detect the one signed-DIV overflow case: LONG_MIN / -1 -> would
    ; trap (#DE). Report it gracefully.
    mov     rax, [val_a]
    mov     rcx, 0x8000000000000000
    cmp     rax, rcx
    jne     .div_normal
    cmp     qword [val_b], -1
    jne     .div_normal
    lea     rdi, [lbl_div_ovf]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.div_normal:
    mov     rax, [val_a]
    cqo                              ; sign-extend rax into rdx:rax
    idiv    qword [val_b]
    mov     [val_res], rax
    mov     qword [flag_cf], 0
    mov     qword [flag_of], 0
    jmp     .print_result

.print_result:
    lea     rdi, [lbl_result]
    call    print_cstr
    mov     rdi, [val_res]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_signed]
    call    print_cstr
    mov     rdi, [val_res]
    call    print_int64_signed
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_unsigned]
    call    print_cstr
    mov     rdi, [val_res]
    call    print_int64_unsigned
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_cf]
    call    print_cstr
    mov     rdi, [flag_cf]
    call    print_int64_unsigned
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_of]
    call    print_cstr
    mov     rdi, [flag_of]
    call    print_int64_unsigned
    lea     rdi, [nl]
    call    print_cstr

    ; exit nonzero if either overflow flag is set (handy for shell tests)
    mov     rax, [flag_cf]
    or      rax, [flag_of]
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

; ---- parse_int64 (rdi=cstring) -> rax=value, rdx=0/1 (1=err) ---------
; Accepts: optional leading '-', then decimal digits, OR "0x"+hex.
parse_int64:
    xor     rdx, rdx                 ; rdx = error flag (cleared at end)
    xor     rax, rax
    xor     r8d, r8d                 ; r8d = negate flag (0/1)
    xor     r9d, r9d                 ; r9d = digit count

    cmp     byte [rdi], '-'
    jne     .no_neg
    inc     rdi
    inc     r8d
.no_neg:
    cmp     byte [rdi], '0'
    jne     .dec_loop
    cmp     byte [rdi + 1], 'x'
    je      .hex_path
    cmp     byte [rdi + 1], 'X'
    je      .hex_path
    ; fall through: a leading '0' is fine for decimal too.

.dec_loop:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .err
    inc     r9d
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .dec_loop

.hex_path:
    add     rdi, 2                    ; skip "0x"
.hex_loop:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    inc     r9d
    cmp     r9d, 16
    ja      .err
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .hex_digit
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    jbe     .hex_letter
    sub     ecx, 'A' - 'a'
    cmp     ecx, 5
    ja      .err
.hex_letter:
    add     ecx, 10
.hex_digit:
    shl     rax, 4
    or      rax, rcx
    inc     rdi
    jmp     .hex_loop

.end:
    test    r9d, r9d
    jz      .err
    test    r8d, r8d
    jz      .ok
    neg     rax
.ok:
    xor     rdx, rdx
    ret
.err:
    mov     rdx, 1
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

; prints hex, then " (signed: D, unsigned: U)\n"
print_hex64_with_decs:
    push    rdi
    call    print_hex64
    lea     rdi, [lbl_signed_open]
    call    print_cstr
    pop     rdi
    push    rdi
    call    print_int64_signed
    lea     rdi, [lbl_unsigned_sep]
    call    print_cstr
    pop     rdi
    call    print_int64_unsigned
    lea     rdi, [lbl_close]
    call    print_cstr
    ret

print_int64_signed:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32
    mov     rax, rdi
    test    rax, rax
    jns     .pos
    push    rax
    mov     byte [rsp - 1], '-'      ; touch the would-be slot for symmetry
    sub     rsp, 8
    mov     byte [rsp], '-'
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 1
    syscall
    add     rsp, 8
    pop     rax
    neg     rax
.pos:
    lea     rsi, [rbp - 1]
    mov     byte [rsi], 0
    mov     ecx, 10
.next:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .next
    mov     rax, rbp
    sub     rax, rsi
    dec     rax
    mov     rdx, rax
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
    leave
    ret

print_int64_unsigned:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32
    mov     rax, rdi
    lea     rsi, [rbp - 1]
    mov     byte [rsi], 0
    mov     ecx, 10
.next:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rsi
    mov     [rsi], dl
    test    rax, rax
    jnz     .next
    mov     rax, rbp
    sub     rax, rsi
    dec     rax
    mov     rdx, rax
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
    leave
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
