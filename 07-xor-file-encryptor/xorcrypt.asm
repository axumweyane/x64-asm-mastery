; xorcrypt.asm — repeating-key XOR over a file.
;
; Build:   nasm -f elf64 -g -F dwarf xorcrypt.asm -o xorcrypt.o
;          ld -no-pie xorcrypt.o -o xorcrypt
; Run:     ./xorcrypt <key> <infile> <outfile>
;
; This is the classic textbook "encryption": each plaintext byte is
; XORed with a cycling byte from the key. It is symmetric: running it
; again with the same key recovers the original.
;
; What this teaches:
;   * Streaming I/O with sys_read / sys_write in a fixed-size buffer,
;     re-reading until EOF (sys_read may return < requested).
;   * Argv handling for a 3-argument tool.
;   * Modulo via masking when the key length is a power of two, OR with
;     a "rotating index" otherwise. We use the rotating-index approach
;     so any key length is fine.
;
; Important caveat — this is NOT real crypto:
;   * Repeating-key XOR is broken by frequency analysis the moment the
;     plaintext has any structure.
;   * Don't use this for anything that matters. The lecture is about
;     I/O syscalls + a byte-level loop, not security.

bits 64
default rel

%define SYS_READ   0
%define SYS_WRITE  1
%define SYS_OPEN   2
%define SYS_CLOSE  3
%define SYS_EXIT   60

%define O_RDONLY            0
%define O_WRONLY            1
%define O_CREAT             0x40
%define O_TRUNC             0x200
%define O_WRONLY_CREAT_TRUNC (O_WRONLY | O_CREAT | O_TRUNC)
%define DEFAULT_MODE        0644o            ; rw-r--r--

%define BUFSZ 4096

section .bss
align 64
io_buf:  resb BUFSZ
fd_in:   resq 1
fd_out:  resq 1

section .rodata
usage_msg: db "usage: xorcrypt <key> <infile> <outfile>", 10, 0
err_open_in:  db "error: cannot open input file", 10, 0
err_open_out: db "error: cannot open/create output file", 10, 0
err_empty_key: db "error: key must be non-empty", 10, 0
err_write:     db "error: write failed", 10, 0

section .text
global _start

; ---- entry ------------------------------------------------------------
_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0] discard
    cmp     rcx, 4
    jne     .usage

    ; argv[1] = key, argv[2] = infile, argv[3] = outfile
    pop     r12                      ; r12 = key
    pop     r13                      ; r13 = infile path
    pop     r14                      ; r14 = outfile path

    ; Determine key length
    mov     rdi, r12
    call    strlen
    mov     r15, rax                 ; r15 = key length
    test    r15, r15
    jz      .empty_key

    ; open(infile, O_RDONLY, 0)
    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .err_in
    mov     [fd_in], rax

    ; open(outfile, O_WRONLY | O_CREAT | O_TRUNC, 0644)
    mov     eax, SYS_OPEN
    mov     rdi, r14
    mov     esi, O_WRONLY_CREAT_TRUNC
    mov     edx, DEFAULT_MODE
    syscall
    test    rax, rax
    js      .err_out
    mov     [fd_out], rax

    ; Stream loop: read -> XOR -> write
    xor     rbx, rbx                 ; rbx = key index (carried across reads)
.read_loop:
    mov     eax, SYS_READ
    mov     rdi, [fd_in]
    lea     rsi, [io_buf]
    mov     edx, BUFSZ
    syscall
    cmp     rax, 0
    jl      .err_in                  ; read error
    je      .done                    ; EOF
    mov     rcx, rax                 ; rcx = bytes read

    ; XOR loop: for i in 0..rcx-1: buf[i] ^= key[(rbx + i) % keylen]
    xor     r9, r9                   ; r9 = i
.xor_loop:
    mov     rax, rbx
    add     rax, r9                  ; current absolute key index
    xor     edx, edx
    div     r15                      ; rdx = absolute % keylen
    mov     al, [r12 + rdx]          ; al = key byte
    xor     [io_buf + r9], al
    inc     r9
    cmp     r9, rcx
    jb      .xor_loop

    ; Advance the per-file key index by rcx
    add     rbx, rcx

    ; write(fd_out, buf, rcx)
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
    jl      .err_w                   ; partial or failed write
    jmp     .read_loop

.done:
    mov     eax, SYS_CLOSE
    mov     rdi, [fd_in]
    syscall
    mov     eax, SYS_CLOSE
    mov     rdi, [fd_out]
    syscall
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

; ---- strlen(rdi) -> rax -----------------------------------------------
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

; ---- print_cstr(rdi=ptr) ---------------------------------------------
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
    mov     edi, 2                   ; stderr
    syscall
.done:
    pop     rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
