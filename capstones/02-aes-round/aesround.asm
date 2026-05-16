; aesround.asm — one AES-128 round, two ways.
;
; Build:   nasm -f elf64 -g -F dwarf aesround.asm -o aesround.o
;          ld -no-pie aesround.o -o aesround
; Run:     ./aesround                   # runs both, cross-checks, benches
;
; AES-128 round = SubBytes -> ShiftRows -> MixColumns -> AddRoundKey
; on a 16-byte state. Two implementations:
;
;   round_table(state, key, out)
;       Manual software AES using the standard S-box for SubBytes, a
;       byte-shuffle for ShiftRows, and xtime + XOR for MixColumns.
;       Same byte layout as AES-NI (column-major).
;
;   round_aesni(state, key, out)
;       Single AESENC instruction. Hardware does everything.
;
; The two outputs are XORed; the result MUST be all zero.
;
; What this teaches:
;   * Real-world cryptographic primitive in assembly.
;   * The mismatch between the "natural" SubBytes -> ShiftRows order
;     and AESENC's internal ShiftRows -> SubBytes order — they're
;     equivalent because SubBytes is per-byte.
;   * AES-NI: AESENC, AESENCLAST, AESDEC, AESDECLAST, AESIMC, AESKEYGENASSIST.
;   * The RDTSC delta between a single AESENC and ~50+ instructions of
;     manual round-implementation is the entire reason these AES
;     instructions exist.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

section .bss align=64
state_in:  resb 16
key_in:    resb 16
out_table: resb 16
out_aesni: resb 16
xor_diff:  resb 16
sb_buf:    resb 16                    ; SubBytes scratch (round_table)
sr_buf:    resb 16                    ; ShiftRows scratch (round_table)

section .data align=16
; Test state and round key — arbitrary values for the cross-check.
state_init: db 0x32, 0x88, 0x31, 0xe0, 0x43, 0x5a, 0x31, 0x37
            db 0xf6, 0x30, 0x98, 0x07, 0xa8, 0x8d, 0xa2, 0x34
key_init:   db 0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6
            db 0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0

hdr_state: db "state : ", 0
hdr_key:   db "key   : ", 0
hdr_table: db "table : ", 0
hdr_aesni: db "aesni : ", 0
hdr_diff:  db "diff  : ", 0
hdr_match: db "table == aesni: MATCH", 10, 0
hdr_mismatch: db "table != aesni: MISMATCH", 10, 0

lbl_table_cycles: db "table round cycles: ", 0
lbl_aesni_cycles: db "aesni round cycles: ", 0
lbl_speed:        db "speedup table/aesni = ", 0
lbl_iters:        db "iterations: ", 0
fp_dot:           db ".", 0

; ShiftRows reorder table for byte i: out[i] = in[srperm[i]]
align 16
shiftrows_perm:
    db 0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11

; AES S-box (256 bytes). The standard Rijndael S-box.
align 64
sbox:
    db 0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76
    db 0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0
    db 0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15
    db 0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75
    db 0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84
    db 0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf
    db 0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8
    db 0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2
    db 0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73
    db 0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb
    db 0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79
    db 0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08
    db 0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a
    db 0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e
    db 0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf
    db 0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16

section .text
global _start

_start:
    ; Load test state + key
    movdqa  xmm0, [state_init]
    movdqu  [state_in], xmm0
    movdqa  xmm0, [key_init]
    movdqu  [key_in], xmm0

    lea     rdi, [hdr_state]
    call    print_cstr
    lea     rdi, [state_in]
    call    print_hex16
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [hdr_key]
    call    print_cstr
    lea     rdi, [key_in]
    call    print_hex16
    lea     rdi, [nl]
    call    print_cstr

    ; table version
    lea     rdi, [state_in]
    lea     rsi, [key_in]
    lea     rdx, [out_table]
    call    round_table

    lea     rdi, [hdr_table]
    call    print_cstr
    lea     rdi, [out_table]
    call    print_hex16
    lea     rdi, [nl]
    call    print_cstr

    ; aesni version
    lea     rdi, [state_in]
    lea     rsi, [key_in]
    lea     rdx, [out_aesni]
    call    round_aesni

    lea     rdi, [hdr_aesni]
    call    print_cstr
    lea     rdi, [out_aesni]
    call    print_hex16
    lea     rdi, [nl]
    call    print_cstr

    ; diff = table XOR aesni
    movdqu  xmm0, [out_table]
    movdqu  xmm1, [out_aesni]
    pxor    xmm0, xmm1
    movdqu  [xor_diff], xmm0

    lea     rdi, [hdr_diff]
    call    print_cstr
    lea     rdi, [xor_diff]
    call    print_hex16
    lea     rdi, [nl]
    call    print_cstr

    ; Test: must be all zero
    movdqu  xmm0, [xor_diff]
    pxor    xmm1, xmm1
    pcmpeqb xmm0, xmm1
    pmovmskb eax, xmm0
    cmp     eax, 0xFFFF
    je      .match
    lea     rdi, [hdr_mismatch]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.match:
    lea     rdi, [hdr_match]
    call    print_cstr

    ; --- Benchmark: 100_000 iterations each ---
    mov     r12, 100000
    lea     rdi, [lbl_iters]
    call    print_cstr
    mov     rdi, r12
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; table bench — use rbx (callee-saved) as the counter so the
    ; round routines, which clobber rcx, can't mess with it.
    push    rbx
    call    rdtsc_start
    mov     r13, rax
    mov     rbx, r12
.tloop:
    lea     rdi, [state_in]
    lea     rsi, [key_in]
    lea     rdx, [out_table]
    call    round_table
    dec     rbx
    jnz     .tloop
    call    rdtsc_end
    sub     rax, r13
    mov     r14, rax                  ; table total cycles
    pop     rbx

    lea     rdi, [lbl_table_cycles]
    call    print_cstr
    mov     rdi, r14
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; aesni bench — same rbx-counter trick.
    push    rbx
    call    rdtsc_start
    mov     r13, rax
    mov     rbx, r12
.aloop:
    lea     rdi, [state_in]
    lea     rsi, [key_in]
    lea     rdx, [out_aesni]
    call    round_aesni
    dec     rbx
    jnz     .aloop
    call    rdtsc_end
    sub     rax, r13
    mov     r15, rax                  ; aesni total cycles
    pop     rbx

    lea     rdi, [lbl_aesni_cycles]
    call    print_cstr
    mov     rdi, r15
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; Speedup
    lea     rdi, [lbl_speed]
    call    print_cstr
    mov     rax, r14
    imul    rax, 100
    xor     rdx, rdx
    div     r15
    call    print_ratio_x100

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; =====================================================================
;                    round_table(rdi=in, rsi=key, rdx=out)
;
; Manual AES round. Same byte order as AES-NI (column-major):
;   col 0 is bytes 0..3, col 1 is bytes 4..7, etc.
;
; r12 = output pointer (preserved across all helper calls).
; r13 = round key pointer.
; xmm scratch buffers in .bss (sb_buf, sr_buf) hold intermediate states.
; =====================================================================
round_table:
    push    rbx
    push    r12
    push    r13

    mov     r12, rdx                 ; out
    mov     r13, rsi                 ; key

    ; ---- 1) SubBytes into [sb_buf] ----
    lea     r8, [rel sbox]
    xor     ecx, ecx
.sb:
    movzx   eax, byte [rdi + rcx]
    movzx   eax, byte [r8 + rax]
    mov     [sb_buf + rcx], al
    inc     ecx
    cmp     ecx, 16
    jb      .sb

    ; ---- 2) ShiftRows: sr_buf[i] = sb_buf[shiftrows_perm[i]] ----
    lea     r8, [rel shiftrows_perm]
    xor     ecx, ecx
.sr:
    movzx   r9, byte [r8 + rcx]
    mov     al, [sb_buf + r9]
    mov     [sr_buf + rcx], al
    inc     ecx
    cmp     ecx, 16
    jb      .sr

    ; ---- 3) MixColumns + AddRoundKey, per column ----
    ; mix_one_column reads sr_buf and key directly from memory at the
    ; column offset, so we don't need a long register-passing convention
    ; (and don't risk xtime_byte clobbering an input reg, which an
    ; earlier draft did via edx).
    xor     ebx, ebx                  ; column 0..3
.col:
    cmp     ebx, 4
    jae     .done
    mov     edi, ebx
    shl     edi, 2                    ; byte offset of this column
    call    mix_one_column
    inc     ebx
    jmp     .col

.done:
    pop     r13
    pop     r12
    pop     rbx
    ret

; mix_one_column(edi = column byte offset, 0/4/8/12)
;   r12 = output pointer
;   r13 = round key pointer
;   reads sr_buf[edi..edi+3]
;   writes [r12 + edi .. r12 + edi + 3]
mix_one_column:
    push    rbp
    push    rbx
    sub     rsp, 16                   ; 4 bytes for 2a/2b/2c/2d + alignment

    ; Compute xtime of each of the 4 input bytes and stash on stack.
    movzx   eax, byte [sr_buf + rdi + 0]
    call    xtime_byte
    mov     [rsp + 0], al              ; 2a
    movzx   eax, byte [sr_buf + rdi + 1]
    call    xtime_byte
    mov     [rsp + 1], al              ; 2b
    movzx   eax, byte [sr_buf + rdi + 2]
    call    xtime_byte
    mov     [rsp + 2], al              ; 2c
    movzx   eax, byte [sr_buf + rdi + 3]
    call    xtime_byte
    mov     [rsp + 3], al              ; 2d

    ; Reload a/b/c/d (fresh from memory; cheap and avoids stale regs).
    movzx   r8d,  byte [sr_buf + rdi + 0]    ; a
    movzx   r9d,  byte [sr_buf + rdi + 1]    ; b
    movzx   r10d, byte [sr_buf + rdi + 2]    ; c
    movzx   r11d, byte [sr_buf + rdi + 3]    ; d

    ; o0 = 2a ^ 3b ^ c ^ d ^ k0
    movzx   eax, byte [rsp + 0]              ; 2a
    movzx   ebx, byte [rsp + 1]              ; 2b
    xor     eax, ebx                          ; 2a ^ 2b
    xor     eax, r9d                          ; ^ b -> 2a ^ 3b
    xor     eax, r10d                         ; ^ c
    xor     eax, r11d                         ; ^ d
    movzx   ebx, byte [r13 + rdi + 0]
    xor     eax, ebx                          ; ^ k0
    mov     [r12 + rdi + 0], al

    ; o1 = a ^ 2b ^ 3c ^ d ^ k1
    movzx   eax, byte [rsp + 1]              ; 2b
    movzx   ebx, byte [rsp + 2]              ; 2c
    xor     eax, ebx                          ; 2b ^ 2c
    xor     eax, r10d                         ; ^ c -> 2b ^ 3c
    xor     eax, r8d                          ; ^ a
    xor     eax, r11d                         ; ^ d
    movzx   ebx, byte [r13 + rdi + 1]
    xor     eax, ebx
    mov     [r12 + rdi + 1], al

    ; o2 = a ^ b ^ 2c ^ 3d ^ k2
    movzx   eax, byte [rsp + 2]              ; 2c
    movzx   ebx, byte [rsp + 3]              ; 2d
    xor     eax, ebx                          ; 2c ^ 2d
    xor     eax, r11d                         ; ^ d -> 2c ^ 3d
    xor     eax, r8d                          ; ^ a
    xor     eax, r9d                          ; ^ b
    movzx   ebx, byte [r13 + rdi + 2]
    xor     eax, ebx
    mov     [r12 + rdi + 2], al

    ; o3 = 3a ^ b ^ c ^ 2d ^ k3
    movzx   eax, byte [rsp + 0]              ; 2a
    movzx   ebx, byte [rsp + 3]              ; 2d
    xor     eax, r8d                          ; 2a ^ a = 3a
    xor     eax, r9d                          ; ^ b
    xor     eax, r10d                         ; ^ c
    xor     eax, ebx                          ; ^ 2d
    movzx   ebx, byte [r13 + rdi + 3]
    xor     eax, ebx
    mov     [r12 + rdi + 3], al

    add     rsp, 16
    pop     rbx
    pop     rbp
    ret

; xtime_byte(eax = x in low byte) -> eax = xtime(x) in low byte.
; Branchless: result = (x<<1) XOR (msb_of_x ? 0x1B : 0).
; Clobbers eax and edx — caller must not depend on edx surviving.
xtime_byte:
    mov     edx, eax
    and     edx, 0xFF
    add     dl, dl                    ; CF = old bit 7, DL = x<<1
    mov     al, 0
    adc     al, 0                     ; AL = old bit 7 (0 or 1)
    neg     al                        ; AL = 0 or -1 (0xFF)
    and     al, 0x1B                  ; AL = 0 or 0x1B
    xor     al, dl
    movzx   eax, al
    ret

; =====================================================================
;                    round_aesni(rdi=in, rsi=key, rdx=out)
; =====================================================================
round_aesni:
    movdqu  xmm0, [rdi]
    movdqu  xmm1, [rsi]
    aesenc  xmm0, xmm1
    movdqu  [rdx], xmm0
    ret

; =====================================================================
;                    Print helpers
; =====================================================================
print_hex16:
    sub     rsp, 48
    mov     rsi, rdi
    lea     r8, [rel hex_digits]
    lea     rdi, [rsp]
    xor     ecx, ecx
.next:
    movzx   eax, byte [rsi + rcx]
    mov     edx, eax
    shr     edx, 4
    movzx   edx, byte [r8 + rdx]
    mov     [rdi], dl
    inc     rdi
    and     eax, 0xF
    movzx   eax, byte [r8 + rax]
    mov     [rdi], al
    inc     rdi
    inc     ecx
    cmp     ecx, 16
    jb      .next
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    lea     rsi, [rsp]
    mov     edx, 32
    syscall
    add     rsp, 48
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

print_ratio_x100:
    push    rbx
    xor     rdx, rdx
    mov     r9d, 100
    div     r9d
    push    rdx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [fp_dot]
    call    print_cstr
    pop     rdx
    cmp     edx, 10
    jae     .two
    push    rdx
    sub     rsp, 16
    mov     byte [rsp], '0'
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 1
    syscall
    add     rsp, 16
    pop     rdx
.two:
    mov     rdi, rdx
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
    pop     rbx
    ret

rdtsc_start:
    push    rbx
    xor     eax, eax
    cpuid
    rdtsc
    shl     rdx, 32
    or      rax, rdx
    pop     rbx
    ret
rdtsc_end:
    rdtscp
    shl     rdx, 32
    or      rax, rdx
    push    rax
    push    rbx
    xor     eax, eax
    cpuid
    pop     rbx
    pop     rax
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
