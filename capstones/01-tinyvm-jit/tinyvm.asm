; tinyvm.asm — a postfix calculator with an x86-64 JIT.
;
; Build:   nasm -f elf64 -g -F dwarf tinyvm.asm -o tinyvm.o
;          ld -no-pie tinyvm.o -o tinyvm
; Run:     echo "3 4 + 5 *" | ./tinyvm        # = 35
;          echo "7 dup * print" | ./tinyvm     # prints 49
;          echo "10 5 - 2 *" | ./tinyvm        # = 10
;
; Approach: parse the token stream, and for each token EMIT a fixed
; sequence of x86-64 bytes into an mmap()ed buffer with PROT_READ |
; PROT_WRITE | PROT_EXEC. After the last token we emit a HALT
; (`pop rax; ret`). Then we CALL the buffer — the kernel will
; execute the bytes we just wrote, popping the return address last.
;
; VM stack = host CPU stack. PUSH is a real `push imm`; ADD is
; `pop rax; add [rsp], rax` (compute in place at the new top).
;
; What this teaches:
;   * mmap(2) with the PROT_EXEC flag to create executable memory.
;   * Encoding x86-64 instructions by hand:
;     - push imm32       ->  0x68 [imm32]              (5 bytes)
;     - push imm8        ->  0x6A [imm8]               (2 bytes)
;     - mov rax, imm64   ->  0x48 0xB8 [imm64]         (10 bytes)
;     - push rax         ->  0x50                       (1 byte)
;     - pop rax          ->  0x58                       (1 byte)
;     - pop rcx          ->  0x59                       (1 byte)
;     - add/sub/imul     ->  0x48 0x01/29/0F-AF (REX.W + r/m + rm)
;     - call rax         ->  0xFF 0xD0                 (2 bytes)
;     - ret              ->  0xC3                       (1 byte)
;
;   * Calling a JITted function from asm:
;     `mov rax, jit_buf; call rax` — that's it. The CPU doesn't care
;     how the bytes got there as long as the page is executable.
;
; Ops in the basic VM:
;   integers (decimal, optional leading -)
;   + - * /     binary arithmetic
;   neg         unary negate
;   dup drop swap   stack manipulation
;   print       call back into the host to print top-of-stack
;   (HALT is implicit at end of input)

bits 64
default rel

%define SYS_READ   0
%define SYS_WRITE  1
%define SYS_MMAP   9
%define SYS_MUNMAP 11
%define SYS_EXIT   60
%define STDIN      0
%define STDOUT     1

%define PROT_READ  1
%define PROT_WRITE 2
%define PROT_EXEC  4
%define MAP_PRIVATE   0x02
%define MAP_ANONYMOUS 0x20

%define JIT_SZ   65536
%define INBUF_SZ 4096

section .bss align=64
in_buf: resb INBUF_SZ
nread:  resq 1
jit_base: resq 1
jit_ptr:  resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
minus_sign: db "-", 0
err_unk:    db "error: unknown token '", 0
err_unkx:   db "'", 10, 0
err_mmap:   db "error: mmap failed", 10, 0
err_full:   db "error: JIT buffer full", 10, 0
err_div:    db "(runtime) division by zero", 10, 0

op_plus:  db "+", 0
op_minus: db "-", 0
op_star:  db "*", 0
op_slash: db "/", 0
op_neg:   db "neg", 0
op_dup:   db "dup", 0
op_drop:  db "drop", 0
op_swap:  db "swap", 0
op_print: db "print", 0
op_dot:   db ".", 0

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
    jae     .have
    mov     byte [in_buf + r12], ' '
    inc     r12
.have:

    ; mmap JIT_SZ bytes with RWX
    mov     eax, SYS_MMAP
    xor     edi, edi                ; addr = NULL (let kernel pick)
    mov     esi, JIT_SZ
    mov     edx, PROT_READ | PROT_WRITE | PROT_EXEC
    mov     r10d, MAP_PRIVATE | MAP_ANONYMOUS
    mov     r8d, -1                 ; fd = -1
    xor     r9d, r9d                ; offset = 0
    syscall
    cmp     rax, -4096
    jae     .err_mmap
    mov     [jit_base], rax
    mov     [jit_ptr], rax

    ; Tokenize and emit
    lea     r13, [in_buf]
    mov     r14, r13
    add     r14, r12
.tok:
    cmp     r13, r14
    jae     .end_tokens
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
    jmp     .tok
.have_tok:
    mov     rbx, r13                ; token start
.find_end:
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
    jmp     .find_end
.got_end:
    mov     bpl, [rbx]
    mov     byte [rbx], 0

    ; integer?
    mov     rdi, r13
    call    try_parse_int
    test    rdx, rdx
    jnz     .as_verb
    mov     rdi, rax
    call    emit_push_imm64
    jmp     .advance

.as_verb:
    mov     rdi, r13
    lea     rsi, [op_plus]
    call    streq
    test    rax, rax
    jnz     .e_add
    mov     rdi, r13
    lea     rsi, [op_minus]
    call    streq
    test    rax, rax
    jnz     .e_sub
    mov     rdi, r13
    lea     rsi, [op_star]
    call    streq
    test    rax, rax
    jnz     .e_mul
    mov     rdi, r13
    lea     rsi, [op_slash]
    call    streq
    test    rax, rax
    jnz     .e_div
    mov     rdi, r13
    lea     rsi, [op_neg]
    call    streq
    test    rax, rax
    jnz     .e_neg
    mov     rdi, r13
    lea     rsi, [op_dup]
    call    streq
    test    rax, rax
    jnz     .e_dup
    mov     rdi, r13
    lea     rsi, [op_drop]
    call    streq
    test    rax, rax
    jnz     .e_drop
    mov     rdi, r13
    lea     rsi, [op_swap]
    call    streq
    test    rax, rax
    jnz     .e_swap
    mov     rdi, r13
    lea     rsi, [op_print]
    call    streq
    test    rax, rax
    jnz     .e_print
    mov     rdi, r13
    lea     rsi, [op_dot]
    call    streq
    test    rax, rax
    jnz     .e_print
    jmp     .unknown

.e_add:   call emit_add
    jmp .advance
.e_sub:   call emit_sub
    jmp .advance
.e_mul:   call emit_mul
    jmp .advance
.e_div:   call emit_div
    jmp .advance
.e_neg:   call emit_neg
    jmp .advance
.e_dup:   call emit_dup
    jmp .advance
.e_drop:  call emit_drop
    jmp .advance
.e_swap:  call emit_swap
    jmp .advance
.e_print: call emit_print
    jmp .advance

.advance:
    mov     [rbx], bpl
    mov     r13, rbx
    jmp     .tok

.unknown:
    lea     rdi, [err_unk]
    call    print_cstr
    mov     rdi, r13
    call    print_cstr
    lea     rdi, [err_unkx]
    call    print_cstr
    mov     [rbx], bpl
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

.end_tokens:
    ; Emit HALT: pop rax; ret  ->  58 c3
    mov     dil, 0x58
    call    emit_byte
    mov     dil, 0xC3
    call    emit_byte

    ; Call the JIT
    mov     rax, [jit_base]
    call    rax                     ; <-- executes our generated code

    ; Final result in rax; print it.
    mov     rdi, rax
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.err_mmap:
    lea     rdi, [err_mmap]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; =====================================================================
;                          JIT EMITTERS
; =====================================================================

; emit_byte(dil) — append one byte to the JIT buffer.
emit_byte:
    mov     rax, [jit_ptr]
    mov     rdx, [jit_base]
    add     rdx, JIT_SZ
    cmp     rax, rdx
    jae     buf_full
    mov     [rax], dil
    inc     rax
    mov     [jit_ptr], rax
    ret

; emit_imm64(rdi=value) — append 8 little-endian bytes.
emit_imm64:
    mov     rax, [jit_ptr]
    mov     rdx, [jit_base]
    add     rdx, JIT_SZ
    sub     rdx, 8
    cmp     rax, rdx
    ja      buf_full
    mov     [rax], rdi
    add     rax, 8
    mov     [jit_ptr], rax
    ret

; emit_imm32(edi=value)
emit_imm32:
    mov     rax, [jit_ptr]
    mov     rdx, [jit_base]
    add     rdx, JIT_SZ
    sub     rdx, 4
    cmp     rax, rdx
    ja      buf_full
    mov     [rax], edi
    add     rax, 4
    mov     [jit_ptr], rax
    ret

buf_full:
    lea     rdi, [err_full]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

; emit_push_imm64(rdi=value)
; If the value fits in a signed 32-bit literal, emit `push imm32`
; (5 bytes). Otherwise emit `mov rax, imm64; push rax` (11 bytes).
emit_push_imm64:
    movsxd  rax, edi                ; sign-extended low-32 back to 64
    cmp     rax, rdi
    jne     .full

    ; push imm32 (0x68 imm32). Note this SIGN-EXTENDS to 64 bits on
    ; push, which is exactly what we want when the original fits.
    push    rdi
    mov     dil, 0x68
    call    emit_byte
    pop     rdi
    call    emit_imm32
    ret
.full:
    ; mov rax, imm64 (0x48 0xB8 imm64); push rax (0x50)
    push    rdi
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0xB8
    call    emit_byte
    pop     rdi
    call    emit_imm64
    mov     dil, 0x50
    call    emit_byte
    ret

; emit_add:  pop rax (58); add [rsp], rax (48 01 04 24)
emit_add:
    mov     dil, 0x58
    call    emit_byte
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x01
    call    emit_byte
    mov     dil, 0x04
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ret

; emit_sub:  pop rax (58); sub [rsp], rax (48 29 04 24)
emit_sub:
    mov     dil, 0x58
    call    emit_byte
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x29
    call    emit_byte
    mov     dil, 0x04
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ret

; emit_mul:  pop rax (58); imul rax, [rsp] (48 0F AF 04 24); mov [rsp], rax (48 89 04 24)
emit_mul:
    mov     dil, 0x58
    call    emit_byte
    ; 48 0F AF 04 24
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x0F
    call    emit_byte
    mov     dil, 0xAF
    call    emit_byte
    mov     dil, 0x04
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ; mov [rsp], rax: 48 89 04 24
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x89
    call    emit_byte
    mov     dil, 0x04
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ret

; emit_div: pop rcx (59); pop rax (58); cqo (48 99); call div_helper;
;           push rax (50)
;
; We use a host helper to keep INT64_MIN/-1 + divide-by-zero handling
; sane. The JITted call is `mov rax, &helper; call rax`.
emit_div:
    mov     dil, 0x59               ; pop rcx
    call    emit_byte
    mov     dil, 0x58               ; pop rax
    call    emit_byte
    ; mov rax, &div_helper   (48 B8 imm64)
    ; But we already used rax — div_helper takes rdi=a, rsi=b.
    ; Re-shuffle: we want a in rdi (which is now ???), b in rsi.
    ;   Actually after pop rcx (b) and pop rax (a):
    ;     a = rax, b = rcx
    ;   We need to put a into rdi and b into rsi, then call helper.
    ;   Avoid clobber: mov rdi, rax; mov rsi, rcx; mov rax, &helper; call rax
    ;
    ; Emit `mov rdi, rax`  = 48 89 C7
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x89
    call    emit_byte
    mov     dil, 0xC7
    call    emit_byte
    ; mov rsi, rcx = 48 89 CE
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x89
    call    emit_byte
    mov     dil, 0xCE
    call    emit_byte
    ; mov rax, &div_helper = 48 B8 imm64
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0xB8
    call    emit_byte
    lea     rdi, [div_helper]
    call    emit_imm64
    ; call rax = FF D0
    mov     dil, 0xFF
    call    emit_byte
    mov     dil, 0xD0
    call    emit_byte
    ; push rax = 50  (push the helper's return value)
    mov     dil, 0x50
    call    emit_byte
    ret

; emit_neg:  neg qword [rsp]  ->  48 F7 1C 24
emit_neg:
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0xF7
    call    emit_byte
    mov     dil, 0x1C
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ret

; emit_dup:  push qword [rsp]  ->  FF 34 24
emit_dup:
    mov     dil, 0xFF
    call    emit_byte
    mov     dil, 0x34
    call    emit_byte
    mov     dil, 0x24
    call    emit_byte
    ret

; emit_drop: add rsp, 8  ->  48 83 C4 08
emit_drop:
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0x83
    call    emit_byte
    mov     dil, 0xC4
    call    emit_byte
    mov     dil, 0x08
    call    emit_byte
    ret

; emit_swap: pop rax (58); pop rcx (59); push rax (50); push rcx (51)
emit_swap:
    mov     dil, 0x58
    call    emit_byte
    mov     dil, 0x59
    call    emit_byte
    mov     dil, 0x50
    call    emit_byte
    mov     dil, 0x51
    call    emit_byte
    ret

; emit_print: pop rdi (5F); mov rax, &print_helper; call rax
; (consumes top of stack and prints it)
emit_print:
    mov     dil, 0x5F                ; pop rdi
    call    emit_byte
    mov     dil, 0x48
    call    emit_byte
    mov     dil, 0xB8
    call    emit_byte
    lea     rdi, [print_helper]
    call    emit_imm64
    mov     dil, 0xFF
    call    emit_byte
    mov     dil, 0xD0
    call    emit_byte
    ret

; =====================================================================
;                        RUNTIME HELPERS
; =====================================================================

; print_helper(rdi=value)
; The JIT calls this via call-through-register. We must NOT depend on
; the stack being 16-aligned, because the JIT uses the host stack as
; the VM stack and may have an odd-multiple-of-8 RSP at the call site.
; Using only raw syscalls (no libc) sidesteps the requirement.
print_helper:
    push    rax
    push    rcx
    push    rdx
    push    rsi
    push    r11
    push    rdi                     ; save value
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    pop     rdi
    pop     r11
    pop     rsi
    pop     rdx
    pop     rcx
    pop     rax
    ret

; div_helper(rdi=a, rsi=b) -> rax = a / b
; Handles divide-by-zero and INT64_MIN/-1 by printing an error and
; exiting. Same alignment caveats as print_helper.
div_helper:
    test    rsi, rsi
    jz      .die
    mov     rax, 0x8000000000000000
    cmp     rdi, rax
    jne     .ok
    cmp     rsi, -1
    je      .die
.ok:
    mov     rax, rdi
    cqo
    idiv    rsi
    ret
.die:
    lea     rdi, [err_div]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 6
    syscall

; =====================================================================
;                        PARSING / PRINTING
; =====================================================================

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
    mov     eax, 1
    ret
.neq:
    xor     eax, eax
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
