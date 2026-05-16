; minidis.asm — a partial x86-64 disassembler in pure asm.
;
; Build:   nasm -f elf64 -g -F dwarf minidis.asm -o minidis.o
;          ld -no-pie minidis.o -o minidis
; Run:     ./minidis ../04-shellcode-toolkit/execve.bin
;
; Supported opcode subset (everything the lecture binaries use):
;
;   REX prefix              40..4F  (W and B bits decoded)
;   push reg64              50+rd
;   pop  reg64              58+rd
;   nop                     90
;   ret                     C3
;   syscall                 0F 05
;   mov  r32/64, imm        B8+rd ...   (REX.W picks imm size)
;   xor  r/m, r             31         (mod==11 only)
;   add  r/m, r             01
;   sub  r/m, r             29
;   mov  r/m, r             89
;   jmp  short              EB + disp8
;   jcc  short              70..7F + disp8
;   jmp  near               E9 + disp32
;   call rel32              E8 + disp32
;
; Unknown opcodes print "??" and consume one byte. The decoder always
; makes forward progress.

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_OPEN  2
%define SYS_CLOSE 3
%define SYS_EXIT  60
%define STDOUT    1
%define O_RDONLY  0
%define BUF_SZ    65536
%define INST_FIELD_WIDTH 30

section .bss align=64
in_buf:            resb BUF_SZ
nread:             resq 1
decode_inst_start: resq 1

section .rodata
hex_digits: db "0123456789abcdef"

usage_msg:  db "usage: minidis <binary>", 10, 0
err_open:   db "error: cannot open file", 10, 0

mne_push:    db "push", 0
mne_pop:     db "pop",  0
mne_nop:     db "nop",  0
mne_ret:     db "ret",  0
mne_syscall: db "syscall", 0
mne_mov:     db "mov",  0
mne_xor:     db "xor",  0
mne_add:     db "add",  0
mne_sub:     db "sub",  0
mne_call:    db "call", 0
mne_jmp:     db "jmp",  0
mne_unk:     db "??",   0

; Short-jcc table — 8 bytes per entry so we can index by (op & 0xF) * 8.
align 8
jcc_table:
    db "jo",   0,0,0,0,0,0
    db "jno",  0,0,0,0,0
    db "jb",   0,0,0,0,0,0
    db "jae",  0,0,0,0,0
    db "je",   0,0,0,0,0,0
    db "jne",  0,0,0,0,0
    db "jbe",  0,0,0,0,0
    db "ja",   0,0,0,0,0,0
    db "js",   0,0,0,0,0,0
    db "jns",  0,0,0,0,0
    db "jp",   0,0,0,0,0,0
    db "jnp",  0,0,0,0,0
    db "jl",   0,0,0,0,0,0
    db "jge",  0,0,0,0,0
    db "jle",  0,0,0,0,0
    db "jg",   0,0,0,0,0,0

; 16 register names, 5 bytes per slot (4-char name + NUL).
align 16
reg_names_64:
    db "rax",0,0, "rcx",0,0, "rdx",0,0, "rbx",0,0
    db "rsp",0,0, "rbp",0,0, "rsi",0,0, "rdi",0,0
    db "r8",0,0,0, "r9",0,0,0, "r10",0,0, "r11",0,0
    db "r12",0,0, "r13",0,0, "r14",0,0, "r15",0,0
REG_NAME_STRIDE equ 5

reg_names_32:
    db "eax",0,0, "ecx",0,0, "edx",0,0, "ebx",0,0
    db "esp",0,0, "ebp",0,0, "esi",0,0, "edi",0,0
    db "r8d",0,0, "r9d",0,0, "r10d",0, "r11d",0
    db "r12d",0,  "r13d",0,  "r14d",0,  "r15d",0
REG32_NAME_STRIDE equ 5

section .text
global _start

_start:
    pop     rcx
    pop     rax                       ; argv[0]
    cmp     rcx, 2
    jne     .usage
    pop     r12                       ; r12 = path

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
    lea     rsi, [in_buf]
    mov     edx, BUF_SZ
    syscall
    test    rax, rax
    jle     .err_open
    mov     [nread], rax
    mov     eax, SYS_CLOSE
    mov     edi, r13d
    syscall

    xor     r14, r14
    mov     r15, [nread]
.loop:
    cmp     r14, r15
    jae     .done
    mov     [decode_inst_start], r14

    ; address column
    mov     rdi, r14
    call    print_hex16
    mov     edi, ':'
    call    print_char
    mov     edi, ' '
    call    print_char

    ; decode_one advances r14 directly to "past last byte consumed".
    ; It returns bytes-consumed in rax purely as diagnostic info; we
    ; don't add it to r14 here (an earlier version did, which caused
    ; every iteration to skip the next instruction).
    call    decode_one
    cmp     r14, [decode_inst_start]
    jne     .loop                     ; r14 advanced → keep going
    inc     r14                       ; defensive: avoid zero-length spin
    jmp     .loop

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
.err_open:
    lea     rdi, [err_open]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; ===================================================================
; decode_one — decodes one instruction starting at r14, prints it,
; returns rax = bytes consumed.
;
; r14 is updated as we consume bytes. The instruction-start offset is
; saved in [decode_inst_start] by the caller (so print_inst_bytes can
; range from start to current r14).
; ===================================================================
decode_one:
    push    rbx
    push    rbp
    push    r12
    push    r13

    ; REX prefix
    xor     ebx, ebx                  ; rex_w
    xor     r12d, r12d                ; rex_b (extends rm or push/pop reg)
    xor     r13d, r13d                ; rex_r (extends reg field)
    mov     al, [in_buf + r14]
    mov     dl, al
    and     dl, 0xF0
    cmp     dl, 0x40
    jne     .no_rex
    test    al, 0x08
    jz      .no_w
    mov     ebx, 1
.no_w:
    test    al, 0x01
    jz      .no_b
    mov     r12d, 1
.no_b:
    test    al, 0x04
    jz      .no_r
    mov     r13d, 1
.no_r:
    inc     r14
.no_rex:

    movzx   ecx, byte [in_buf + r14]
    inc     r14

    ; --- single-byte opcodes that take no operand bytes ---

    ; push reg64 (50+rd)
    cmp     ecx, 0x50
    jb      .skip_push
    cmp     ecx, 0x57
    ja      .skip_push
    sub     ecx, 0x50
    mov     edx, ecx
    test    r12d, r12d
    jz      .push_done
    or      edx, 8
.push_done:
    push    rdx                       ; preserve reg index across prints
    call    print_inst_bytes
    lea     rdi, [mne_push]
    call    print_padmne
    pop     rdx
    call    print_reg64_idx
    call    print_nl
    jmp     .out
.skip_push:

    ; push imm8 (6A + 1 byte)
    cmp     ecx, 0x6A
    jne     .skip_push_imm8
    inc     r14
    call    print_inst_bytes
    lea     rdi, [mne_push]
    call    print_padmne
    movsx   rdi, byte [in_buf + r14 - 1]
    call    print_hex8_0x
    call    print_nl
    jmp     .out
.skip_push_imm8:

    ; push imm32 (68 + 4 bytes)
    cmp     ecx, 0x68
    jne     .skip_push_imm32
    add     r14, 4
    call    print_inst_bytes
    lea     rdi, [mne_push]
    call    print_padmne
    mov     rax, r14
    sub     rax, 4
    mov     edi, [in_buf + rax]
    call    print_hex32_0x
    call    print_nl
    jmp     .out
.skip_push_imm32:

    ; pop reg64 (58+rd)
    cmp     ecx, 0x58
    jb      .skip_pop
    cmp     ecx, 0x5F
    ja      .skip_pop
    sub     ecx, 0x58
    mov     edx, ecx
    test    r12d, r12d
    jz      .pop_done
    or      edx, 8
.pop_done:
    push    rdx
    call    print_inst_bytes
    lea     rdi, [mne_pop]
    call    print_padmne
    pop     rdx
    call    print_reg64_idx
    call    print_nl
    jmp     .out
.skip_pop:

    cmp     ecx, 0x90
    jne     .skip_nop
    call    print_inst_bytes
    lea     rdi, [mne_nop]
    call    print_padmne
    call    print_nl
    jmp     .out
.skip_nop:

    cmp     ecx, 0xC3
    jne     .skip_ret
    call    print_inst_bytes
    lea     rdi, [mne_ret]
    call    print_padmne
    call    print_nl
    jmp     .out
.skip_ret:

    ; 0F 05: syscall
    cmp     ecx, 0x0F
    jne     .skip_0f
    cmp     byte [in_buf + r14], 0x05
    jne     .skip_syscall
    inc     r14
    call    print_inst_bytes
    lea     rdi, [mne_syscall]
    call    print_padmne
    call    print_nl
    jmp     .out
.skip_syscall:
.skip_0f:

    ; B8..BF: mov reg, imm
    cmp     ecx, 0xB8
    jb      .skip_movimm
    cmp     ecx, 0xBF
    ja      .skip_movimm
    sub     ecx, 0xB8
    mov     edx, ecx
    test    r12d, r12d
    jz      .mvi_no_b
    or      edx, 8
.mvi_no_b:
    test    ebx, ebx
    jz      .mvi32
    ; imm64
    add     r14, 8
    push    rdx
    call    print_inst_bytes
    lea     rdi, [mne_mov]
    call    print_padmne
    pop     rdx
    call    print_reg64_idx
    mov     edi, ','
    call    print_char
    mov     edi, ' '
    call    print_char
    mov     rax, r14
    sub     rax, 8
    mov     rdi, [in_buf + rax]
    call    print_hex64_0x
    call    print_nl
    jmp     .out
.mvi32:
    add     r14, 4
    push    rdx
    call    print_inst_bytes
    lea     rdi, [mne_mov]
    call    print_padmne
    pop     rdx
    call    print_reg32_idx
    mov     edi, ','
    call    print_char
    mov     edi, ' '
    call    print_char
    mov     rax, r14
    sub     rax, 4
    mov     edi, [in_buf + rax]
    call    print_hex32_0x
    call    print_nl
    jmp     .out
.skip_movimm:

    ; E8: call rel32
    cmp     ecx, 0xE8
    jne     .skip_call
    add     r14, 4
    call    print_inst_bytes
    lea     rdi, [mne_call]
    call    print_padmne
    mov     rax, r14
    sub     rax, 4
    movsxd  rdi, dword [in_buf + rax]
    add     rdi, r14
    call    print_hex16
    call    print_nl
    jmp     .out
.skip_call:

    ; E9: jmp rel32
    cmp     ecx, 0xE9
    jne     .skip_jmp32
    add     r14, 4
    call    print_inst_bytes
    lea     rdi, [mne_jmp]
    call    print_padmne
    mov     rax, r14
    sub     rax, 4
    movsxd  rdi, dword [in_buf + rax]
    add     rdi, r14
    call    print_hex16
    call    print_nl
    jmp     .out
.skip_jmp32:

    ; EB: jmp rel8
    cmp     ecx, 0xEB
    jne     .skip_jmp8
    inc     r14
    call    print_inst_bytes
    lea     rdi, [mne_jmp]
    call    print_padmne
    movsx   rdi, byte [in_buf + r14 - 1]
    add     rdi, r14
    call    print_hex16
    call    print_nl
    jmp     .out
.skip_jmp8:

    ; 70..7F: jcc rel8
    cmp     ecx, 0x70
    jb      .skip_jcc
    cmp     ecx, 0x7F
    ja      .skip_jcc
    inc     r14
    sub     ecx, 0x70
    push    rcx
    call    print_inst_bytes
    pop     rcx
    lea     rdi, [jcc_table]
    shl     ecx, 3
    add     rdi, rcx
    call    print_padmne
    movsx   rdi, byte [in_buf + r14 - 1]
    add     rdi, r14
    call    print_hex16
    call    print_nl
    jmp     .out
.skip_jcc:

    ; ALU reg-reg with REX.W: 31 (xor), 29 (sub), 01 (add), 89 (mov)
    cmp     ecx, 0x31
    jne     .skip_xor
    lea     rbp, [mne_xor]
    jmp     .alu_rmr
.skip_xor:
    cmp     ecx, 0x29
    jne     .skip_sub
    lea     rbp, [mne_sub]
    jmp     .alu_rmr
.skip_sub:
    cmp     ecx, 0x01
    jne     .skip_add
    lea     rbp, [mne_add]
    jmp     .alu_rmr
.skip_add:
    cmp     ecx, 0x89
    jne     .skip_mov_rr
    lea     rbp, [mne_mov]
    jmp     .alu_rmr
.skip_mov_rr:

    ; --- unknown opcode ---
    call    print_inst_bytes
    lea     rdi, [mne_unk]
    call    print_padmne
    call    print_nl
    jmp     .out

.alu_rmr:
    ; Read ModR/M byte. rbp = mnemonic pointer.
    movzx   r8, byte [in_buf + r14]
    inc     r14
    ; Compute reg and rm indices BEFORE the prints (which clobber rdx).
    ; Stash them on the stack since print_inst_bytes/print_padmne won't
    ; preserve any caller-saved register.
    ; reg = (modrm >> 3) & 7, extended by REX.R
    mov     edx, r8d
    shr     edx, 3
    and     edx, 7
    test    r13d, r13d
    jz      .ar_no_r
    or      edx, 8
.ar_no_r:
    ; rm = modrm & 7, extended by REX.B
    mov     ecx, r8d
    and     ecx, 7
    test    r12d, r12d
    jz      .ar_no_b
    or      ecx, 8
.ar_no_b:
    sub     rsp, 16
    mov     [rsp + 0], edx            ; saved reg index
    mov     [rsp + 4], ecx            ; saved rm  index
    call    print_inst_bytes
    mov     rdi, rbp
    call    print_padmne
    ; Print "rm, reg" — Intel order, destination first.
    mov     edx, [rsp + 4]            ; rm
    call    print_reg64_idx
    mov     edi, ','
    call    print_char
    mov     edi, ' '
    call    print_char
    mov     edx, [rsp + 0]            ; reg
    call    print_reg64_idx
    call    print_nl
    add     rsp, 16

.out:
    mov     rax, r14
    sub     rax, [decode_inst_start]
    pop     r13
    pop     r12
    pop     rbp
    pop     rbx
    ret

; ===================================================================
;                       printing helpers
; ===================================================================
print_inst_bytes:
    push    rbx
    push    r12
    push    r13
    mov     r12, [decode_inst_start]
    mov     r13, r14
    xor     ebx, ebx
.loop:
    cmp     r12, r13
    jae     .pad
    movzx   eax, byte [in_buf + r12]
    mov     rdi, rax
    call    print_hex8
    mov     edi, ' '
    call    print_char
    inc     r12
    add     ebx, 3
    jmp     .loop
.pad:
    cmp     ebx, INST_FIELD_WIDTH
    jge     .done
    mov     edi, ' '
    call    print_char
    inc     ebx
    jmp     .pad
.done:
    pop     r13
    pop     r12
    pop     rbx
    ret

print_padmne:
    call    print_cstr
    mov     edi, ' '
    call    print_char
    ret

print_nl:
    mov     edi, 10
    jmp     print_char

print_char:
    sub     rsp, 16
    mov     [rsp], dil
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 1
    syscall
    add     rsp, 16
    ret

print_reg64_idx:
    push    rcx
    push    rax
    lea     rdi, [reg_names_64]
    mov     rcx, rdx
    imul    rcx, rcx, REG_NAME_STRIDE
    add     rdi, rcx
    call    print_cstr
    pop     rax
    pop     rcx
    ret

print_reg32_idx:
    push    rcx
    push    rax
    lea     rdi, [reg_names_32]
    mov     rcx, rdx
    imul    rcx, rcx, REG32_NAME_STRIDE
    add     rdi, rcx
    call    print_cstr
    pop     rax
    pop     rcx
    ret

print_hex8:
    sub     rsp, 16
    movzx   eax, dil
    lea     r8, [rel hex_digits]
    mov     rdx, rax
    shr     rdx, 4
    movzx   edx, byte [r8 + rdx]
    mov     [rsp], dl
    and     eax, 0xF
    movzx   eax, byte [r8 + rax]
    mov     [rsp + 1], al
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 2
    syscall
    add     rsp, 16
    ret

print_hex16:
    sub     rsp, 16
    mov     rax, rdi
    lea     r8, [rel hex_digits]
    mov     rdx, rax
    shr     rdx, 12
    and     edx, 0xF
    movzx   edx, byte [r8 + rdx]
    mov     [rsp + 0], dl
    mov     rdx, rax
    shr     rdx, 8
    and     edx, 0xF
    movzx   edx, byte [r8 + rdx]
    mov     [rsp + 1], dl
    mov     rdx, rax
    shr     rdx, 4
    and     edx, 0xF
    movzx   edx, byte [r8 + rdx]
    mov     [rsp + 2], dl
    and     eax, 0xF
    movzx   eax, byte [r8 + rax]
    mov     [rsp + 3], al
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 4
    syscall
    add     rsp, 16
    ret

print_hex8_0x:
    push    rdi
    mov     edi, '0'
    call    print_char
    mov     edi, 'x'
    call    print_char
    pop     rdi
    call    print_hex8
    ret

print_hex32_0x:
    push    rdi
    mov     edi, '0'
    call    print_char
    mov     edi, 'x'
    call    print_char
    pop     rdi
    sub     rsp, 16
    mov     eax, edi
    lea     rsi, [rsp]
    lea     r8, [rel hex_digits]
    mov     ecx, 8
.next:
    mov     rdx, rax
    shr     rdx, 28
    and     edx, 0xF
    movzx   edx, byte [r8 + rdx]
    mov     [rsi], dl
    inc     rsi
    shl     eax, 4
    dec     ecx
    jnz     .next
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 8
    syscall
    add     rsp, 16
    ret

print_hex64_0x:
    push    rdi
    mov     edi, '0'
    call    print_char
    mov     edi, 'x'
    call    print_char
    pop     rdi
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

section .note.GNU-stack noalloc noexec nowrite progbits
