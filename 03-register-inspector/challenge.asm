; challenge.asm — harder register inspector.
;
; Beyond the base lecture:
;   * Reads CPUID leaf 0 (vendor) and leaves 0x80000002..0x80000004
;     (brand string), prints both.
;   * Reads MXCSR via STMXCSR and decodes the SIMD floating-point
;     control/status bits.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o reginsp_hard
;
; Notes:
;   - CPUID clobbers EAX, EBX, ECX, EDX.
;   - The vendor string is 12 chars in EBX:EDX:ECX (in that byte order).
;   - The brand string is 48 chars over three leaves, EAX:EBX:ECX:EDX each.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .bss
align 16
mxcsr_buf:  resd 1
brand_buf:  resb 49                  ; 48 chars + NUL

section .rodata
hdr_cpu:    db "== CPU identity ==", 10, 0
lbl_vendor: db "Vendor: ", 0
lbl_brand:  db "Brand:  ", 0
hdr_mxcsr:  db 10, "== MXCSR ==", 10, 0
nl:         db 10, 0
prefix_eq:  db " = 0x", 0
hex_digits: db "0123456789abcdef"

; MXCSR bit names. Bits 0-5 = exception flags (IE, DE, ZE, OE, UE, PE).
; Bit 6 = DAZ, 7 = IM, 8 = DM, 9 = ZM, 10 = OM, 11 = UM, 12 = PM,
; bits 13-14 = rounding mode (two bits, decoded specially), 15 = FZ.
mxcsr_flag_table:
    db 0
    dq mname_IE
    db 1
    dq mname_DE
    db 2
    dq mname_ZE
    db 3
    dq mname_OE
    db 4
    dq mname_UE
    db 5
    dq mname_PE
    db 6
    dq mname_DAZ
    db 7
    dq mname_IM
    db 8
    dq mname_DM
    db 9
    dq mname_ZM
    db 10
    dq mname_OM
    db 11
    dq mname_UM
    db 12
    dq mname_PM
    db 15
    dq mname_FZ
mxcsr_flag_table_end:
FLAG_ENTRY_SIZE equ 9

mname_IE:  db "IE  (invalid op pending) ", 0
mname_DE:  db "DE  (denormal pending)   ", 0
mname_ZE:  db "ZE  (div-by-zero pending)", 0
mname_OE:  db "OE  (overflow pending)   ", 0
mname_UE:  db "UE  (underflow pending)  ", 0
mname_PE:  db "PE  (precision pending)  ", 0
mname_DAZ: db "DAZ (denormals are zero) ", 0
mname_IM:  db "IM  (invalid masked)     ", 0
mname_DM:  db "DM  (denormal masked)    ", 0
mname_ZM:  db "ZM  (div-by-zero masked) ", 0
mname_OM:  db "OM  (overflow masked)    ", 0
mname_UM:  db "UM  (underflow masked)   ", 0
mname_PM:  db "PM  (precision masked)   ", 0
mname_FZ:  db "FZ  (flush to zero)      ", 0

rmode_label: db "Rounding mode (RC) = ", 0
rmode_names:
    db "00 nearest", 0
    db "01 down   ", 0
    db "10 up     ", 0
    db "11 trunc  ", 0
RMODE_LEN equ 11                     ; bytes per rounding-mode label (incl NUL)

bit_set:   db " 1", 0
bit_clear: db " 0", 0

section .text
global _start

_start:
    ; ---------------- CPU vendor (leaf 0) ----------------
    lea     rdi, [hdr_cpu]
    call    print_cstr
    lea     rdi, [lbl_vendor]
    call    print_cstr

    xor     eax, eax                 ; leaf 0
    cpuid
    sub     rsp, 16
    mov     [rsp + 0], ebx
    mov     [rsp + 4], edx
    mov     [rsp + 8], ecx
    mov     byte [rsp + 12], 0

    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 12
    syscall
    add     rsp, 16

    lea     rdi, [nl]
    call    print_cstr

    ; ---------------- CPU brand (leaves 0x80000002..04) ----------------
    lea     rdi, [lbl_brand]
    call    print_cstr

    ; CPUID clobbers EBX, so we keep the next leaf in R15D (callee-saved
    ; across our own calls; CPUID itself doesn't touch r8-r15).
    lea     r12, [brand_buf]
    ; Use `strict qword` to force MOV r64,imm64 (10-byte) and prevent NASM
    ; from optimizing to MOV r/m64,imm32 (which sign-extends and triggers
    ; the "signed dword value exceeds bounds" warning).
    mov     r15, strict qword 0x80000002
.brand:
    mov     eax, r15d
    cpuid
    mov     [r12 + 0],  eax
    mov     [r12 + 4],  ebx
    mov     [r12 + 8],  ecx
    mov     [r12 + 12], edx
    add     r12, 16
    inc     r15d
    cmp     r15d, 0x80000005
    jb      .brand
.brand_done:
    mov     byte [brand_buf + 48], 0

    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [brand_buf]
    mov     edx, 48
    syscall

    lea     rdi, [nl]
    call    print_cstr

    ; ---------------- MXCSR ----------------
    lea     rdi, [hdr_mxcsr]
    call    print_cstr

    stmxcsr [mxcsr_buf]
    mov     eax, [mxcsr_buf]
    mov     r15d, eax                ; r15d = MXCSR

    ; Print raw hex. 32-bit MOV zero-extends, so rdi is now (uint32)r15d.
    mov     edi, r15d
    call    print_hex32_label

    ; Decode flags
    lea     r13, [mxcsr_flag_table]
    lea     r14, [mxcsr_flag_table_end]
.mx_loop:
    cmp     r13, r14
    jae     .mx_done

    movzx   rbp, byte [r13]
    mov     rdi, [r13 + 1]
    call    print_cstr

    mov     rcx, rbp
    mov     rdx, r15
    shr     rdx, cl
    and     rdx, 1
    test    rdx, rdx
    jz      .mx_zero
    lea     rdi, [bit_set]
    jmp     .mx_after
.mx_zero:
    lea     rdi, [bit_clear]
.mx_after:
    call    print_cstr
    lea     rdi, [nl]
    call    print_cstr
    add     r13, FLAG_ENTRY_SIZE
    jmp     .mx_loop
.mx_done:

    ; Rounding mode bits 13-14
    lea     rdi, [rmode_label]
    call    print_cstr

    mov     eax, r15d
    shr     eax, 13
    and     eax, 3
    imul    eax, RMODE_LEN + 1       ; +1 for the NUL between labels
    lea     rsi, [rmode_names]
    add     rsi, rax
    mov     rdi, rsi
    call    print_cstr

    lea     rdi, [nl]
    call    print_cstr

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- print_cstr (rdi=ptr) --------------------------------------------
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

; ---- print_hex32_label (rdi=value) — prints " = 0x" + 8 hex + newline ----
print_hex32_label:
    push    rdi
    lea     rdi, [prefix_eq]
    call    print_cstr
    pop     rdi

    sub     rsp, 16
    mov     eax, edi
    lea     rsi, [rsp]
    lea     r8,  [rel hex_digits]
    mov     ecx, 8
.next:
    mov     edx, eax
    shr     edx, 28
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

    lea     rdi, [nl]
    call    print_cstr
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
