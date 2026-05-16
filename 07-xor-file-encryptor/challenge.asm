; challenge.asm — xorcrypt_hard: same XOR but with two upgrades.
;
;   1) Optional pipe mode. If infile is "-", read from stdin (fd 0); if
;      outfile is "-", write to stdout (fd 1). So you can do:
;          ./xorcrypt_hard key - - < plaintext > ciphertext
;
;   2) SIMD XOR loop. We materialize the key into a 16-byte XMM register
;      and XOR 16 bytes at a time via PXOR. We only take the SIMD path
;      when the key length divides 16 (otherwise we'd need a phase
;      offset adjustment between chunks); the scalar fallback handles
;      everything else.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o xorcrypt_hard

bits 64
default rel

%define SYS_READ   0
%define SYS_WRITE  1
%define SYS_OPEN   2
%define SYS_CLOSE  3
%define SYS_EXIT   60

%define O_RDONLY 0
%define O_WRONLY 1
%define O_CREAT  0x40
%define O_TRUNC  0x200
%define OUT_FLAGS (O_WRONLY | O_CREAT | O_TRUNC)
%define MODE0644 0644o

%define BUFSZ 4096

section .bss
align 64
io_buf:   resb BUFSZ
fd_in:    resq 1
fd_out:   resq 1
key16:    resb 16                  ; key tiled into 16 bytes (SIMD path)
align 16
key16x:   resb 16                  ; 16-byte aligned copy for movdqa

section .rodata
usage_msg: db "usage: xorcrypt_hard <key> <infile|-> <outfile|->", 10, 0
err_open_in:  db "error: cannot open input file", 10, 0
err_open_out: db "error: cannot open/create output file", 10, 0
err_empty_key: db "error: key must be non-empty", 10, 0
err_write:     db "error: write failed", 10, 0
dash_str:     db "-", 0

section .text
global _start

_start:
    pop     rcx
    pop     rax
    cmp     rcx, 4
    jne     .usage

    pop     r12                     ; key
    pop     r13                     ; infile
    pop     r14                     ; outfile

    mov     rdi, r12
    call    strlen
    mov     r15, rax
    test    r15, r15
    jz      .empty_key

    ; ---- open input ----
    cmp     byte [r13], '-'
    jne     .open_in
    cmp     byte [r13 + 1], 0
    jne     .open_in
    mov     qword [fd_in], 0        ; stdin
    jmp     .have_in
.open_in:
    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .err_in
    mov     [fd_in], rax
.have_in:

    ; ---- open output ----
    cmp     byte [r14], '-'
    jne     .open_out
    cmp     byte [r14 + 1], 0
    jne     .open_out
    mov     qword [fd_out], 1       ; stdout
    jmp     .have_out
.open_out:
    mov     eax, SYS_OPEN
    mov     rdi, r14
    mov     esi, OUT_FLAGS
    mov     edx, MODE0644
    syscall
    test    rax, rax
    js      .err_out
    mov     [fd_out], rax
.have_out:

    ; ---- choose SIMD vs scalar path ----
    ;
    ; SIMD path requirements:
    ;   * keylen divides 16 (so the 16-byte tile is a perfect repeat)
    ;
    ; We hard-fall-back to scalar otherwise. The CPUID check for SSE2 is
    ; redundant on x86-64 — every long-mode CPU has SSE2 by spec.
    mov     eax, 16
    xor     edx, edx
    div     r15                     ; eax = 16 / r15, edx = 16 % r15
    test    edx, edx
    jnz     .scalar_path

    ; Build the 16-byte tile by repeating the key
    xor     r9d, r9d
.tile_loop:
    mov     rax, r9
    xor     edx, edx
    div     r15
    mov     al, [r12 + rdx]
    mov     [key16 + r9], al
    inc     r9d
    cmp     r9d, 16
    jb      .tile_loop

    ; Load into XMM0
    movdqu  xmm0, [key16]

.simd_loop:
    mov     eax, SYS_READ
    mov     rdi, [fd_in]
    lea     rsi, [io_buf]
    mov     edx, BUFSZ
    syscall
    cmp     rax, 0
    jl      .err_in
    je      .done
    mov     rcx, rax                 ; rcx = bytes read

    xor     r9, r9                   ; r9 = offset into buffer
    mov     r10, rcx
    and     r10, ~15                 ; r10 = whole-16 prefix length

.simd_chunk:
    cmp     r9, r10
    jae     .simd_tail
    movdqu  xmm1, [io_buf + r9]
    pxor    xmm1, xmm0
    movdqu  [io_buf + r9], xmm1
    add     r9, 16
    jmp     .simd_chunk

.simd_tail:
    ; Scalar mop-up for the trailing <16 bytes. Even in SIMD mode the
    ; tail still uses [key16] (correct since the SIMD path requires
    ; keylen | 16, so position N mod 16 in the buffer maps directly).
.tail_loop:
    cmp     r9, rcx
    jae     .simd_write
    mov     rax, r9
    and     rax, 15
    mov     al, [key16 + rax]
    xor     [io_buf + r9], al
    inc     r9
    jmp     .tail_loop

.simd_write:
    ; SYSCALL clobbers RCX (saved RIP) and R11, so stash rcx before the
    ; write and reload it for the success comparison.
    push    rcx
    mov     eax, SYS_WRITE
    mov     rdi, [fd_out]
    lea     rsi, [io_buf]
    mov     rdx, rcx
    syscall
    pop     rcx
    cmp     rax, rcx
    jl      .err_w
    jmp     .simd_loop

; ----- scalar path (general case) --------------------------------------
.scalar_path:
    xor     rbx, rbx
.scalar_read:
    mov     eax, SYS_READ
    mov     rdi, [fd_in]
    lea     rsi, [io_buf]
    mov     edx, BUFSZ
    syscall
    cmp     rax, 0
    jl      .err_in
    je      .done
    mov     rcx, rax

    xor     r9, r9
.scalar_xor:
    mov     rax, rbx
    add     rax, r9
    xor     edx, edx
    div     r15
    mov     al, [r12 + rdx]
    xor     [io_buf + r9], al
    inc     r9
    cmp     r9, rcx
    jb      .scalar_xor

    add     rbx, rcx

    push    rbx
    push    rcx
    mov     eax, SYS_WRITE
    mov     rdi, [fd_out]
    lea     rsi, [io_buf]
    mov     rdx, rcx
    syscall
    pop     rcx
    pop     rbx
    cmp     rax, rcx
    jl      .err_w
    jmp     .scalar_read

.done:
    ; Close FDs only if they refer to real files, not stdin/stdout.
    mov     rax, [fd_in]
    cmp     rax, 0
    jle     .skip_close_in
    mov     edi, eax
    mov     eax, SYS_CLOSE
    syscall
.skip_close_in:
    mov     rax, [fd_out]
    cmp     rax, 1
    jle     .skip_close_out
    mov     edi, eax
    mov     eax, SYS_CLOSE
    syscall
.skip_close_out:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.empty_key:
    lea     rdi, [err_empty_key]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.err_in:
    lea     rdi, [err_open_in]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.err_out:
    lea     rdi, [err_open_out]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.err_w:
    lea     rdi, [err_write]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

strlen:
    mov     rax, rdi
.scan:
    cmp     byte [rax], 0
    je      .got
    inc     rax
    jmp     .scan
.got:
    sub     rax, rdi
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
    mov     edi, 2
    syscall
.done:
    pop     rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
