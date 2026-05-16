; challenge.asm — asm program that calls libc itself (no C driver).
;
; Demonstrates the *asm -> C* direction with a 6-argument printf, a
; malloc/free pair, and a qsort callback (asm function passed to a C
; library function which calls it back).
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          gcc -no-pie challenge.o -o libasm_demo_hard
;
; Important Sys-V ABI details exercised here:
;   * Variadic functions like printf require AL = number of XMM
;     registers used to pass floating-point arguments. We pass 0
;     doubles here, so `xor eax, eax` before each printf.
;   * Stack must be 16-byte aligned at each CALL site. Inside `main`
;     RSP was 8 mod 16 just after the entry CALL; we either `push`
;     something or `sub rsp, 8` to re-align before calling other
;     functions.
;   * qsort calls our compare callback with two `const void *` args.
;     We deref them and return a negative/zero/positive int.

bits 64
default rel

extern printf
extern malloc
extern free
extern qsort
extern strerror

section .rodata
fmt_intro:    db "asm -> libc demo", 10, 0
fmt_strlen:   db "asm strlen(%s) = %ld", 10, 0
fmt_alloc:    db "malloc(%zu) returned %p; first 4 bytes after memset = %02x %02x %02x %02x", 10, 0
fmt_sort_pre: db "before qsort:", 0
fmt_sort_post: db " | after qsort:", 0
fmt_int:      db " %d", 0
fmt_nl:       db 10, 0
fmt_fail:     db "FAIL: %s", 10, 0

hello_str: db "hello, world", 0

section .data align=16
; qsort sorts in place, so this lives in .data (writable), not .rodata.
test_array:   dd 5, -2, 7, 1, 0, -4, 3, 8, -1, 6
TEST_N equ ($ - test_array) / 4

section .bss align=64
alloc_ptr: resq 1

section .text
global main

; ---- main ------------------------------------------------------------
main:
    push    rbp
    mov     rbp, rsp
    push    rbx                     ; callee-saved we'll use
    ; After two 8-byte pushes from a 16-aligned-at-CALL entry, RSP is
    ; 8 mod 16. Drop another 8 so RSP is 0 mod 16 at every CALL we make.
    sub     rsp, 8

    ; printf("asm -> libc demo\n");
    lea     rdi, [fmt_intro]
    xor     eax, eax                ; 0 XMM args
    call    printf wrt ..plt

    ; printf("asm strlen(%s) = %ld\n", hello_str, asm_strlen(hello_str))
    lea     rdi, [hello_str]
    call    asm_strlen
    mov     rdx, rax                ; rdx = strlen
    lea     rdi, [fmt_strlen]
    lea     rsi, [hello_str]
    xor     eax, eax
    call    printf wrt ..plt

    ; malloc(64), memset to 0x5A, print the first 4 bytes
    mov     edi, 64
    call    malloc wrt ..plt
    test    rax, rax
    jz      .malloc_fail
    mov     [alloc_ptr], rax
    mov     rdi, rax
    mov     esi, 0x5A
    mov     edx, 64
    call    asm_memset_local
    mov     rax, [alloc_ptr]
    movzx   r8d,  byte [rax]
    movzx   r9d,  byte [rax + 1]
    movzx   r10d, byte [rax + 2]
    movzx   r11d, byte [rax + 3]
    lea     rdi, [fmt_alloc]
    mov     rsi, 64
    mov     rdx, [alloc_ptr]
    mov     rcx, r8                 ; arg 4 (low byte of 64-bit ABI slot)
    mov     r8,  r9                 ; arg 5
    mov     r9,  r10                ; arg 6
    sub     rsp, 16
    mov     [rsp], r11              ; arg 7 (on stack)
    xor     eax, eax
    call    printf wrt ..plt
    add     rsp, 16

    ; free
    mov     rdi, [alloc_ptr]
    call    free wrt ..plt

    ; qsort: pass our cmp_int callback
    lea     rdi, [fmt_sort_pre]
    xor     eax, eax
    call    printf wrt ..plt
    mov     ebx, 0
.pre_loop:
    cmp     ebx, TEST_N
    jge     .pre_done
    mov     esi, [test_array + rbx*4]
    lea     rdi, [fmt_int]
    xor     eax, eax
    call    printf wrt ..plt
    inc     ebx
    jmp     .pre_loop
.pre_done:

    lea     rdi, [test_array]
    mov     rsi, TEST_N
    mov     rdx, 4                  ; size of element
    lea     rcx, [cmp_int]          ; comparator
    call    qsort wrt ..plt

    lea     rdi, [fmt_sort_post]
    xor     eax, eax
    call    printf wrt ..plt
    mov     ebx, 0
.post_loop:
    cmp     ebx, TEST_N
    jge     .post_done
    mov     esi, [test_array + rbx*4]
    lea     rdi, [fmt_int]
    xor     eax, eax
    call    printf wrt ..plt
    inc     ebx
    jmp     .post_loop
.post_done:
    lea     rdi, [fmt_nl]
    xor     eax, eax
    call    printf wrt ..plt

    xor     eax, eax                ; return 0
    add     rsp, 8                  ; undo the alignment pad
    pop     rbx
    pop     rbp
    ret

.malloc_fail:
    lea     rdi, [fmt_fail]
    lea     rsi, [hello_str]        ; reuse some string
    xor     eax, eax
    call    printf wrt ..plt
    mov     eax, 2
    add     rsp, 8
    pop     rbx
    pop     rbp
    ret

; ---- helper routines (local copies of libasm functions) -------------
asm_strlen:
    mov     rax, rdi
.scan:
    cmp     byte [rax], 0
    je      .done
    inc     rax
    jmp     .scan
.done:
    sub     rax, rdi
    ret

asm_memset_local:
    mov     rax, rsi
    mov     rcx, rdx
    cld
    rep stosb
    ret

; cmp_int(const void *a, const void *b) -> int
;
; qsort calls us with rdi=&a, rsi=&b. We load 32-bit ints from those
; addresses and return (a - b). Care: subtracting two ints can overflow
; if both are extreme; use the branchy form to be safe.
cmp_int:
    mov     eax, [rdi]
    mov     ecx, [rsi]
    cmp     eax, ecx
    jl      .lt
    jg      .gt
    xor     eax, eax
    ret
.lt:
    mov     eax, -1
    ret
.gt:
    mov     eax, 1
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
