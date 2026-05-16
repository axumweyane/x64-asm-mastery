; hello_syscall.asm — print "Hello, world!\n" with a raw Linux syscall.
;
; Build:   nasm -f elf64 -g -F dwarf hello_syscall.asm -o hello_syscall.o
;          ld -no-pie hello_syscall.o -o hello_syscall
; Run:     ./hello_syscall            # prints Hello, world!
;
; What Creel covers in this lecture:
;   * The two operand orders, Intel (dst, src) vs AT&T. We use Intel.
;   * The classic "print a string" with no libc, no CRT.
;   * The System V AMD64 ABI for *syscalls* (different from function calls):
;         RAX = syscall number
;         RDI, RSI, RDX, R10, R8, R9 = args 1..6
;         RAX = return value
;     (Note: function calls use RCX, not R10, for the 4th arg. Syscalls
;     use R10 because RCX is clobbered by the SYSCALL instruction itself.)
;   * sys_write (1) and sys_exit (60) numbers from <asm/unistd_64.h>.
;   * _start is the real entry point; no main(), no argc/argv parsing.

bits 64
default rel                          ; RIP-relative addressing by default

; ---- read-only data ---------------------------------------------------
section .rodata
msg:    db "Hello, world!", 10       ; 10 = '\n'
msg_len equ $ - msg                  ; let the assembler compute length

; ---- code -------------------------------------------------------------
section .text
global _start

_start:
    ; sys_write(fd=1, buf=msg, count=msg_len)
    mov     eax, 1                   ; syscall number for write
    mov     edi, 1                   ; fd 1 = stdout
    lea     rsi, [msg]               ; pointer to message
    mov     edx, msg_len             ; byte count
    syscall

    ; sys_exit(status=0)
    mov     eax, 60                  ; syscall number for exit
    xor     edi, edi                 ; status 0
    syscall

section .note.GNU-stack noalloc noexec nowrite progbits
