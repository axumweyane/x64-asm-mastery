; exit42.asm — the smallest useful shellcode: sys_exit(42).
;
; Build:   nasm -f bin exit42.asm -o exit42.bin
;
; 8 bytes, no NUL bytes:
;   6A 2A          push 42
;   5F             pop  rdi      ; rdi = 42 (status)
;   6A 3C          push 60
;   58             pop  rax      ; rax = 60 (SYS_EXIT)
;   0F 05          syscall

bits 64
org 0

    push 42
    pop  rdi
    push 60
    pop  rax
    syscall
