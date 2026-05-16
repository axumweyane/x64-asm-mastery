; challenge.asm — harder variant of hello-world.
;
; Goal: print every command-line argument on its own line, then exit
;       with status = (number of args printed). No libc, just syscalls.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o hello_syscall_hard
; Run:     ./hello_syscall_hard alpha bravo charlie
;          -> alpha
;             bravo
;             charlie
;          $? = 4   (argv[0] counts too)
;
; What this exercises beyond the basic lecture:
;   * Reading argc and argv off the stack. On entry to _start under Linux:
;         [rsp+0]            = argc
;         [rsp+8]            = argv[0]   (program name)
;         [rsp+8 + 8*i]      = argv[i]
;         [rsp+8 + 8*argc]   = NULL
;         then envp, then auxv.
;   * Computing string length without strlen (just scan for NUL).
;   * Calling write() with the right length for each string.

bits 64
default rel

section .rodata
nl:     db 10                        ; lone newline

section .text
global _start

; ---- entry ------------------------------------------------------------
_start:
    pop     r12                      ; r12 = argc (callee-saved register)
    mov     r13, rsp                 ; r13 = &argv[0]
    xor     r14, r14                 ; r14 = i = 0

.next_arg:
    cmp     r14, r12
    jae     .done                    ; if i >= argc we're done
    mov     rdi, [r13 + r14*8]       ; rdi = argv[i]
    call    print_cstr
    mov     rdi, 1                   ; fd = stdout
    lea     rsi, [nl]
    mov     edx, 1
    mov     eax, 1                   ; sys_write
    syscall
    inc     r14
    jmp     .next_arg

.done:
    mov     eax, 60                  ; sys_exit
    mov     rdi, r12                 ; exit status = argc
    syscall

; ---- print_cstr -------------------------------------------------------
; Print a NUL-terminated string to stdout. rdi = pointer in/out preserved.
; Clobbers rax, rcx, rsi, rdx, r11.
print_cstr:
    mov     rsi, rdi                 ; rsi = buf
    mov     rcx, rdi                 ; scan from rcx
.scan:
    cmp     byte [rcx], 0
    je      .gotlen
    inc     rcx
    jmp     .scan
.gotlen:
    mov     rdx, rcx
    sub     rdx, rdi                 ; rdx = length
    test    rdx, rdx
    jz      .ret                     ; empty string -> nothing to write
    mov     eax, 1                   ; sys_write
    mov     edi, 1                   ; fd = stdout (overwrites rdi)
    syscall
.ret:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
