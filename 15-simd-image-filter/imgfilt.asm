; imgfilt.asm — grayscale a 32-bit BGRA pixel buffer three ways and
; benchmark them. Writes both the original and the grayscale result as
; 32-bit BMP files so you can eyeball the conversion.
;
; Build:   nasm -f elf64 -g -F dwarf imgfilt.asm -o imgfilt.o
;          ld -no-pie imgfilt.o -o imgfilt
; Run:     ./imgfilt              # 512x512, 100 iterations
;          ./imgfilt 1024 50
;          ls *.bmp                # input.bmp, output.bmp written
;
; Three implementations:
;
;   gs_scalar(buf, n_pixels)
;       For each pixel BGRA, compute gray = (B + 2*G + R) >> 2 and
;       overwrite the pixel with (gray, gray, gray, 0).
;
;   gs_sse(buf, n_pixels)
;       Same formula, 4 pixels per iteration:
;         PMADDUBSW lanes-of-8-words = pixel * [1 2 1 0 | 1 2 1 0 | ...]
;             -> 2 words per pixel: (B+2G), (R+0)
;         PHADDW    pair-sum         -> 1 word per pixel: B+2G+R
;         PSRLW 2                    -> divide by 4
;         PACKUSWB                   -> 4 gray bytes
;         PSHUFB with broadcast mask -> (gray, gray, gray, 0) x4
;
;   gs_avx2(buf, n_pixels)
;       Same as SSE but 8 pixels per iteration via VPMADDUBSW /
;       VPHADDW / VPSHUFB on 256-bit YMM registers.
;
; Limitations kept short for the lecture:
;   * n_pixels must be a multiple of the SIMD width for the SIMD paths
;     (4 for SSE, 8 for AVX). The benchmark caller picks N*N where N
;     is a multiple of 8, so this is fine.
;   * The "grayscale" formula (B + 2G + R) / 4 is approximate; real
;     luminance uses ~0.07 B + 0.72 G + 0.21 R but that needs a
;     PMULHRSW + add or a polynomial. The point here is the SIMD
;     mechanics.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_OPEN  2
%define SYS_CLOSE 3
%define SYS_EXIT  60
%define O_WRONLY  1
%define O_CREAT   0x40
%define O_TRUNC   0x200
%define OUT_FLAGS (O_WRONLY | O_CREAT | O_TRUNC)
%define MODE0644  0644o
%define STDOUT    1

%define DEFAULT_N 512
%define DEFAULT_K 100
%define MAX_PIXELS (4096 * 4096)

section .bss align=64
buf_orig:  resb (MAX_PIXELS * 4)
buf_work:  resb (MAX_PIXELS * 4)
bmp_hdr:   resb 54
prng_state: resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl: db 10, 0
space_ch: db " ", 0
fp_dot: db ".", 0

hdr_dim:        db "image: ", 0
hdr_x:          db "x", 0
hdr_k:          db ", iterations: ", 0
hdr_pix:        db ", pixels: ", 0
lbl_scalar:     db "scalar      cycles: ", 0
lbl_sse:        db "sse         cycles: ", 0
lbl_avx2:       db "avx2        cycles: ", 0
lbl_per:        db "  (per pixel: ", 0
suf_close:      db ")", 10, 0
lbl_speed_sse:  db "speedup scalar/sse  = ", 0
lbl_speed_avx2: db "speedup scalar/avx2 = ", 0

bmp_out:        db "wrote input.bmp and output.bmp", 10, 0
err_size:       db "error: bad N or K (too big?)", 10, 0
input_path:     db "input.bmp", 0
output_path:    db "output.bmp", 0

; PMADDUBSW coefficient vectors (16 bytes for SSE).
; Per 4-byte pixel [B G R A], we want (B*1 + G*2) and (R*1 + A*0).
; PMADDUBSW multiplies bytes pairwise then sums adjacent pairs, so the
; layout of the coefficient vector must match the pairing the
; instruction does internally.
align 16
coeffs_sse:
    db 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0

; PSHUFB control mask that broadcasts a gray byte across each pixel
; while zeroing alpha. After PACKUSWB the low 4 bytes of xmm hold
; gray0..gray3; we want xmm = [g0 g0 g0 0 | g1 g1 g1 0 | g2 g2 g2 0 |
; g3 g3 g3 0].
align 16
gray_bcast_sse:
    db 0, 0, 0, 0x80, 1, 1, 1, 0x80, 2, 2, 2, 0x80, 3, 3, 3, 0x80

; AVX2 versions — twice the size (32 bytes).
align 32
coeffs_avx2:
    db 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0
    db 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0, 1, 2, 1, 0

; VPSHUFB on AVX2 acts within each 128-bit lane, so each lane gets
; its own broadcast mask covering 4 gray bytes per lane.
align 32
gray_bcast_avx2:
    db 0, 0, 0, 0x80, 1, 1, 1, 0x80, 2, 2, 2, 0x80, 3, 3, 3, 0x80
    db 0, 0, 0, 0x80, 1, 1, 1, 0x80, 2, 2, 2, 0x80, 3, 3, 3, 0x80

section .text
global _start

_start:
    pop     rcx
    pop     rax
    mov     r12, DEFAULT_N           ; N (side length)
    mov     r13, DEFAULT_K           ; K iterations

    cmp     rcx, 2
    jl      .have
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad
    mov     r12, rax
    cmp     rcx, 3
    jl      .have
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad
    mov     r13, rax
.have:
    ; N must be > 0 and a multiple of 8
    test    r12, r12
    jz      .bad
    test    r12, 7
    jnz     .bad
    ; N*N pixels must fit
    mov     rax, r12
    imul    rax, r12
    cmp     rax, MAX_PIXELS
    ja      .bad
    mov     r14, rax                 ; r14 = total pixels (N*N)

    ; PRNG seed from RDTSC
    rdtsc
    shl     rdx, 32
    or      rax, rdx
    mov     [prng_state], rax

    ; Generate gradient input
    mov     rdi, r12
    call    gen_gradient

    ; Header: "image: NxN, iterations: K, pixels: P"
    lea     rdi, [hdr_dim]
    call    print_cstr
    mov     rdi, r12
    call    print_uint
    lea     rdi, [hdr_x]
    call    print_cstr
    mov     rdi, r12
    call    print_uint
    lea     rdi, [hdr_k]
    call    print_cstr
    mov     rdi, r13
    call    print_uint
    lea     rdi, [hdr_pix]
    call    print_cstr
    mov     rdi, r14
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; --- scalar bench ---
    xor     rbx, rbx
    mov     rcx, r13
.s_loop:
    test    rcx, rcx
    jz      .s_done
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    gs_scalar
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .s_loop
.s_done:
    mov     r15, rbx                  ; r15 = scalar total cycles

    call    print_scalar_line

    ; --- SSE bench ---
    xor     rbx, rbx
    mov     rcx, r13
.x_loop:
    test    rcx, rcx
    jz      .x_done
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    gs_sse
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .x_loop
.x_done:
    push    rbx                      ; rbx = sse total
    lea     rdi, [lbl_sse]
    call    print_cstr
    pop     rbx
    push    rbx
    mov     rdi, rbx
    call    print_uint
    lea     rdi, [lbl_per]
    call    print_cstr
    pop     rbx
    push    rbx
    mov     rax, rbx
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r14
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx
    mov     rbp, rbx                 ; rbp = sse total (callee-saved)

    ; --- AVX2 bench ---
    xor     rbx, rbx
    mov     rcx, r13
.a_loop:
    test    rcx, rcx
    jz      .a_done
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    gs_avx2
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .a_loop
.a_done:
    push    rbx
    lea     rdi, [lbl_avx2]
    call    print_cstr
    pop     rbx
    push    rbx
    mov     rdi, rbx
    call    print_uint
    lea     rdi, [lbl_per]
    call    print_cstr
    pop     rbx
    push    rbx
    mov     rax, rbx
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r14
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx
    mov     r13, rbx                 ; r13 = avx2 total

    ; --- speedups ---
    lea     rdi, [lbl_speed_sse]
    call    print_cstr
    mov     rax, r15
    imul    rax, 100
    xor     rdx, rdx
    div     rbp
    call    print_ratio_x100

    lea     rdi, [lbl_speed_avx2]
    call    print_cstr
    mov     rax, r15
    imul    rax, 100
    xor     rdx, rdx
    div     r13
    call    print_ratio_x100

    ; --- write BMPs ---
    mov     rdi, r12
    lea     rsi, [input_path]
    lea     rdx, [buf_orig]
    call    write_bmp

    ; Reset working buf, run scalar once more to populate, write it
    mov     rdi, r14
    call    reset_work
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    gs_scalar
    mov     rdi, r12
    lea     rsi, [output_path]
    lea     rdx, [buf_work]
    call    write_bmp

    lea     rdi, [bmp_out]
    call    print_cstr

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.bad:
    lea     rdi, [err_size]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

print_scalar_line:
    push    r15
    lea     rdi, [lbl_scalar]
    call    print_cstr
    pop     r15
    push    r15
    mov     rdi, r15
    call    print_uint
    lea     rdi, [lbl_per]
    call    print_cstr
    pop     r15
    push    r15
    mov     rax, r15
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r14
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     r15
    ret

; =====================================================================
;                   SCALAR GRAYSCALE
; =====================================================================
; gs_scalar(rdi=buf, rsi=n_pixels)
gs_scalar:
    xor     rcx, rcx
.loop:
    cmp     rcx, rsi
    jae     .done
    movzx   eax, byte [rdi + rcx*4]      ; B
    movzx   edx, byte [rdi + rcx*4 + 1]  ; G
    movzx   r8d, byte [rdi + rcx*4 + 2]  ; R
    shl     edx, 1                        ; 2*G
    add     eax, edx
    add     eax, r8d                      ; B + 2G + R
    shr     eax, 2                        ; divide by 4 (avg-ish)
    mov     [rdi + rcx*4 + 0], al
    mov     [rdi + rcx*4 + 1], al
    mov     [rdi + rcx*4 + 2], al
    mov     byte [rdi + rcx*4 + 3], 0     ; clear alpha
    inc     rcx
    jmp     .loop
.done:
    ret

; =====================================================================
;                   SSE GRAYSCALE (4 pixels per iter)
; =====================================================================
gs_sse:
    movdqa  xmm6, [coeffs_sse]
    movdqa  xmm7, [gray_bcast_sse]
    mov     rcx, rsi
    shr     rcx, 2                        ; rcx = chunks of 4 pixels
    test    rcx, rcx
    jz      .done
.loop:
    movdqu  xmm0, [rdi]                   ; 16 bytes: 4 BGRA pixels
    pmaddubsw xmm0, xmm6                  ; 8 words: (B+2G), R per pixel
    phaddw  xmm0, xmm0                    ; 4 words (lo) + 4 dups: per-pixel gray*1
    psrlw   xmm0, 2                        ; divide by 4
    packuswb xmm0, xmm0                   ; 4 gray bytes (in low half)
    pshufb  xmm0, xmm7                    ; broadcast to BGRA layout
    movdqu  [rdi], xmm0
    add     rdi, 16
    dec     rcx
    jnz     .loop
.done:
    ret

; =====================================================================
;                   AVX2 GRAYSCALE (8 pixels per iter)
; =====================================================================
gs_avx2:
    vmovdqa ymm6, [coeffs_avx2]
    vmovdqa ymm7, [gray_bcast_avx2]
    mov     rcx, rsi
    shr     rcx, 3                        ; chunks of 8 pixels
    test    rcx, rcx
    jz      .done
.loop:
    vmovdqu ymm0, [rdi]                   ; 32 bytes: 8 BGRA pixels
    vpmaddubsw ymm0, ymm0, ymm6           ; 16 words: (B+2G), R per pixel
    vphaddw ymm0, ymm0, ymm0              ; per 128-bit lane: 4 words sum + dups
    vpsrlw  ymm0, ymm0, 2                 ; divide by 4
    vpackuswb ymm0, ymm0, ymm0            ; 8 gray bytes (4 per lane, low half)
    vpshufb ymm0, ymm0, ymm7              ; broadcast (in each lane)
    vmovdqu [rdi], ymm0
    add     rdi, 32
    dec     rcx
    jnz     .loop
    vzeroupper                            ; clean transition out of AVX
.done:
    ret

; =====================================================================
;                       HELPERS
; =====================================================================

; Fill buf_orig with an x+y gradient.
gen_gradient:
    mov     rcx, rdi                     ; rcx = N
    xor     rdx, rdx                     ; row
.row:
    cmp     rdx, rcx
    jae     .done
    xor     r8, r8                       ; col
.col:
    cmp     r8, rcx
    jae     .row_done
    mov     rax, rdx
    imul    rax, rcx
    add     rax, r8
    shl     rax, 2                       ; byte offset
    mov     r9d, r8d
    add     r9d, edx                     ; r9 = col + row (gradient)
    and     r9d, 0xFF
    ; Pattern: B = col, G = row, R = (col+row) & 0xFF
    mov     [buf_orig + rax + 0], r8b
    mov     [buf_orig + rax + 1], dl
    mov     [buf_orig + rax + 2], r9b
    mov     byte [buf_orig + rax + 3], 0
    inc     r8
    jmp     .col
.row_done:
    inc     rdx
    jmp     .row
.done:
    ret

; Reset buf_work = buf_orig (rdi = n_pixels)
reset_work:
    mov     rcx, rdi
    shl     rcx, 2                       ; bytes
    lea     rsi, [buf_orig]
    lea     rdi, [buf_work]
    cld
    rep movsb
    ret

; write_bmp(rdi=N, rsi=path, rdx=pixel_data)
write_bmp:
    push    rbp
    mov     rbp, rsp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 8                        ; align

    mov     r12, rdi                      ; N
    mov     r13, rsi                      ; path
    mov     r14, rdx                      ; pixel data

    ; open
    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, OUT_FLAGS
    mov     edx, MODE0644
    syscall
    test    rax, rax
    js      .ret
    mov     r15d, eax                     ; fd

    ; Build BMP header (54 bytes)
    mov     word [bmp_hdr + 0], 0x4D42
    mov     rax, r12
    imul    rax, r12
    shl     rax, 2                        ; pixel bytes
    add     rax, 54
    mov     [bmp_hdr + 2], eax            ; bfSize
    mov     dword [bmp_hdr + 6], 0
    mov     dword [bmp_hdr + 10], 54
    mov     dword [bmp_hdr + 14], 40
    mov     [bmp_hdr + 18], r12d
    mov     [bmp_hdr + 22], r12d
    mov     word  [bmp_hdr + 26], 1
    mov     word  [bmp_hdr + 28], 32
    mov     dword [bmp_hdr + 30], 0
    mov     rax, r12
    imul    rax, r12
    shl     rax, 2
    mov     [bmp_hdr + 34], eax
    mov     dword [bmp_hdr + 38], 2835
    mov     dword [bmp_hdr + 42], 2835
    mov     dword [bmp_hdr + 46], 0
    mov     dword [bmp_hdr + 50], 0

    ; Write header
    mov     eax, SYS_WRITE
    mov     edi, r15d
    lea     rsi, [bmp_hdr]
    mov     edx, 54
    syscall

    ; Write pixel data
    mov     eax, SYS_WRITE
    mov     edi, r15d
    mov     rsi, r14
    mov     rdx, r12
    imul    rdx, r12
    shl     rdx, 2
    syscall

    ; close
    mov     eax, SYS_CLOSE
    mov     edi, r15d
    syscall
.ret:
    add     rsp, 8
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbx
    pop     rbp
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

parse_u32:
    xor     rax, rax
    xor     r8d, r8d
.next:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .err
    inc     r8d
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .next
.end:
    test    r8d, r8d
    jz      .err
    xor     rdx, rdx
    ret
.err:
    mov     rdx, 1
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

section .note.GNU-stack noalloc noexec nowrite progbits
