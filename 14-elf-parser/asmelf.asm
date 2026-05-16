; asmelf.asm — a readelf-style ELF64 inspector, pure asm.
;
; Build:   nasm -f elf64 -g -F dwarf asmelf.asm -o asmelf.o
;          ld -no-pie asmelf.o -o asmelf
; Run:     ./asmelf /bin/ls
;          ./asmelf ./asmelf            # parse ourselves
;
; Output sections:
;   ELF Header     class, data, OS-ABI, type, machine, entry, phoff,
;                  shoff, ehsize, phentsize, phnum, shentsize, shnum,
;                  shstrndx
;   Program Headers  one line per PT_* segment
;   Section Headers  one line per section, with the section name
;                    resolved via .shstrtab
;
; Limitations (room for the challenge):
;   * 64-bit little-endian ELF only.
;   * No symbol table.
;   * No dynamic section.
;
; What this teaches:
;   * Walking a binary file format from offsets in the header.
;   * Pointer arithmetic into a flat buffer.
;   * Using a string-table section to look up names by offset.
;   * mmap is a heavier hammer than we need; we just read the file
;     into a fixed-size buffer (4 MiB cap, plenty for small ELFs).

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_OPEN  2
%define SYS_CLOSE 3
%define SYS_EXIT  60
%define SYS_FSTAT 5
%define STDIN     0
%define STDOUT    1
%define O_RDONLY  0

%define BUF_SZ (4 << 20)            ; 4 MiB

; Elf64_Ehdr field offsets
%define EI_CLASS      4
%define EI_DATA       5
%define EI_OSABI      7
%define E_TYPE        16
%define E_MACHINE     18
%define E_VERSION     20
%define E_ENTRY       24
%define E_PHOFF       32
%define E_SHOFF       40
%define E_FLAGS       48
%define E_EHSIZE      52
%define E_PHENTSIZE   54
%define E_PHNUM       56
%define E_SHENTSIZE   58
%define E_SHNUM       60
%define E_SHSTRNDX    62

; Elf64_Phdr field offsets
%define PH_TYPE       0
%define PH_FLAGS      4
%define PH_OFFSET     8
%define PH_VADDR      16
%define PH_PADDR      24
%define PH_FILESZ     32
%define PH_MEMSZ      40
%define PH_ALIGN      48

; Elf64_Shdr field offsets
%define SH_NAME       0
%define SH_TYPE       4
%define SH_FLAGS      8
%define SH_ADDR       16
%define SH_OFFSET     24
%define SH_SIZE       32
%define SH_LINK       40
%define SH_INFO       44
%define SH_ADDRALIGN  48
%define SH_ENTSIZE    56

section .bss align=64
buf:        resb BUF_SZ
nread:      resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0
hyphen:     db "-", 0

usage_msg:    db "usage: asmelf <file>", 10, 0
err_open:     db "error: cannot open file", 10, 0
err_short:    db "error: file too short to be ELF64", 10, 0
err_magic:    db "error: bad ELF magic (not 7f 45 4c 46)", 10, 0
err_class:    db "error: not a 64-bit ELF (EI_CLASS != 2)", 10, 0

hdr_section:  db "ELF Header", 10, 0
hdr_ph:       db 10, "Program Headers", 10, 0
hdr_sh:       db 10, "Section Headers", 10, 0

lbl_class:    db "  Class:                 ", 0
lbl_data:     db "  Data:                  ", 0
lbl_osabi:    db "  OS/ABI:                ", 0
lbl_type:     db "  Type:                  ", 0
lbl_machine:  db "  Machine:               ", 0
lbl_entry:    db "  Entry point:           0x", 0
lbl_phoff:    db "  Program header offset: 0x", 0
lbl_shoff:    db "  Section header offset: 0x", 0
lbl_ehsize:   db "  ELF header size:       ", 0
lbl_phentsz:  db "  Program hdr entry sz:  ", 0
lbl_phnum:    db "  Program hdr count:     ", 0
lbl_shentsz:  db "  Section hdr entry sz:  ", 0
lbl_shnum:    db "  Section hdr count:     ", 0
lbl_shstrndx: db "  Section name index:    ", 0

cls_32:       db "ELFCLASS32", 10, 0
cls_64:       db "ELFCLASS64", 10, 0
cls_un:       db "?", 10, 0
data_lsb:     db "little-endian (2's complement)", 10, 0
data_msb:     db "big-endian (2's complement)", 10, 0

abi_sysv:     db "UNIX System V", 10, 0
abi_linux:    db "GNU/Linux", 10, 0
abi_freebsd:  db "FreeBSD", 10, 0
abi_openbsd:  db "OpenBSD", 10, 0
abi_solaris:  db "Solaris", 10, 0
abi_other:    db "(other)", 10, 0

type_rel:     db "REL (relocatable)", 10, 0
type_exec:    db "EXEC (executable)", 10, 0
type_dyn:     db "DYN (shared object / PIE)", 10, 0
type_core:    db "CORE", 10, 0
type_other:   db "(other)", 10, 0

mach_x86_64:  db "x86_64", 10, 0
mach_386:     db "i386", 10, 0
mach_aarch64: db "AArch64", 10, 0
mach_arm:     db "ARM", 10, 0
mach_riscv:   db "RISC-V", 10, 0
mach_ppc:     db "PowerPC", 10, 0
mach_ppc64:   db "PowerPC64", 10, 0
mach_other:   db "(other)", 10, 0

; --- Program header table ---------------------------------------------
ph_hdr:       db "  idx  type        offset       vaddr        filesz       memsz        flags  align",10,0

pt_names_table:
    db "NULL    ", 0
    db "LOAD    ", 0
    db "DYNAMIC ", 0
    db "INTERP  ", 0
    db "NOTE    ", 0
    db "SHLIB   ", 0
    db "PHDR    ", 0
    db "TLS     ", 0
PT_NAME_LEN equ 9

pt_gnu_eh_frame: db "GNU_EHFR", 0
pt_gnu_stack:    db "GNU_STK ", 0
pt_gnu_relro:    db "GNU_RELRO",0
pt_gnu_prop:     db "GNU_PROP", 0
pt_other_name:   db "OTHER   ", 0

; --- Section header table ---------------------------------------------
sh_hdr:       db "  idx  type      flags   addr         offset       size         name", 10, 0

sht_null:       db "NULL    ", 0
sht_progbits:   db "PROGBITS", 0
sht_symtab:     db "SYMTAB  ", 0
sht_strtab:     db "STRTAB  ", 0
sht_rela:       db "RELA    ", 0
sht_hash:       db "HASH    ", 0
sht_dynamic:    db "DYNAMIC ", 0
sht_note:       db "NOTE    ", 0
sht_nobits:     db "NOBITS  ", 0
sht_rel:        db "REL     ", 0
sht_shlib:      db "SHLIB   ", 0
sht_dynsym:     db "DYNSYM  ", 0
sht_init_arr:   db "INIT_ARR", 0
sht_fini_arr:   db "FINI_ARR", 0
sht_other:      db "(other) ", 0

section .text
global _start

_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0]
    cmp     rcx, 2
    jne     .usage

    pop     r12                      ; r12 = path

    ; open / read
    mov     eax, SYS_OPEN
    mov     rdi, r12
    mov     esi, O_RDONLY
    xor     edx, edx
    syscall
    test    rax, rax
    js      .err_open
    mov     r13d, eax                ; fd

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

    ; Sanity: header must be at least Elf64 size (64 bytes)
    cmp     qword [nread], 64
    jb      .err_short

    ; Magic
    mov     eax, [buf]
    cmp     eax, 0x464C457F
    jne     .err_magic

    ; Must be ELFCLASS64
    cmp     byte [buf + EI_CLASS], 2
    jne     .err_class

    ; --- ELF Header section ---
    lea     rdi, [hdr_section]
    call    print_cstr

    ; Class
    lea     rdi, [lbl_class]
    call    print_cstr
    movzx   eax, byte [buf + EI_CLASS]
    cmp     eax, 1
    je      .c32
    cmp     eax, 2
    je      .c64
    lea     rdi, [cls_un]
    jmp     .c_done
.c32: lea rdi, [cls_32]
    jmp .c_done
.c64: lea rdi, [cls_64]
.c_done:
    call    print_cstr

    ; Data
    lea     rdi, [lbl_data]
    call    print_cstr
    movzx   eax, byte [buf + EI_DATA]
    cmp     eax, 1
    je      .d_lsb
    cmp     eax, 2
    je      .d_msb
    lea     rdi, [cls_un]
    jmp     .d_done
.d_lsb: lea rdi, [data_lsb]
    jmp .d_done
.d_msb: lea rdi, [data_msb]
.d_done:
    call    print_cstr

    ; OS/ABI
    lea     rdi, [lbl_osabi]
    call    print_cstr
    movzx   eax, byte [buf + EI_OSABI]
    cmp     eax, 0
    je      .a_sysv
    cmp     eax, 3
    je      .a_linux
    cmp     eax, 6
    je      .a_solaris
    cmp     eax, 9
    je      .a_freebsd
    cmp     eax, 12
    je      .a_openbsd
    lea     rdi, [abi_other]
    jmp     .a_done
.a_sysv: lea rdi, [abi_sysv]
    jmp .a_done
.a_linux: lea rdi, [abi_linux]
    jmp .a_done
.a_solaris: lea rdi, [abi_solaris]
    jmp .a_done
.a_freebsd: lea rdi, [abi_freebsd]
    jmp .a_done
.a_openbsd: lea rdi, [abi_openbsd]
.a_done:
    call    print_cstr

    ; Type
    lea     rdi, [lbl_type]
    call    print_cstr
    movzx   eax, word [buf + E_TYPE]
    cmp     eax, 1
    je      .t_rel
    cmp     eax, 2
    je      .t_exec
    cmp     eax, 3
    je      .t_dyn
    cmp     eax, 4
    je      .t_core
    lea     rdi, [type_other]
    jmp     .t_done
.t_rel: lea rdi, [type_rel]
    jmp .t_done
.t_exec: lea rdi, [type_exec]
    jmp .t_done
.t_dyn: lea rdi, [type_dyn]
    jmp .t_done
.t_core: lea rdi, [type_core]
.t_done:
    call    print_cstr

    ; Machine
    lea     rdi, [lbl_machine]
    call    print_cstr
    movzx   eax, word [buf + E_MACHINE]
    cmp     eax, 3
    je      .m_386
    cmp     eax, 62
    je      .m_amd64
    cmp     eax, 40
    je      .m_arm
    cmp     eax, 183
    je      .m_aarch64
    cmp     eax, 243
    je      .m_riscv
    cmp     eax, 20
    je      .m_ppc
    cmp     eax, 21
    je      .m_ppc64
    lea     rdi, [mach_other]
    jmp     .m_done
.m_386: lea rdi, [mach_386]
    jmp .m_done
.m_amd64: lea rdi, [mach_x86_64]
    jmp .m_done
.m_arm: lea rdi, [mach_arm]
    jmp .m_done
.m_aarch64: lea rdi, [mach_aarch64]
    jmp .m_done
.m_riscv: lea rdi, [mach_riscv]
    jmp .m_done
.m_ppc: lea rdi, [mach_ppc]
    jmp .m_done
.m_ppc64: lea rdi, [mach_ppc64]
.m_done:
    call    print_cstr

    ; Entry point (qword)
    lea     rdi, [lbl_entry]
    call    print_cstr
    mov     rdi, [buf + E_ENTRY]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    ; Various 64/16/32-bit fields
    lea     rdi, [lbl_phoff]
    call    print_cstr
    mov     rdi, [buf + E_PHOFF]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_shoff]
    call    print_cstr
    mov     rdi, [buf + E_SHOFF]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_ehsize]
    call    print_cstr
    movzx   edi, word [buf + E_EHSIZE]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_phentsz]
    call    print_cstr
    movzx   edi, word [buf + E_PHENTSIZE]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_phnum]
    call    print_cstr
    movzx   edi, word [buf + E_PHNUM]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_shentsz]
    call    print_cstr
    movzx   edi, word [buf + E_SHENTSIZE]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_shnum]
    call    print_cstr
    movzx   edi, word [buf + E_SHNUM]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_shstrndx]
    call    print_cstr
    movzx   edi, word [buf + E_SHSTRNDX]
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; --- Program Headers section ---
    lea     rdi, [hdr_ph]
    call    print_cstr
    lea     rdi, [ph_hdr]
    call    print_cstr

    movzx   r12d, word [buf + E_PHNUM]
    test    r12d, r12d
    jz      .skip_ph
    mov     r13, [buf + E_PHOFF]      ; offset
    lea     r13, [buf + r13]          ; r13 = first phdr
    movzx   r14d, word [buf + E_PHENTSIZE]
    xor     ebx, ebx

.ph_loop:
    cmp     ebx, r12d
    jae     .skip_ph
    mov     rdi, rbx
    mov     rsi, 5
    call    print_uint_w
    lea     rdi, [sp_str]
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    ; type
    mov     edi, [r13 + PH_TYPE]
    call    print_ptype
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + PH_OFFSET]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + PH_VADDR]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + PH_FILESZ]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + PH_MEMSZ]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     edi, [r13 + PH_FLAGS]
    call    print_pflags
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + PH_ALIGN]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    add     r13, r14
    inc     ebx
    jmp     .ph_loop
.skip_ph:

    ; --- Section Headers section ---
    lea     rdi, [hdr_sh]
    call    print_cstr
    lea     rdi, [sh_hdr]
    call    print_cstr

    movzx   r12d, word [buf + E_SHNUM]
    test    r12d, r12d
    jz      .skip_sh
    mov     r13, [buf + E_SHOFF]
    lea     r13, [buf + r13]
    movzx   r14d, word [buf + E_SHENTSIZE]

    ; Resolve shstrtab base in memory
    movzx   eax, word [buf + E_SHSTRNDX]
    cmp     eax, r12d
    jae     .skip_sh
    movzx   ecx, word [buf + E_SHENTSIZE]
    imul    eax, ecx
    add     rax, r13
    sub     rax, [buf + E_SHOFF]      ; ... no, that's wrong; rebuild
    ; Easier: compute (buf + shoff) + shstrndx*shentsize directly.
    movzx   eax, word [buf + E_SHSTRNDX]
    movzx   ecx, word [buf + E_SHENTSIZE]
    imul    eax, ecx
    add     rax, [buf + E_SHOFF]
    lea     r15, [buf + rax]          ; r15 = shstrtab's section header
    mov     r15, [r15 + SH_OFFSET]
    lea     r15, [buf + r15]          ; r15 = base of shstrtab content

    xor     ebx, ebx
.sh_loop:
    cmp     ebx, r12d
    jae     .skip_sh
    mov     rdi, rbx
    mov     rsi, 5
    call    print_uint_w
    lea     rdi, [sp_str]
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    mov     edi, [r13 + SH_TYPE]
    call    print_stype
    lea     rdi, [sp_str]
    call    print_cstr

    mov     edi, [r13 + SH_FLAGS]
    call    print_sflags
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + SH_ADDR]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + SH_OFFSET]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    mov     rdi, [r13 + SH_SIZE]
    mov     rsi, 12
    call    print_hex_w
    lea     rdi, [sp_str]
    call    print_cstr

    ; section name
    mov     eax, [r13 + SH_NAME]
    lea     rdi, [r15 + rax]
    call    print_cstr
    lea     rdi, [nl]
    call    print_cstr

    add     r13, r14
    inc     ebx
    jmp     .sh_loop
.skip_sh:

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
.err_short:
    lea     rdi, [err_short]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall
.err_magic:
    lea     rdi, [err_magic]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 4
    syscall
.err_class:
    lea     rdi, [err_class]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 5
    syscall

; ---- print_ptype(edi=PT_* value) ------------------------------------
print_ptype:
    cmp     edi, 7
    ja      .check_gnu
    mov     eax, edi
    imul    eax, PT_NAME_LEN
    lea     rdi, [pt_names_table + rax]
    call    print_cstr
    ret
.check_gnu:
    mov     eax, edi
    cmp     eax, 0x6474E550
    je      .eh_frame
    cmp     eax, 0x6474E551
    je      .gnu_stack
    cmp     eax, 0x6474E552
    je      .gnu_relro
    cmp     eax, 0x6474E553
    je      .gnu_prop
    lea     rdi, [pt_other_name]
    call    print_cstr
    ret
.eh_frame: lea rdi, [pt_gnu_eh_frame]
    call print_cstr
    ret
.gnu_stack: lea rdi, [pt_gnu_stack]
    call print_cstr
    ret
.gnu_relro: lea rdi, [pt_gnu_relro]
    call print_cstr
    ret
.gnu_prop: lea rdi, [pt_gnu_prop]
    call print_cstr
    ret

; ---- print_pflags(edi=flags) -> "RWX" with disabled bits as '-' ----
; Bits: 0x1 = X, 0x2 = W, 0x4 = R
print_pflags:
    sub     rsp, 16
    mov     byte [rsp + 3], 0
    mov     byte [rsp], '-'
    mov     byte [rsp + 1], '-'
    mov     byte [rsp + 2], '-'
    test    edi, 4
    jz      .skip_r
    mov     byte [rsp], 'R'
.skip_r:
    test    edi, 2
    jz      .skip_w
    mov     byte [rsp + 1], 'W'
.skip_w:
    test    edi, 1
    jz      .skip_x
    mov     byte [rsp + 2], 'X'
.skip_x:
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 3
    syscall
    add     rsp, 16
    ret

; ---- print_stype(edi=SHT_* value) -----------------------------------
print_stype:
    cmp     edi, 16
    ja      .other
    mov     eax, edi
    cmp     eax, 0
    je      .null
    cmp     eax, 1
    je      .progbits
    cmp     eax, 2
    je      .symtab
    cmp     eax, 3
    je      .strtab
    cmp     eax, 4
    je      .rela
    cmp     eax, 5
    je      .hash
    cmp     eax, 6
    je      .dynamic
    cmp     eax, 7
    je      .note
    cmp     eax, 8
    je      .nobits
    cmp     eax, 9
    je      .rel
    cmp     eax, 10
    je      .shlib
    cmp     eax, 11
    je      .dynsym
    cmp     eax, 14
    je      .init_arr
    cmp     eax, 15
    je      .fini_arr
.other:
    lea     rdi, [sht_other]
    call    print_cstr
    ret
.null: lea rdi, [sht_null]
    call print_cstr
    ret
.progbits: lea rdi, [sht_progbits]
    call print_cstr
    ret
.symtab: lea rdi, [sht_symtab]
    call print_cstr
    ret
.strtab: lea rdi, [sht_strtab]
    call print_cstr
    ret
.rela: lea rdi, [sht_rela]
    call print_cstr
    ret
.hash: lea rdi, [sht_hash]
    call print_cstr
    ret
.dynamic: lea rdi, [sht_dynamic]
    call print_cstr
    ret
.note: lea rdi, [sht_note]
    call print_cstr
    ret
.nobits: lea rdi, [sht_nobits]
    call print_cstr
    ret
.rel: lea rdi, [sht_rel]
    call print_cstr
    ret
.shlib: lea rdi, [sht_shlib]
    call print_cstr
    ret
.dynsym: lea rdi, [sht_dynsym]
    call print_cstr
    ret
.init_arr: lea rdi, [sht_init_arr]
    call print_cstr
    ret
.fini_arr: lea rdi, [sht_fini_arr]
    call print_cstr
    ret

; ---- print_sflags(edi=sh_flags) -> "WAX" flag string ----------------
; Bits: 0x1 = W (writable), 0x2 = A (alloc), 0x4 = X (execute)
print_sflags:
    sub     rsp, 16
    mov     byte [rsp + 3], 0
    mov     byte [rsp + 0], '-'
    mov     byte [rsp + 1], '-'
    mov     byte [rsp + 2], '-'
    test    edi, 1
    jz      .skip_w
    mov     byte [rsp + 0], 'W'
.skip_w:
    test    edi, 2
    jz      .skip_a
    mov     byte [rsp + 1], 'A'
.skip_a:
    test    edi, 4
    jz      .skip_x
    mov     byte [rsp + 2], 'X'
.skip_x:
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 3
    syscall
    add     rsp, 16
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
    mov     edi, STDOUT
    syscall
.done:
    pop     rdi
    ret

; ---- print_hex64(rdi=value) — 16 hex chars --------------------------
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

; ---- print_hex_w(rdi=value, rsi=width 1..16) -----------------------
; Prints the low `width` hex digits.
print_hex_w:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32
    mov     rax, rdi
    mov     r9, rsi                  ; keep the original width across the loop
    mov     rcx, rsi
    lea     rdi, [rsp + rcx]         ; rdi points just past the last digit
    lea     r8,  [rel hex_digits]
.next:
    test    rcx, rcx
    jz      .out
    mov     rdx, rax
    and     rdx, 0xF
    movzx   edx, byte [r8 + rdx]
    dec     rdi
    mov     [rdi], dl
    shr     rax, 4
    dec     rcx
    jmp     .next
.out:
    mov     rsi, rdi
    mov     rdx, r9                  ; write exactly `width` bytes
    test    rdx, rdx
    jz      .done
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall
.done:
    leave
    ret

; ---- print_uint(rdi=value) — decimal, no padding ---------------------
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

; ---- print_uint_w(rdi=value, rsi=width) — left-pad with spaces -----
print_uint_w:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 64
    mov     rax, rdi
    lea     rdi, [rbp - 1]
    mov     byte [rdi], 0
    mov     ecx, 10
    xor     r8d, r8d                ; digit count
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
