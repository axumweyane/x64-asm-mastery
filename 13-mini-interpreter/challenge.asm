; challenge.asm — postvm_hard: compile the input to a bytecode stream
; (one byte per opcode + inline 8-byte payload for PUSH) and dispatch
; through an indirect-jump table. Each handler ends with `jmp [next]`
; rather than `ret` — this is "direct threaded code", a step beyond
; the call-per-op dispatcher in the basic project.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o postvm_hard
;
; The opcode encoding:
;   0x01    PUSH        followed by 8 bytes little-endian int64
;   0x02    ADD
;   0x03    SUB
;   0x04    MUL
;   0x05    NEG
;   0x06    DUP
;   0x07    DROP
;   0x08    SWAP
;   0x09    PRINT
;   0xFF    HALT
;
; The compile pass walks the input tokens and emits this bytecode into
; a 64 KiB buffer. Then a single execute pass runs through it, doing
; `jmp [dispatch + opcode*8]` to land on each handler.
;
; This is *measurably* faster than the call-per-token style for two
; reasons:
;   1) No CALL/RET pair per token (no stack manipulation, no return-
;      stack predictor pressure).
;   2) Op codes are 1-byte indices, so the dispatch table lookup is a
;      single mov + indirect jmp.
;
; Limitation kept short for the lecture: only the ops listed above.
; (No mod/abs/over/swap2/depth/clear — those are exercises.)

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDIN     0
%define STDOUT    1

%define INBUF_SZ 4096
%define CODE_SZ  65536
%define STACK_SZ 1024

%define OP_PUSH  0x01
%define OP_ADD   0x02
%define OP_SUB   0x03
%define OP_MUL   0x04
%define OP_NEG   0x05
%define OP_DUP   0x06
%define OP_DROP  0x07
%define OP_SWAP  0x08
%define OP_PRINT 0x09
%define OP_HALT  0xFF

section .bss align=64
in_buf:   resb INBUF_SZ
code_buf: resb CODE_SZ
vm_stack: resq STACK_SZ
vm_sp:    resq 1

section .rodata
nl:         db 10, 0
minus_sign: db "-", 0

err_overflow:  db "error: stack overflow", 10, 0
err_underflow: db "error: stack underflow", 10, 0
err_unknown:   db "error: unknown token", 10, 0
err_codefull:  db "error: program too large", 10, 0
err_divzero:   db "error: division by zero", 10, 0

op_add_str: db "+", 0
op_sub_str: db "-", 0
op_mul_str: db "*", 0
op_neg_str: db "neg", 0
op_dup_str: db "dup", 0
op_drop_str: db "drop", 0
op_swap_str: db "swap", 0
op_print_str: db "print", 0
op_dot_str:   db ".", 0

section .data align=64
; Dispatch table — index by opcode byte. We patch it at startup, so it
; lives in .data (writable), not .rodata.
dispatch_table:
    times 256 dq dispatch_unknown

section .text
global _start

_start:
    ; ----- patch dispatch table at startup -----
    lea     rdi, [dispatch_table]
    lea     rax, [op_push_h]
    mov     [rdi + OP_PUSH*8], rax
    lea     rax, [op_add_h]
    mov     [rdi + OP_ADD*8], rax
    lea     rax, [op_sub_h]
    mov     [rdi + OP_SUB*8], rax
    lea     rax, [op_mul_h]
    mov     [rdi + OP_MUL*8], rax
    lea     rax, [op_neg_h]
    mov     [rdi + OP_NEG*8], rax
    lea     rax, [op_dup_h]
    mov     [rdi + OP_DUP*8], rax
    lea     rax, [op_drop_h]
    mov     [rdi + OP_DROP*8], rax
    lea     rax, [op_swap_h]
    mov     [rdi + OP_SWAP*8], rax
    lea     rax, [op_print_h]
    mov     [rdi + OP_PRINT*8], rax
    lea     rax, [op_halt_h]
    mov     [rdi + OP_HALT*8], rax

    ; ----- read stdin -----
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
    jae     .have
    mov     byte [in_buf + r12], ' '
    inc     r12
.have:

    ; ----- compile to bytecode -----
    lea     r13, [in_buf]
    mov     r14, r13
    add     r14, r12                 ; r14 = end of input
    lea     r15, [code_buf]          ; r15 = code emit pointer

.tok_loop:
    cmp     r13, r14
    jae     .compile_done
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
    mov     rbx, r13                 ; start
.scan_end:
    cmp     rbx, r14
    jae     .got_end
    mov     al, [rbx]
    cmp     al, ' '
    je      .got_end
    cmp     al, 9
    je      .got_end
    cmp     al, 10
    je      .got_end
    cmp     al, 13
    je      .got_end
    inc     rbx
    jmp     .scan_end
.got_end:
    ; Save the byte at rbx into bpl (low byte of rbp). rbp is callee-
    ; saved so try_parse_int / name_to_opcode won't clobber it. (An
    ; earlier version used dl, which try_parse_int returns its status
    ; in — so the saved byte was being overwritten with the parse
    ; success flag.)
    mov     bpl, [rbx]
    mov     byte [rbx], 0

    ; Try integer
    mov     rdi, r13
    call    try_parse_int
    test    rdx, rdx
    jnz     .as_op
    ; emit PUSH imm64
    cmp     r15, code_buf + CODE_SZ - 9
    jae     .code_full
    mov     byte [r15], OP_PUSH
    inc     r15
    mov     [r15], rax
    add     r15, 8
    jmp     .next

.as_op:
    ; lookup
    mov     rdi, r13
    call    name_to_opcode
    test    eax, eax
    js      .unk
    cmp     r15, code_buf + CODE_SZ - 1
    jae     .code_full
    mov     [r15], al
    inc     r15
.next:
    mov     [rbx], bpl
    mov     r13, rbx
    jmp     .tok_loop

.unk:
    lea     rdi, [err_unknown]
    call    print_cstr
    mov     [rbx], bpl
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

.code_full:
    lea     rdi, [err_codefull]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

.compile_done:
    ; emit HALT
    cmp     r15, code_buf + CODE_SZ
    jae     .code_full
    mov     byte [r15], OP_HALT
    inc     r15

    ; ----- execute via threaded dispatch -----
    mov     qword [vm_sp], 0
    lea     r12, [code_buf]          ; r12 = instruction pointer (IP)
    lea     r13, [dispatch_table]    ; r13 = dispatch base

    ; Initial fetch+jump
    movzx   rax, byte [r12]
    inc     r12
    jmp     [r13 + rax*8]

; ---- handlers — each ends with the `next` idiom -------------------
%macro NEXT 0
    movzx   rax, byte [r12]
    inc     r12
    jmp     [r13 + rax*8]
%endmacro

op_push_h:
    mov     rcx, [vm_sp]
    cmp     rcx, STACK_SZ
    jae     overflow
    mov     rax, [r12]               ; immediate
    add     r12, 8
    mov     [vm_stack + rcx*8], rax
    inc     qword [vm_sp]
    NEXT

op_add_h:
    mov     rcx, [vm_sp]
    cmp     rcx, 2
    jb      underflow
    sub     rcx, 2
    mov     rax, [vm_stack + rcx*8]
    add     rax, [vm_stack + rcx*8 + 8]
    mov     [vm_stack + rcx*8], rax
    dec     qword [vm_sp]
    NEXT

op_sub_h:
    mov     rcx, [vm_sp]
    cmp     rcx, 2
    jb      underflow
    sub     rcx, 2
    mov     rax, [vm_stack + rcx*8]
    sub     rax, [vm_stack + rcx*8 + 8]
    mov     [vm_stack + rcx*8], rax
    dec     qword [vm_sp]
    NEXT

op_mul_h:
    mov     rcx, [vm_sp]
    cmp     rcx, 2
    jb      underflow
    sub     rcx, 2
    mov     rax, [vm_stack + rcx*8]
    imul    rax, [vm_stack + rcx*8 + 8]
    mov     [vm_stack + rcx*8], rax
    dec     qword [vm_sp]
    NEXT

op_neg_h:
    mov     rcx, [vm_sp]
    test    rcx, rcx
    jz      underflow
    dec     rcx
    neg     qword [vm_stack + rcx*8]
    NEXT

op_dup_h:
    mov     rcx, [vm_sp]
    test    rcx, rcx
    jz      underflow
    cmp     rcx, STACK_SZ
    jae     overflow
    mov     rax, [vm_stack + rcx*8 - 8]
    mov     [vm_stack + rcx*8], rax
    inc     qword [vm_sp]
    NEXT

op_drop_h:
    mov     rcx, [vm_sp]
    test    rcx, rcx
    jz      underflow
    dec     qword [vm_sp]
    NEXT

op_swap_h:
    mov     rcx, [vm_sp]
    cmp     rcx, 2
    jb      underflow
    mov     rax, [vm_stack + rcx*8 - 16]
    mov     rdx, [vm_stack + rcx*8 - 8]
    mov     [vm_stack + rcx*8 - 16], rdx
    mov     [vm_stack + rcx*8 - 8],  rax
    NEXT

op_print_h:
    mov     rcx, [vm_sp]
    test    rcx, rcx
    jz      underflow
    dec     rcx
    mov     rdi, [vm_stack + rcx*8]
    mov     [vm_sp], rcx
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    NEXT

op_halt_h:
    ; auto-print top
    mov     rcx, [vm_sp]
    test    rcx, rcx
    jz      .exit
    dec     rcx
    mov     rdi, [vm_stack + rcx*8]
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
.exit:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

dispatch_unknown:
    ; Should never happen if the compiler is correct.
    lea     rdi, [err_unknown]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 7
    syscall

overflow:
    lea     rdi, [err_overflow]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 5
    syscall

underflow:
    lea     rdi, [err_underflow]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

; ---- name_to_opcode(rdi) -> eax (opcode 0..255, or -1 if unknown) ---
name_to_opcode:
    push    rdi
    lea     rsi, [op_add_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .add
    push    rdi
    lea     rsi, [op_sub_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .sub
    push    rdi
    lea     rsi, [op_mul_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .mul
    push    rdi
    lea     rsi, [op_neg_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .neg
    push    rdi
    lea     rsi, [op_dup_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .dup
    push    rdi
    lea     rsi, [op_drop_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .drop
    push    rdi
    lea     rsi, [op_swap_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .swap
    push    rdi
    lea     rsi, [op_print_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .print
    push    rdi
    lea     rsi, [op_dot_str]
    call    streq
    pop     rdi
    test    rax, rax
    jnz     .print
    mov     eax, -1
    ret
; NB: NASM treats ';' as a comment start, NOT a statement separator —
; the earlier `mov eax, X; ret` one-liners silently dropped the ret.
.add:
    mov eax, OP_ADD
    ret
.sub:
    mov eax, OP_SUB
    ret
.mul:
    mov eax, OP_MUL
    ret
.neg:
    mov eax, OP_NEG
    ret
.dup:
    mov eax, OP_DUP
    ret
.drop:
    mov eax, OP_DROP
    ret
.swap:
    mov eax, OP_SWAP
    ret
.print:
    mov eax, OP_PRINT
    ret

try_parse_int:
    xor     rax, rax
    xor     r8d, r8d
    xor     r9d, r9d
    cmp     byte [rdi], '-'
    jne     .check
    inc     rdi
    inc     r8d
.check:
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
.eq:
    mov eax, 1
    ret
.neq:
    xor eax, eax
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
