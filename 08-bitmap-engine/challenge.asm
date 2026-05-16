; challenge.asm — bitmap_hard: enumerate / combine bitmaps using TZCNT.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o bitmap_hard
;
; Verbs:
;   ./bitmap_hard enum  0xHEX            print indices of all set bits
;   ./bitmap_hard and   0xHEX  0xHEX     bitwise AND, print hex + popcnt
;   ./bitmap_hard or    0xHEX  0xHEX     bitwise OR
;   ./bitmap_hard xor   0xHEX  0xHEX     bitwise XOR
;   ./bitmap_hard diff  0xHEX  0xHEX     A & ~B
;
; Operands are 64-bit values written as 0x followed by up to 16 hex
; digits. The classic TZCNT enumeration idiom:
;
;     while (x != 0):
;         i = tzcnt(x)        # index of lowest set bit
;         use(i)
;         x &= x - 1          # turn off lowest set bit (BLSR also works)
;
; This visits each set bit in O(popcount) iterations regardless of where
; they are in the word.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0
popc_lbl:   db " (popcnt=", 0
close_paren: db ")", 10, 0

usage_msg:
    db "verbs: enum 0xHEX | (and|or|xor|diff) 0xHEX 0xHEX", 10
    db "       each operand is up to 16 hex digits", 10, 0
err_arg:  db "error: bad hex operand", 10, 0
err_verb: db "error: unknown verb", 10, 0

verb_enum: db "enum", 0
verb_and:  db "and",  0
verb_or:   db "or",   0
verb_xor:  db "xor",  0
verb_diff: db "diff", 0

section .text
global _start

_start:
    pop     r12
    pop     rax
    cmp     r12, 3
    jl      .usage

    pop     r13                      ; argv[1] = verb

    mov     rdi, r13
    lea     rsi, [verb_enum]
    call    streq
    test    rax, rax
    jnz     .do_enum

    cmp     r12, 4
    jl      .usage

    mov     rdi, r13
    lea     rsi, [verb_and]
    call    streq
    test    rax, rax
    jnz     .do_and

    mov     rdi, r13
    lea     rsi, [verb_or]
    call    streq
    test    rax, rax
    jnz     .do_or

    mov     rdi, r13
    lea     rsi, [verb_xor]
    call    streq
    test    rax, rax
    jnz     .do_xor

    mov     rdi, r13
    lea     rsi, [verb_diff]
    call    streq
    test    rax, rax
    jnz     .do_diff

    jmp     .bad_verb

; ---- enum -------------------------------------------------------------
.do_enum:
    pop     rdi
    call    parse_hex64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rbx, rax                 ; rbx = bitmap

.enum_loop:
    test    rbx, rbx
    jz      .enum_done
    tzcnt   rdi, rbx                 ; rdi = lowest-bit index
    call    print_uint
    lea     rdi, [sp_str]
    call    print_cstr
    ; Clear that bit: x &= x - 1
    mov     rax, rbx
    dec     rax
    and     rbx, rax
    jmp     .enum_loop
.enum_done:
    lea     rdi, [nl]
    call    print_cstr
    jmp     .ok

; ---- AND / OR / XOR / DIFF -------------------------------------------
%macro DO_OP 2                       ; %1 = label, %2 = mnemonic
.do_%2:
    pop     rdi
    call    parse_hex64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rbx, rax
    pop     rdi
    call    parse_hex64
    test    rdx, rdx
    jnz     .bad_arg
    %1      rbx, rax
    jmp     .print_result
%endmacro

DO_OP and, and
DO_OP or,  or
DO_OP xor, xor

.do_diff:
    pop     rdi
    call    parse_hex64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rbx, rax
    pop     rdi
    call    parse_hex64
    test    rdx, rdx
    jnz     .bad_arg
    not     rax
    and     rbx, rax
    jmp     .print_result

.print_result:
    mov     rdi, rbx
    call    print_hex64
    lea     rdi, [popc_lbl]
    call    print_cstr
    popcnt  rdi, rbx
    call    print_uint
    lea     rdi, [close_paren]
    call    print_cstr
    jmp     .ok

.ok:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall
.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.bad_verb:
    lea     rdi, [err_verb]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.bad_arg:
    lea     rdi, [err_arg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; ---- helpers ---------------------------------------------------------
streq:
.next:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .neq
    test    al, al
    jz      .eq
    inc     rdi
    inc     rsi
    jmp     .next
.eq: mov eax, 1
    ret
.neq: xor eax, eax
    ret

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
    inc     r8d
    cmp     r8d, 16
    ja      .err
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .digit
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    jbe     .hex_letter
    sub     ecx, 'A' - 'a'
    cmp     ecx, 5
    ja      .err
.hex_letter:
    add     ecx, 10
.digit:
    shl     rax, 4
    or      rax, rcx
    inc     rdi
    jmp     .next
.done:
    test    r8d, r8d
    jz      .err
    xor     rdx, rdx
    ret
.err:
    mov     rdx, 1
    ret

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

print_uint:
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

section .note.GNU-stack noalloc noexec nowrite progbits
