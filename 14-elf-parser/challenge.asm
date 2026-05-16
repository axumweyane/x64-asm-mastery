; challenge.asm — asmelf_hard: like asmelf, plus a symbol-table dump
; (.symtab + .strtab). Static binaries usually have .symtab if not
; stripped; dynamic binaries always have .dynsym + .dynstr — we dump
; both when present.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o asmelf_hard
;
; The Elf64_Sym record:
;   off  size  name
;   0    4     st_name   (offset into linked strtab)
;   4    1     st_info   ((bind << 4) | type)
;   5    1     st_other
;   6    2     st_shndx
;   8    8     st_value
;   16   8     st_size
;
; sh_link of a SYMTAB / DYNSYM section is the section index of its
; associated STRTAB, so we follow that.

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_OPEN  2
%define SYS_CLOSE 3
%define SYS_EXIT  60
%define STDOUT    1
%define O_RDONLY  0
%define BUF_SZ    (8 << 20)

%define SHT_SYMTAB 2
%define SHT_DYNSYM 11

; Elf64_Sym
%define SYM_NAME      0
%define SYM_INFO      4
%define SYM_OTHER     5
%define SYM_SHNDX     6
%define SYM_VALUE     8
%define SYM_SIZE      16
%define SYM_ENT_SZ    24

%define E_PHOFF       32
%define E_SHOFF       40
%define E_SHENTSIZE   58
%define E_SHNUM       60
%define E_SHSTRNDX    62
%define SH_NAME       0
%define SH_TYPE       4
%define SH_OFFSET     24
%define SH_SIZE       32
%define SH_LINK       40
%define SH_ENTSIZE    56

section .bss align=64
buf:   resb BUF_SZ
nread: resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0

usage_msg: db "usage: asmelf_hard <file>", 10, 0
err_open:  db "error: cannot open", 10, 0
err_magic: db "error: not ELF64 (bad magic or wrong class)", 10, 0
no_syms:   db "  (no .symtab / .dynsym sections present)", 10, 0

hdr_sym:    db 10, "Symbol Tables", 10, 0
tbl_hdr:    db "  in section #", 0
hdr_cols:   db "   idx  bind   type    shndx      value             size  name", 10, 0

bind_local:  db "LOCAL ", 0
bind_global: db "GLOBAL", 0
bind_weak:   db "WEAK  ", 0
bind_other:  db "(other)", 0

type_notype: db "NOTYPE ", 0
type_object: db "OBJECT ", 0
type_func:   db "FUNC   ", 0
type_section: db "SECTION", 0
type_file:   db "FILE   ", 0
type_common: db "COMMON ", 0
type_tls:    db "TLS    ", 0
type_other:  db "(other) ", 0

und_str:    db "UND  ", 0
abs_str:    db "ABS  ", 0
com_str:    db "COM  ", 0

section .text
global _start

_start:
    pop     rcx
    pop     rax
    cmp     rcx, 2
    jne     .usage

    pop     r12

    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .err_open
    mov     r13d, eax

    mov     eax, SYS_READ
    mov     edi, r13d
    lea     rsi, [buf]
    mov     rdx, BUF_SZ
    syscall
    test    rax, rax
    jle     .err_open
    mov     [nread], rax
    mov     eax, SYS_CLOSE
    mov     edi, r13d
    syscall

    cmp     qword [nread], 64
    jb      .err_magic
    mov     eax, [buf]
    cmp     eax, 0x464C457F
    jne     .err_magic
    cmp     byte [buf + 4], 2
    jne     .err_magic

    lea     rdi, [hdr_sym]
    call    print_cstr

    ; Walk section headers looking for SHT_SYMTAB / SHT_DYNSYM
    movzx   r12d, word [buf + E_SHNUM]
    test    r12d, r12d
    jz      .no_syms
    mov     r13, [buf + E_SHOFF]
    lea     r13, [buf + r13]
    movzx   r14d, word [buf + E_SHENTSIZE]

    xor     ebx, ebx
    xor     r10d, r10d                ; r10 = "found anything" flag
.scan:
    cmp     ebx, r12d
    jae     .scan_done
    mov     eax, [r13 + SH_TYPE]
    cmp     eax, SHT_SYMTAB
    je      .dump
    cmp     eax, SHT_DYNSYM
    je      .dump
    add     r13, r14
    inc     ebx
    jmp     .scan
.dump:
    inc     r10d
    ; Header: "  in section #N"
    lea     rdi, [tbl_hdr]
    call    print_cstr
    mov     rdi, rbx
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
    lea     rdi, [hdr_cols]
    call    print_cstr

    ; Find the linked strtab via sh_link
    mov     r9d, [r13 + SH_LINK]      ; index of linked strtab
    movzx   ecx, word [buf + E_SHENTSIZE]
    imul    r9d, ecx
    mov     rsi, [buf + E_SHOFF]
    add     r9, rsi
    lea     r15, [buf + r9]           ; r15 = linked strtab section hdr
    mov     r15, [r15 + SH_OFFSET]
    lea     r15, [buf + r15]          ; r15 = strtab content base

    ; Symbol iteration: count = sh_size / sh_entsize
    mov     rcx, [r13 + SH_SIZE]
    mov     r8,  [r13 + SH_ENTSIZE]
    test    r8, r8
    jz      .after_dump
    xor     edx, edx
    mov     rax, rcx
    div     r8
    mov     rsi, rax                  ; rsi = sym count

    mov     r8,  [r13 + SH_OFFSET]
    lea     r9, [buf + r8]            ; r9 = first symbol

    xor     edi, edi                  ; idx
.sym_loop:
    cmp     rdi, rsi
    jae     .after_dump
    push    rsi
    push    rdi
    push    r9
    push    r10
    push    r13
    push    r14
    push    r15

    ; idx
    mov     rdi, [rsp + 5*8]          ; reload (rdi from stack)
    mov     rsi, 6
    call    print_uint_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     r9, [rsp + 4*8]           ; reload r9 (sym ptr)
    mov     r15, [rsp]                ; reload r15 (strtab)

    ; bind = (st_info >> 4)
    movzx   eax, byte [r9 + SYM_INFO]
    mov     ecx, eax
    shr     ecx, 4
    cmp     ecx, 0
    je      .b_local
    cmp     ecx, 1
    je      .b_global
    cmp     ecx, 2
    je      .b_weak
    lea     rdi, [bind_other]
    jmp     .b_done
.b_local: lea rdi, [bind_local]
    jmp .b_done
.b_global: lea rdi, [bind_global]
    jmp .b_done
.b_weak: lea rdi, [bind_weak]
.b_done:
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    ; type = st_info & 0xF
    movzx   eax, byte [r9 + SYM_INFO]
    and     eax, 0xF
    cmp     eax, 0
    je      .t_notype
    cmp     eax, 1
    je      .t_object
    cmp     eax, 2
    je      .t_func
    cmp     eax, 3
    je      .t_section
    cmp     eax, 4
    je      .t_file
    cmp     eax, 5
    je      .t_common
    cmp     eax, 6
    je      .t_tls
    lea     rdi, [type_other]
    jmp     .t_done
.t_notype: lea rdi, [type_notype]
    jmp .t_done
.t_object: lea rdi, [type_object]
    jmp .t_done
.t_func: lea rdi, [type_func]
    jmp .t_done
.t_section: lea rdi, [type_section]
    jmp .t_done
.t_file: lea rdi, [type_file]
    jmp .t_done
.t_common: lea rdi, [type_common]
    jmp .t_done
.t_tls: lea rdi, [type_tls]
.t_done:
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    ; shndx (special: 0=UND, 0xFFF1=ABS, 0xFFF2=COM)
    movzx   eax, word [r9 + SYM_SHNDX]
    cmp     eax, 0
    je      .shn_und
    cmp     eax, 0xFFF1
    je      .shn_abs
    cmp     eax, 0xFFF2
    je      .shn_com
    mov     rdi, rax
    mov     rsi, 5
    call    print_uint_w
    jmp     .shn_done
.shn_und: lea rdi, [und_str]
    call print_cstr
    jmp .shn_done
.shn_abs: lea rdi, [abs_str]
    call print_cstr
    jmp .shn_done
.shn_com: lea rdi, [com_str]
    call print_cstr
.shn_done:
    lea     rdi, [sp_str]
    call    print_cstr

    ; value
    mov     rdi, [r9 + SYM_VALUE]
    call    print_hex64
    lea     rdi, [sp_str]
    call    print_cstr

    ; size
    mov     rdi, [r9 + SYM_SIZE]
    mov     rsi, 9
    call    print_uint_w
    lea     rdi, [sp_str]
    call    print_cstr

    ; name = strtab[st_name]
    mov     eax, [r9 + SYM_NAME]
    lea     rdi, [r15 + rax]
    call    print_cstr
    lea     rdi, [nl]
    call    print_cstr

    pop     r15
    pop     r14
    pop     r13
    pop     r10                       ; was missing — caused 8-byte stack drift per iter
    pop     r9
    pop     rdi
    pop     rsi
    add     r9, SYM_ENT_SZ
    inc     rdi
    jmp     .sym_loop

.after_dump:
    add     r13, r14
    inc     ebx
    jmp     .scan

.scan_done:
    test    r10d, r10d
    jnz     .exit
.no_syms:
    lea     rdi, [no_syms]
    call    print_cstr

.exit:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.err_open:
    lea     rdi, [err_open]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.err_magic:
    lea     rdi, [err_magic]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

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
    lea     r8, [rel hex_digits]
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

print_uint_w:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 64
    mov     rax, rdi
    lea     rdi, [rbp - 1]
    mov     byte [rdi], 0
    mov     ecx, 10
    xor     r8d, r8d
.next:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rdi
    mov     [rdi], dl
    inc     r8d
    test    rax, rax
    jnz     .next
.pad:
    cmp     r8, rsi
    jge     .out
    dec     rdi
    mov     byte [rdi], ' '
    inc     r8
    jmp     .pad
.out:
    mov     rsi, rdi
    mov     rax, rbp
    sub     rax, rsi
    dec     rax
    mov     rdx, rax
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
    leave
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
