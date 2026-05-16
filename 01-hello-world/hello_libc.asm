; hello_libc.asm — print "Hello, world!" via libc's puts().
;
; Build:   nasm -f elf64 -g -F dwarf hello_libc.asm -o hello_libc.o
;          gcc -no-pie hello_libc.o -o hello_libc
; Run:     ./hello_libc
;
; Differences vs the pure-syscall variant:
;   * We declare `main` (not `_start`) and link with the C runtime, so libc's
;     _start does the argc/argv/env wiring and eventually calls main.
;   * Calling puts() means we follow the SysV AMD64 *function* ABI:
;         RDI, RSI, RDX, RCX, R8, R9, then stack for args 7+.
;     puts() takes one arg (the C string), so RDI gets it.
;   * Stack must be 16-byte aligned *at the call site*. The CALL instruction
;     pushes 8 bytes, so when main is entered RSP%16 == 8. To satisfy puts()
;     we either push something or subtract 8 (or any odd multiple of 8) so
;     that after the next CALL pushes 8 we are 16-aligned again.

bits 64
default rel

extern puts                          ; from libc

section .rodata
msg: db "Hello, world!", 0           ; puts() needs a NUL terminator

section .text
global main

main:
    push    rbp                      ; standard prologue: also re-aligns RSP
    mov     rbp, rsp                 ; RSP was 8 mod 16, push made it 0 mod 16

    lea     rdi, [msg]               ; arg1: pointer to C string
    call    puts                     ; libc adds the newline for us

    xor     eax, eax                 ; return 0 from main
    pop     rbp
    ret

; Mark the stack as non-executable. Without this, modern ld warns:
;   "missing .note.GNU-stack section implies executable stack"
section .note.GNU-stack noalloc noexec nowrite progbits
