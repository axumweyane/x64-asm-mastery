; challenge.asm — magicdec_hard: detect format AND, for ELF files, peek
; deeper into the header (class, data encoding, OS-ABI, type, machine,
; entry point).
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o magicdec_hard
;
; ELF header layout (Elf64_Ehdr, see /usr/include/elf.h):
;   off  size  name
;   0    16    e_ident[]   -- magic 7F 45 4C 46, EI_CLASS, EI_DATA, ...
;   16   2     e_type      -- ET_REL=1 / ET_EXEC=2 / ET_DYN=3 / ...
;   18   2     e_machine   -- EM_X86_64=62, EM_386=3, EM_AARCH64=183, ...
;   20   4     e_version
;   24   8     e_entry     -- virtual address of entry point
;   ...

bits 64
default rel

%define SYS_READ   0
%define SYS_WRITE  1
%define SYS_OPEN   2
%define SYS_CLOSE  3
%define SYS_EXIT   60
%define O_RDONLY   0
%define STDOUT     1
%define BUFSZ      64

section .bss
align 8
buf:   resb BUFSZ
nread: resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
colon_sp:   db ":  ", 0
indent:     db "    ", 0

fmt_elf:    db "ELF", 10, 0
fmt_zip:    db "ZIP archive", 10, 0
fmt_png:    db "PNG image", 10, 0
fmt_mz:     db "PE/MZ", 10, 0
fmt_unknown: db "unknown / data", 10, 0
err_open:   db "  <open failed>", 10, 0
usage_msg:  db "usage: magicdec_hard <file> [file ...]", 10, 0

lbl_class:   db "class       = ", 0
lbl_data:    db "data        = ", 0
lbl_osabi:   db "os/abi      = ", 0
lbl_type:    db "type        = ", 0
lbl_machine: db "machine     = ", 0
lbl_entry:   db "entry       = 0x", 0

elf_class_32:  db "ELFCLASS32 (32-bit)", 10, 0
elf_class_64:  db "ELFCLASS64 (64-bit)", 10, 0
elf_class_un:  db "unknown class", 10, 0
elf_data_lsb:  db "ELFDATA2LSB (little-endian)", 10, 0
elf_data_msb:  db "ELFDATA2MSB (big-endian)", 10, 0
elf_data_un:   db "unknown data encoding", 10, 0

elf_osabi_sysv:    db "ELFOSABI_SYSV / NONE (Linux is 0 in practice)", 10, 0
elf_osabi_hpux:    db "ELFOSABI_HPUX", 10, 0
elf_osabi_netbsd:  db "ELFOSABI_NETBSD", 10, 0
elf_osabi_linux:   db "ELFOSABI_LINUX (3)", 10, 0
elf_osabi_solaris: db "ELFOSABI_SOLARIS", 10, 0
elf_osabi_aix:     db "ELFOSABI_AIX", 10, 0
elf_osabi_freebsd: db "ELFOSABI_FREEBSD", 10, 0
elf_osabi_openbsd: db "ELFOSABI_OPENBSD", 10, 0
elf_osabi_other:   db "ELFOSABI_<other>", 10, 0

elf_type_none: db "ET_NONE", 10, 0
elf_type_rel:  db "ET_REL (relocatable .o)", 10, 0
elf_type_exec: db "ET_EXEC (static executable)", 10, 0
elf_type_dyn:  db "ET_DYN (shared object / PIE)", 10, 0
elf_type_core: db "ET_CORE (core dump)", 10, 0
elf_type_oth:  db "ET_<other>", 10, 0

elf_mach_386:   db "EM_386 (i386)", 10, 0
elf_mach_amd:   db "EM_X86_64 (x86-64)", 10, 0
elf_mach_arm:   db "EM_ARM (32-bit ARM)", 10, 0
elf_mach_a64:   db "EM_AARCH64", 10, 0
elf_mach_rv:    db "EM_RISCV", 10, 0
elf_mach_ppc:   db "EM_PPC", 10, 0
elf_mach_ppc64: db "EM_PPC64", 10, 0
elf_mach_oth:   db "EM_<other>", 10, 0

section .text
global _start

_start:
    pop     r12
    pop     rax
    cmp     r12, 2
    jl      .usage
    dec     r12
.next_file:
    test    r12, r12
    jz      .done
    pop     r13
    call    process_file
    dec     r12
    jmp     .next_file
.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall
.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall

; ---- process_file -----------------------------------------------------
process_file:
    push    rbx
    mov     rdi, r13
    call    print_cstr
    lea     rdi, [colon_sp]
    call    print_cstr

    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .open_failed
    mov     ebx, eax

    mov     eax, SYS_READ
    mov     edi, ebx
    lea     rsi, [buf]
    mov     edx, BUFSZ
    syscall
    cmp     rax, 0
    jle     .ze
    mov     [nread], rax

    push    rax
    mov     eax, SYS_CLOSE
    mov     edi, ebx
    syscall
    pop     rax

    call    classify
    jmp     .end
.open_failed:
.ze:
    lea     rdi, [err_open]
    call    print_cstr
.end:
    pop     rbx
    ret

; ---- classify ---------------------------------------------------------
classify:
    mov     r8, [nread]
    lea     r9, [buf]

    cmp     r8, 4
    jb      .unknown

    mov     eax, [r9]
    cmp     eax, 0x464C457F          ; ELF
    jne     .not_elf
    lea     rdi, [fmt_elf]
    call    print_cstr
    call    dump_elf_header
    ret
.not_elf:

    cmp     r8, 8
    jb      .check_zip
    mov     rax, [r9]
    mov     rcx, 0x0A1A0A0D474E5089
    cmp     rax, rcx
    jne     .check_zip
    lea     rdi, [fmt_png]
    jmp     .out
.check_zip:
    mov     eax, [r9]
    cmp     eax, 0x04034B50
    jne     .check_mz
    lea     rdi, [fmt_zip]
    jmp     .out
.check_mz:
    mov     ax, [r9]
    cmp     ax, 0x5A4D
    jne     .unknown
    lea     rdi, [fmt_mz]
    jmp     .out
.unknown:
    lea     rdi, [fmt_unknown]
.out:
    call    print_cstr
    ret

; ---- dump_elf_header -------------------------------------------------
; Requires r8 = bytes read, lea r9, [buf] still valid.
dump_elf_header:
    cmp     r8, 24
    jb      .truncated

    ; EI_CLASS at offset 4
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_class]
    call    print_cstr
    movzx   eax, byte [buf + 4]
    cmp     eax, 1
    je      .c32
    cmp     eax, 2
    je      .c64
    lea     rdi, [elf_class_un]
    jmp     .c_done
.c32: lea rdi, [elf_class_32]
    jmp .c_done
.c64: lea rdi, [elf_class_64]
.c_done:
    call    print_cstr

    ; EI_DATA at offset 5
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_data]
    call    print_cstr
    movzx   eax, byte [buf + 5]
    cmp     eax, 1
    je      .d_lsb
    cmp     eax, 2
    je      .d_msb
    lea     rdi, [elf_data_un]
    jmp     .d_done
.d_lsb: lea rdi, [elf_data_lsb]
    jmp .d_done
.d_msb: lea rdi, [elf_data_msb]
.d_done:
    call    print_cstr

    ; EI_OSABI at offset 7
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_osabi]
    call    print_cstr
    movzx   eax, byte [buf + 7]
    cmp     eax, 0
    je      .o_sysv
    cmp     eax, 1
    je      .o_hpux
    cmp     eax, 2
    je      .o_netbsd
    cmp     eax, 3
    je      .o_linux
    cmp     eax, 6
    je      .o_solaris
    cmp     eax, 7
    je      .o_aix
    cmp     eax, 9
    je      .o_freebsd
    cmp     eax, 12
    je      .o_openbsd
    lea     rdi, [elf_osabi_other]
    jmp     .o_done
.o_sysv: lea rdi, [elf_osabi_sysv]
    jmp .o_done
.o_hpux: lea rdi, [elf_osabi_hpux]
    jmp .o_done
.o_netbsd: lea rdi, [elf_osabi_netbsd]
    jmp .o_done
.o_linux: lea rdi, [elf_osabi_linux]
    jmp .o_done
.o_solaris: lea rdi, [elf_osabi_solaris]
    jmp .o_done
.o_aix: lea rdi, [elf_osabi_aix]
    jmp .o_done
.o_freebsd: lea rdi, [elf_osabi_freebsd]
    jmp .o_done
.o_openbsd: lea rdi, [elf_osabi_openbsd]
.o_done:
    call    print_cstr

    ; e_type at offset 16, 2 bytes
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_type]
    call    print_cstr
    movzx   eax, word [buf + 16]
    cmp     eax, 0
    je      .t_none
    cmp     eax, 1
    je      .t_rel
    cmp     eax, 2
    je      .t_exec
    cmp     eax, 3
    je      .t_dyn
    cmp     eax, 4
    je      .t_core
    lea     rdi, [elf_type_oth]
    jmp     .t_done
.t_none: lea rdi, [elf_type_none]
    jmp .t_done
.t_rel: lea rdi, [elf_type_rel]
    jmp .t_done
.t_exec: lea rdi, [elf_type_exec]
    jmp .t_done
.t_dyn: lea rdi, [elf_type_dyn]
    jmp .t_done
.t_core: lea rdi, [elf_type_core]
.t_done:
    call    print_cstr

    ; e_machine at offset 18, 2 bytes
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_machine]
    call    print_cstr
    movzx   eax, word [buf + 18]
    cmp     eax, 3
    je      .m_386
    cmp     eax, 62
    je      .m_amd
    cmp     eax, 40
    je      .m_arm
    cmp     eax, 183
    je      .m_a64
    cmp     eax, 243
    je      .m_rv
    cmp     eax, 20
    je      .m_ppc
    cmp     eax, 21
    je      .m_ppc64
    lea     rdi, [elf_mach_oth]
    jmp     .m_done
.m_386: lea rdi, [elf_mach_386]
    jmp .m_done
.m_amd: lea rdi, [elf_mach_amd]
    jmp .m_done
.m_arm: lea rdi, [elf_mach_arm]
    jmp .m_done
.m_a64: lea rdi, [elf_mach_a64]
    jmp .m_done
.m_rv: lea rdi, [elf_mach_rv]
    jmp .m_done
.m_ppc: lea rdi, [elf_mach_ppc]
    jmp .m_done
.m_ppc64: lea rdi, [elf_mach_ppc64]
.m_done:
    call    print_cstr

    ; e_entry: 4 bytes for 32-bit class, 8 bytes for 64-bit class.
    ; In both cases offset 24 inside the header. For a 32-bit ELF the
    ; next 4 bytes are e_phoff, but reading 8 still gives us the entry
    ; in the low dword.
    cmp     r8, 32
    jb      .ret
    lea     rdi, [indent]
    call    print_cstr
    lea     rdi, [lbl_entry]
    call    print_cstr
    mov     rdi, [buf + 24]
    ; If 32-bit class, mask off the upper 32 bits
    movzx   eax, byte [buf + 4]
    cmp     eax, 1
    jne     .e64
    mov     edi, edi                ; zero-extend low 32 bits implicitly
.e64:
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr
.ret:
    ret
.truncated:
    ret

; ---- print helpers ----------------------------------------------------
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

print_hex64:
    sub     rsp, 24
    mov     rax, rdi
    lea     rsi, [rsp]
    lea     r8,  [rel hex_digits]
    mov     ecx, 16
.next:
    mov     rdx, rax
    shr     rdx, 60
    movzx   edx, byte [r8 + rdx]
    mov     [rsi], dl
    inc     rsi
    shl     rax, 4
    dec     ecx
    jnz     .next
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 16
    syscall
    add     rsp, 24
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
