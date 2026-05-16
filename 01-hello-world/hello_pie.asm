; hello_pie.asm — same as hello_syscall, but built as a Position-Independent
; Executable (PIE). Modern distros (including Ubuntu 24.04) link user
; binaries as PIE by default.
;
; Build:   nasm -f elf64 -g -F dwarf hello_pie.asm -o hello_pie.o
;          ld -pie -e _start --dynamic-linker /lib64/ld-linux-x86-64.so.2 \
;             hello_pie.o -o hello_pie
;          (no libc, but PIE needs the dynamic linker stub set on the ELF.)
; Run:     ./hello_pie
;
; What "PIE" changes:
;   * The binary can be loaded at any base address (ASLR). All references
;     to msg must therefore be *relative* to RIP, not absolute. NASM's
;     `default rel` directive does this for us: `lea rsi, [msg]` becomes
;     a RIP-relative LEA, not an absolute MOV-imm.
;   * Check with: `readelf -h hello_pie | grep Type` -> "DYN (Shared object)"
;   * Check with: `objdump -d hello_pie` -> you'll see `lea rsi, [rip+0x...]`.

bits 64
default rel

section .rodata
msg:    db "Hello, world! (PIE)", 10
msg_len equ $ - msg

section .text
global _start

_start:
    mov     eax, 1                   ; sys_write
    mov     edi, 1
    lea     rsi, [msg]               ; RIP-relative because of `default rel`
    mov     edx, msg_len
    syscall

    mov     eax, 60                  ; sys_exit
    xor     edi, edi
    syscall

section .note.GNU-stack noalloc noexec nowrite progbits
