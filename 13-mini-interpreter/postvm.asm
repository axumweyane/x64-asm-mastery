; postvm.asm — a postfix (RPN) integer calculator implemented as a
; stack VM with a dispatch table.
;
; Build:   nasm -f elf64 -g -F dwarf postvm.asm -o postvm.o
;          ld -no-pie postvm.o -o postvm
; Run:     echo "3 4 + 5 *" | ./postvm        # = 35
;          echo "10 2 / 3 -" | ./postvm        # = 2
;          echo "dup mul" | ./postvm <<< "7"   # = 49
;          ./postvm < script.rpn
;
; The grammar:
;
;   token := integer | operator
;   integer := ['-'] digit+
;   operator := + - * / mod dup drop swap over neg abs print swap2
;               . (alias for print)
;
; The VM has a 1024-cell int64 stack. Each token is dispatched by
; looking up a fixed table indexed by an "opcode" we assign to each
; named operator. Integer literals are not in the table — we recognize
; them in the tokenizer and PUSH directly.
;
; What this teaches:
;   * Dispatch tables (a.k.a. computed-goto) as the standard way to
;     implement a fast interpreter. We use an indirect JMP through a
;     table of code labels.
;   * Strict tokenization: split on whitespace, look up the verb,
;     reject the unknown.
;   * A small stack VM: PUSH/POP/duplicate/swap.
;
; The dispatcher idiom looks like:
;
;     jmp [dispatch_table + rax*8]
;
; Each handler ends with `jmp next_token` (or returns) — never falls
; through.

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDIN     0
%define STDOUT    1

%define INBUF_SZ  4096
%define STACK_SZ  1024

section .bss align=64
in_buf:   resb INBUF_SZ
vm_stack: resq STACK_SZ           ; int64 cells
vm_sp:    resq 1                   ; current depth (number of elements)

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0
minus_sign: db "-", 0

; Op name table. Indices map 1:1 to dispatch_table below.
op_table:
    dq op_add_name,   handle_add
    dq op_sub_name,   handle_sub
    dq op_mul_name,   handle_mul
    dq op_div_name,   handle_div
    dq op_mod_name,   handle_mod
    dq op_neg_name,   handle_neg
    dq op_abs_name,   handle_abs
    dq op_dup_name,   handle_dup
    dq op_drop_name,  handle_drop
    dq op_swap_name,  handle_swap
    dq op_over_name,  handle_over
    dq op_swap2_name, handle_swap2
    dq op_print_name, handle_print
    dq op_dot_name,   handle_print
    dq op_clear_name, handle_clear
    dq op_depth_name, handle_depth
op_table_end:
OP_ENT_SZ equ 16

op_add_name:   db "+", 0
op_sub_name:   db "-", 0
op_mul_name:   db "*", 0
op_div_name:   db "/", 0
op_mod_name:   db "mod", 0
op_neg_name:   db "neg", 0
op_abs_name:   db "abs", 0
op_dup_name:   db "dup", 0
op_drop_name:  db "drop", 0
op_swap_name:  db "swap", 0
op_over_name:  db "over", 0
op_swap2_name: db "swap2", 0    ; rotates top three: a b c -> c a b
op_print_name: db "print", 0
op_dot_name:   db ".", 0
op_clear_name: db "clear", 0
op_depth_name: db "depth", 0

err_unk_tok:    db "error: unknown token '", 0
err_underflow:  db "error: stack underflow on op '", 0
err_overflow:   db "error: stack overflow (size ", 0
err_div_zero:   db "error: division by zero", 10, 0
err_div_ovf:    db "error: INT64_MIN / -1 overflow", 10, 0
err_suffix:     db "'", 10, 0
err_stack_sz:   db ")", 10, 0

section .text
global _start

_start:
    ; Slurp stdin
    xor     r12, r12
.read:
    mov     eax, SYS_READ
    mov     edi, STDIN
    lea     rsi, [in_buf]
    add     rsi, r12
    mov     rdx, INBUF_SZ
    sub     rdx, r12
    test    rdx, rdx
    jz      .read_done
    syscall
    test    rax, rax
    jle     .read_done
    add     r12, rax
    jmp     .read
.read_done:
    cmp     r12, INBUF_SZ
    jae     .have_input
    mov     byte [in_buf + r12], ' ' ; sentinel
    inc     r12
.have_input:

    mov     qword [vm_sp], 0
    lea     r13, [in_buf]            ; cursor
    mov     r14, r13
    add     r14, r12                 ; end pointer

.tok_loop:
    cmp     r13, r14
    jae     .done

    ; Skip whitespace
    mov     al, [r13]
    cmp     al, ' '
    je      .skip
    cmp     al, 9
    je      .skip
    cmp     al, 10
    je      .skip
    cmp     al, 13
    je      .skip
    jmp     .have_tok
.skip:
    inc     r13
    jmp     .tok_loop

.have_tok:
    ; Start of token at r13. r15 walks to end.
    mov     r15, r13
.find_end:
    cmp     r15, r14
    jae     .got_end
    mov     al, [r15]
    cmp     al, ' '
    je      .got_end
    cmp     al, 9
    je      .got_end
    cmp     al, 10
    je      .got_end
    cmp     al, 13
    je      .got_end
    inc     r15
    jmp     .find_end
.got_end:
    ; Temporarily NUL-terminate token at r15. We restore the original
    ; byte afterwards because the next-token scan may need to read it
    ; (e.g. for a fresh whitespace classification).
    mov     bl, [r15]
    mov     byte [r15], 0

    ; Try integer first.
    mov     rdi, r13
    call    try_parse_int
    test    rdx, rdx
    jnz     .as_op                   ; rdx=1 means "not an integer"
    ; Push value
    mov     rdi, rax
    call    vm_push
    mov     [r15], bl
    mov     r13, r15
    jmp     .tok_loop

.as_op:
    mov     rdi, r13
    call    dispatch_op
    test    rax, rax
    jnz     .unknown                 ; dispatch returned 1 == unknown
    mov     [r15], bl
    mov     r13, r15
    jmp     .tok_loop

.unknown:
    lea     rdi, [err_unk_tok]
    call    print_cstr
    mov     rdi, r13
    call    print_cstr
    lea     rdi, [err_suffix]
    call    print_cstr
    mov     [r15], bl
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

.done:
    ; Auto-print top of stack if non-empty
    mov     rax, [vm_sp]
    test    rax, rax
    jz      .exit
    dec     rax
    mov     rdi, [vm_stack + rax*8]
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
.exit:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; =====================================================================
;                    DISPATCH + OP HANDLERS
; =====================================================================

; dispatch_op(rdi=name) -> rax = 0 on success, 1 if unknown.
; Uses op_table (name ptr, handler ptr pairs).
dispatch_op:
    lea     r8, [op_table]
    lea     r9, [op_table_end]
.next:
    cmp     r8, r9
    jae     .miss
    mov     rsi, [r8]                ; rsi = candidate name
    push    rdi
    push    r8
    push    r9
    call    streq
    pop     r9
    pop     r8
    pop     rdi
    test    rax, rax
    jnz     .hit
    add     r8, OP_ENT_SZ
    jmp     .next
.hit:
    mov     rax, [r8 + 8]            ; rax = handler ptr
    push    rax
    xor     eax, eax
    pop     rdx
    call    rdx                      ; invoke handler
    xor     eax, eax
    ret
.miss:
    mov     eax, 1
    ret

; Each handler: takes no args, mutates the VM stack, returns. On a
; stack-underflow/overflow we tail-call into vm_fail_<kind> which
; prints an error and exits the program.

handle_add:
    call    vm_need2
    mov     rax, [vm_sp]
    sub     rax, 2
    mov     rcx, [vm_stack + rax*8]
    mov     rdx, [vm_stack + rax*8 + 8]
    add     rcx, rdx
    mov     [vm_stack + rax*8], rcx
    inc     rax
    mov     [vm_sp], rax
    ret

handle_sub:
    call    vm_need2
    mov     rax, [vm_sp]
    sub     rax, 2
    mov     rcx, [vm_stack + rax*8]
    mov     rdx, [vm_stack + rax*8 + 8]
    sub     rcx, rdx
    mov     [vm_stack + rax*8], rcx
    inc     rax
    mov     [vm_sp], rax
    ret

handle_mul:
    call    vm_need2
    mov     rax, [vm_sp]
    sub     rax, 2
    mov     rcx, [vm_stack + rax*8]
    mov     rdx, [vm_stack + rax*8 + 8]
    imul    rcx, rdx
    mov     [vm_stack + rax*8], rcx
    inc     rax
    mov     [vm_sp], rax
    ret

handle_div:
    call    vm_need2
    mov     rax, [vm_sp]
    sub     rax, 2
    mov     r8,  [vm_stack + rax*8]      ; r8 = dividend
    mov     r9,  [vm_stack + rax*8 + 8]  ; r9 = divisor (kept across cqo)
    test    r9, r9
    jz      .zero
    mov     rcx, 0x8000000000000000
    cmp     r8, rcx
    jne     .normal
    cmp     r9, -1
    je      .ovf
.normal:
    mov     rax, r8
    cqo                                 ; sign-extend rax into rdx:rax
    idiv    r9                          ; divisor in r9 (NOT rdx!)
    mov     rcx, [vm_sp]
    sub     rcx, 2
    mov     [vm_stack + rcx*8], rax
    inc     rcx
    mov     [vm_sp], rcx
    ret
.zero:
    lea     rdi, [err_div_zero]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 4
    syscall
.ovf:
    lea     rdi, [err_div_ovf]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 4
    syscall

handle_mod:
    call    vm_need2
    mov     rax, [vm_sp]
    sub     rax, 2
    mov     r8, [vm_stack + rax*8]
    mov     r9, [vm_stack + rax*8 + 8]
    test    r9, r9
    jz      handle_div.zero
    mov     rax, r8
    cqo
    idiv    r9
    mov     rcx, [vm_sp]
    sub     rcx, 2
    mov     [vm_stack + rcx*8], rdx  ; rdx holds the remainder
    inc     rcx
    mov     [vm_sp], rcx
    ret

handle_neg:
    call    vm_need1
    mov     rax, [vm_sp]
    dec     rax
    neg     qword [vm_stack + rax*8]
    ret

handle_abs:
    call    vm_need1
    mov     rax, [vm_sp]
    dec     rax
    mov     rdx, [vm_stack + rax*8]
    mov     rcx, rdx
    sar     rcx, 63                  ; rcx = sign-bit replicated (0 or -1)
    xor     rdx, rcx
    sub     rdx, rcx                 ; |rdx|
    mov     [vm_stack + rax*8], rdx
    ret

handle_dup:
    call    vm_need1
    mov     rax, [vm_sp]
    cmp     rax, STACK_SZ
    jae     vm_overflow
    mov     rcx, [vm_stack + rax*8 - 8]
    mov     [vm_stack + rax*8], rcx
    inc     rax
    mov     [vm_sp], rax
    ret

handle_drop:
    call    vm_need1
    dec     qword [vm_sp]
    ret

handle_swap:
    call    vm_need2
    mov     rax, [vm_sp]
    mov     rcx, [vm_stack + rax*8 - 16]
    mov     rdx, [vm_stack + rax*8 - 8]
    mov     [vm_stack + rax*8 - 16], rdx
    mov     [vm_stack + rax*8 - 8],  rcx
    ret

handle_over:
    call    vm_need2
    mov     rax, [vm_sp]
    cmp     rax, STACK_SZ
    jae     vm_overflow
    mov     rcx, [vm_stack + rax*8 - 16]
    mov     [vm_stack + rax*8], rcx
    inc     rax
    mov     [vm_sp], rax
    ret

handle_swap2:
    ; rotate top three: ... a b c -> ... c a b
    call    vm_need3
    mov     rax, [vm_sp]
    mov     rcx, [vm_stack + rax*8 - 24]   ; a
    mov     rdx, [vm_stack + rax*8 - 16]   ; b
    mov     r8,  [vm_stack + rax*8 - 8]    ; c
    mov     [vm_stack + rax*8 - 24], r8    ; -> c
    mov     [vm_stack + rax*8 - 16], rcx   ; -> a
    mov     [vm_stack + rax*8 - 8],  rdx   ; -> b
    ret

handle_print:
    call    vm_need1
    mov     rax, [vm_sp]
    dec     rax
    mov     rdi, [vm_stack + rax*8]
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    ; print *consumes* the top of stack (like Forth's `.`)
    dec     qword [vm_sp]
    ret

handle_clear:
    mov     qword [vm_sp], 0
    ret

handle_depth:
    mov     rax, [vm_sp]
    mov     rdx, rax                ; depth
    cmp     rax, STACK_SZ
    jae     vm_overflow
    mov     [vm_stack + rax*8], rdx
    inc     rax
    mov     [vm_sp], rax
    ret

; =====================================================================
;                    HELPERS / STACK-CHECK
; =====================================================================

; vm_need1 / vm_need2: assert stack depth >= 1/2; else error
vm_need1:
    mov     rax, [vm_sp]
    test    rax, rax
    jz      vm_underflow
    ret
vm_need2:
    mov     rax, [vm_sp]
    cmp     rax, 2
    jb      vm_underflow
    ret
vm_need3:
    mov     rax, [vm_sp]
    cmp     rax, 3
    jb      vm_underflow
    ret

vm_underflow:
    lea     rdi, [err_underflow]
    call    print_cstr
    lea     rdi, [err_suffix]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

vm_overflow:
    lea     rdi, [err_overflow]
    call    print_cstr
    mov     rdi, STACK_SZ
    call    print_uint
    lea     rdi, [err_stack_sz]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 5
    syscall

; vm_push(rdi=value)
vm_push:
    mov     rax, [vm_sp]
    cmp     rax, STACK_SZ
    jae     vm_overflow
    mov     [vm_stack + rax*8], rdi
    inc     rax
    mov     [vm_sp], rax
    ret

; try_parse_int(rdi=cstring) -> rax = value, rdx = 0 ok / 1 not int
; Accepts optional leading '-' followed by decimal digits, NUL-terminated.
try_parse_int:
    xor     rax, rax
    xor     r8d, r8d
    xor     r9d, r9d
    cmp     byte [rdi], '-'
    jne     .check_digit
    inc     rdi
    inc     r8d
.check_digit:
    cmp     byte [rdi], 0
    je      .not_int
.digits:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .not_int
    inc     r9d
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .digits
.end:
    test    r9d, r9d
    jz      .not_int
    test    r8d, r8d
    jz      .ok
    neg     rax
.ok:
    xor     rdx, rdx
    ret
.not_int:
    mov     rdx, 1
    ret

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

print_int_signed:
    mov     rax, rdi
    test    rax, rax
    jns     .pos
    push    rax
    lea     rdi, [minus_sign]
    call    print_cstr
    pop     rax
    neg     rax
    mov     rdi, rax
.pos:
    jmp     print_uint

section .note.GNU-stack noalloc noexec nowrite progbits
