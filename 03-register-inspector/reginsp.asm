; reginsp.asm — dump all general-purpose registers + RFLAGS bit-by-bit.
;
; Build:   nasm -f elf64 -g -F dwarf reginsp.asm -o reginsp.o
;          ld -no-pie reginsp.o -o reginsp
; Run:     ./reginsp
;
; What this does:
;   1) Seeds each GPR with a recognizable pattern (so you can verify the
;      dump actually reads them).
;   2) PUSHFQ-pops RFLAGS into RAX, then saves it.
;   3) Saves every GPR to a fixed buffer.
;   4) Prints each register name + 16-char hex value, then a flag table.
;
; What Creel covers in this lecture:
;   - All 16 GPRs and their narrower forms (e.g. RAX/EAX/AX/AL).
;   - RFLAGS bit assignments: CF, PF, AF, ZF, SF, TF, IF, DF, OF, ...
;   - PUSHFQ / POPFQ as the canonical way to snapshot RFLAGS.
;   - Why some instructions write the same flags differently
;     (e.g. ADD updates CF/OF/SF/ZF/PF, INC updates everything except CF).

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .bss
align 8
gpr_buf:    resq 16                  ; storage for all 16 GPRs
flags_val:  resq 1                   ; storage for RFLAGS

section .rodata
; Register names, 4 bytes each (padded). Order matches the save sequence.
reg_names:
    db "RAX ",0
    db "RBX ",0
    db "RCX ",0
    db "RDX ",0
    db "RSI ",0
    db "RDI ",0
    db "RBP ",0
    db "RSP ",0
    db "R8  ",0
    db "R9  ",0
    db "R10 ",0
    db "R11 ",0
    db "R12 ",0
    db "R13 ",0
    db "R14 ",0
    db "R15 ",0

hex_digits: db "0123456789abcdef"

hdr_gpr:    db "== General-purpose registers ==", 10, 0
hdr_flags:  db 10, "== RFLAGS (bit by bit) ==", 10, 0
prefix_eq:  db " = 0x", 0
nl:         db 10, 0
bit_set:    db " 1", 0
bit_clear:  db " 0", 0
colon_sp:   db ": ", 0

; Flag bit table: each entry = bit index (1 byte) + name string ptr
; (8 bytes). Total entry size = 9 bytes. The qword read at offset 1 is
; unaligned but x86-64 handles unaligned loads fine.
;
; Bit positions per Intel SDM Vol.1 §3.4.3.
flag_table:
    db 0
    dq fname_CF
    db 2
    dq fname_PF
    db 4
    dq fname_AF
    db 6
    dq fname_ZF
    db 7
    dq fname_SF
    db 8
    dq fname_TF
    db 9
    dq fname_IF
    db 10
    dq fname_DF
    db 11
    dq fname_OF
    db 14
    dq fname_NT
    db 16
    dq fname_RF
    db 17
    dq fname_VM
    db 18
    dq fname_AC
    db 21
    dq fname_ID
flag_table_end:
FLAG_ENTRY_SIZE equ 9                 ; 1 byte index + 8 byte ptr

fname_CF: db "CF (carry)        ", 0
fname_PF: db "PF (parity)       ", 0
fname_AF: db "AF (aux carry)    ", 0
fname_ZF: db "ZF (zero)         ", 0
fname_SF: db "SF (sign)         ", 0
fname_TF: db "TF (trap)         ", 0
fname_IF: db "IF (interrupt)    ", 0
fname_DF: db "DF (direction)    ", 0
fname_OF: db "OF (overflow)     ", 0
fname_NT: db "NT (nested task)  ", 0
fname_RF: db "RF (resume)       ", 0
fname_VM: db "VM (v8086 mode)   ", 0
fname_AC: db "AC (align check)  ", 0
fname_ID: db "ID (cpuid avail)  ", 0

section .text
global _start

; ---- entry ------------------------------------------------------------
_start:
    ; Seed each register with a recognizable value. The lower 4 bits of
    ; the high nibble encode the register index (RAX=0..R15=15), the rest
    ; is 0xCAFEBABE0000.... Easy to spot in the dump.
    mov     rax, 0x00CAFEBABE000000 + 0
    mov     rbx, 0x00CAFEBABE000000 + 1
    mov     rcx, 0x00CAFEBABE000000 + 2
    mov     rdx, 0x00CAFEBABE000000 + 3
    mov     rsi, 0x00CAFEBABE000000 + 4
    mov     rdi, 0x00CAFEBABE000000 + 5
    mov     rbp, 0x00CAFEBABE000000 + 6
    ; Don't clobber RSP — we still need to call/return. We'll log its
    ; real value (the kernel-supplied stack pointer).
    mov     r8,  0x00CAFEBABE000000 + 8
    mov     r9,  0x00CAFEBABE000000 + 9
    mov     r10, 0x00CAFEBABE000000 + 10
    mov     r11, 0x00CAFEBABE000000 + 11
    mov     r12, 0x00CAFEBABE000000 + 12
    mov     r13, 0x00CAFEBABE000000 + 13
    mov     r14, 0x00CAFEBABE000000 + 14
    mov     r15, 0x00CAFEBABE000000 + 15

    ; Force a known interesting RFLAGS state: ZF=1, CF=1.
    ; We'll do this *after* saving the seed values, so the GPR dump
    ; reflects the seeded values above.
    mov     [gpr_buf + 0*8],  rax
    mov     [gpr_buf + 1*8],  rbx
    mov     [gpr_buf + 2*8],  rcx
    mov     [gpr_buf + 3*8],  rdx
    mov     [gpr_buf + 4*8],  rsi
    mov     [gpr_buf + 5*8],  rdi
    mov     [gpr_buf + 6*8],  rbp
    mov     [gpr_buf + 7*8],  rsp
    mov     [gpr_buf + 8*8],  r8
    mov     [gpr_buf + 9*8],  r9
    mov     [gpr_buf + 10*8], r10
    mov     [gpr_buf + 11*8], r11
    mov     [gpr_buf + 12*8], r12
    mov     [gpr_buf + 13*8], r13
    mov     [gpr_buf + 14*8], r14
    mov     [gpr_buf + 15*8], r15

    ; Generate a controlled RFLAGS snapshot: sub equal -> ZF=1, no CF.
    ; Then add to set CF.
    xor     eax, eax                ; ZF=1, CF=0, SF=0, PF=1, OF=0
    stc                             ; CF=1
    pushfq
    pop     rax
    mov     [flags_val], rax

    ; ---- print GPR section ------------------------------------------
    lea     rdi, [hdr_gpr]
    call    print_cstr

    xor     r12, r12                ; r12 = i = 0
.loop:
    cmp     r12, 16
    jae     .done_gpr

    ; print name (5 bytes including trailing space)
    lea     rsi, [reg_names]
    mov     rax, r12
    imul    rax, 5
    add     rsi, rax
    mov     edx, 4
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    syscall

    ; print " = 0x"
    lea     rdi, [prefix_eq]
    call    print_cstr

    ; print the 64-bit hex value
    mov     rdi, [gpr_buf + r12*8]
    call    print_hex64

    ; newline
    lea     rdi, [nl]
    call    print_cstr

    inc     r12
    jmp     .loop
.done_gpr:

    ; ---- print flag table -------------------------------------------
    lea     rdi, [hdr_flags]
    call    print_cstr

    mov     rax, [flags_val]        ; rax = RFLAGS

    lea     r13, [flag_table]
    lea     r14, [flag_table_end]
.fl_loop:
    cmp     r13, r14
    jae     .done_flags

    movzx   r15, byte [r13]         ; r15 = bit index
    mov     rdi, [r13 + 1]          ; rdi -> name string

    push    rax                      ; preserve flags value
    call    print_cstr               ; print name (preserves rax via stack)
    pop     rax

    ; figure out the bit
    mov     rcx, r15
    mov     rdx, rax
    shr     rdx, cl
    and     rdx, 1

    test    rdx, rdx
    jz      .clear
    lea     rdi, [bit_set]
    jmp     .nl
.clear:
    lea     rdi, [bit_clear]
.nl:
    push    rax
    call    print_cstr
    lea     rdi, [nl]
    call    print_cstr
    pop     rax

    add     r13, FLAG_ENTRY_SIZE
    jmp     .fl_loop
.done_flags:

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- helpers ----------------------------------------------------------

; print_cstr(rdi=ptr) — write NUL-terminated string to stdout.
; Clobbers rax, rcx, rdx, rsi, r11. Preserves rdi.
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

; print_hex64(rdi=value) — write a 16-char zero-padded hex value.
; Clobbers rax, rcx, rdx, rsi, r11.
print_hex64:
    sub     rsp, 24                  ; scratch buffer (16 bytes + alignment)
    mov     rax, rdi
    lea     rsi, [rsp]               ; rsi = buffer start
    lea     r8,  [rel hex_digits]    ; RIP-relative base (register index
                                     ; below would force absolute mode).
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
