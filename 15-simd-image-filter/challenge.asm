; challenge.asm — imgfilt_hard: a saturating brightness-boost filter.
; For each channel byte, new = min(255, byte + byte) — i.e. multiply by
; 2 with hard clipping. Three implementations, benchmarked.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o imgfilt_hard
; Run:     ./imgfilt_hard            # default 512x512, 100 iterations
;          ./imgfilt_hard 1024 50
;
; What this teaches:
;   * The SSE/AVX *saturating* arithmetic instructions: PADDUSB
;     (Packed Add Unsigned with Saturation, Byte). 16 (or 32) byte
;     adds in a single instruction, each clamped to 255.
;   * Why saturation matters: a "brighten by 2x" filter on a normal
;     byte add would wrap (255 + 100 = 99 mod 256), giving black
;     speckle artifacts. With saturation it pegs at 255 — looks like
;     overexposure, which is the right thing.
;   * Lower instruction count than the grayscale shootout — one
;     SSE/AVX op per chunk versus a multi-step PMADDUBSW pipeline.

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

section .rodata
nl:         db 10, 0
fp_dot:     db ".", 0

hdr_dim:    db "image: ", 0
hdr_x:      db "x", 0
hdr_k:      db ", iterations: ", 0
hdr_pix:    db ", pixels: ", 0
lbl_s:      db "scalar  cycles: ", 0
lbl_x:      db "sse     cycles: ", 0
lbl_a:      db "avx2    cycles: ", 0
lbl_per:    db "  (per byte: ", 0
suf_close:  db ")", 10, 0
lbl_speed_sse:  db "speedup scalar/sse  = ", 0
lbl_speed_avx2: db "speedup scalar/avx2 = ", 0
bmp_msg:    db "wrote brighten_input.bmp and brighten_output.bmp", 10, 0
err_bad:    db "error: bad N (must be > 0, multiple of 8, NxN <= 4096^2)", 10, 0

in_path:    db "brighten_input.bmp", 0
out_path:   db "brighten_output.bmp", 0

section .text
global _start

_start:
    pop     rcx
    pop     rax
    mov     r12, DEFAULT_N
    mov     r13, DEFAULT_K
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
    test    r12, r12
    jz      .bad
    test    r12, 7
    jnz     .bad
    mov     rax, r12
    imul    rax, r12
    cmp     rax, MAX_PIXELS
    ja      .bad
    mov     r14, rax                  ; total pixels

    mov     rdi, r12
    call    gen_gradient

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

    ; --- scalar ---
    xor     rbx, rbx
    mov     rcx, r13
.sloop:
    test    rcx, rcx
    jz      .sdone
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    bright_scalar
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .sloop
.sdone:
    mov     r15, rbx                  ; scalar total

    call    print_line_scalar

    ; --- sse ---
    xor     rbx, rbx
    mov     rcx, r13
.xloop:
    test    rcx, rcx
    jz      .xdone
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    bright_sse
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .xloop
.xdone:
    push    rbx
    lea     rdi, [lbl_x]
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
    shl     rcx, 2                    ; total bytes = pixels * 4
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx
    mov     rbp, rbx                  ; sse total

    ; --- avx2 ---
    xor     rbx, rbx
    mov     rcx, r13
.aloop:
    test    rcx, rcx
    jz      .adone
    push    rbx
    push    rcx
    mov     rdi, r14
    call    reset_work
    call    rdtsc_start
    push    rax
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    bright_avx2
    pop     r10
    call    rdtsc_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .aloop
.adone:
    push    rbx
    lea     rdi, [lbl_a]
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
    shl     rcx, 2
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx
    mov     r13, rbx                  ; avx2 total

    ; speedups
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

    ; Write BMPs (input + once-brightened output)
    mov     rdi, r12
    lea     rsi, [in_path]
    lea     rdx, [buf_orig]
    call    write_bmp

    mov     rdi, r14
    call    reset_work
    lea     rdi, [buf_work]
    mov     rsi, r14
    call    bright_scalar
    mov     rdi, r12
    lea     rsi, [out_path]
    lea     rdx, [buf_work]
    call    write_bmp

    lea     rdi, [bmp_msg]
    call    print_cstr

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.bad:
    lea     rdi, [err_bad]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

print_line_scalar:
    push    r15
    lea     rdi, [lbl_s]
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
    shl     rcx, 2
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     r15
    ret

; =====================================================================
;                      THREE BRIGHTEN IMPLEMENTATIONS
; =====================================================================

; bright_scalar(rdi=buf, rsi=n_pixels) — saturating x2 per byte
bright_scalar:
    mov     rcx, rsi
    shl     rcx, 2                    ; total bytes
    xor     r8, r8
.loop:
    cmp     r8, rcx
    jae     .done
    movzx   eax, byte [rdi + r8]
    shl     eax, 1
    cmp     eax, 255
    jbe     .ok
    mov     eax, 255
.ok:
    mov     [rdi + r8], al
    inc     r8
    jmp     .loop
.done:
    ret

; bright_sse(rdi=buf, rsi=n_pixels) — PADDUSB 16 bytes/iter
bright_sse:
    mov     rcx, rsi
    shl     rcx, 2                    ; total bytes
    shr     rcx, 4                    ; chunks of 16 bytes
    test    rcx, rcx
    jz      .done
.loop:
    movdqu  xmm0, [rdi]
    paddusb xmm0, xmm0                ; saturating x2
    movdqu  [rdi], xmm0
    add     rdi, 16
    dec     rcx
    jnz     .loop
.done:
    ret

; bright_avx2(rdi=buf, rsi=n_pixels) — VPADDUSB 32 bytes/iter
bright_avx2:
    mov     rcx, rsi
    shl     rcx, 2
    shr     rcx, 5                    ; chunks of 32 bytes
    test    rcx, rcx
    jz      .done
.loop:
    vmovdqu ymm0, [rdi]
    vpaddusb ymm0, ymm0, ymm0
    vmovdqu [rdi], ymm0
    add     rdi, 32
    dec     rcx
    jnz     .loop
    vzeroupper
.done:
    ret

; =====================================================================
;                          HELPERS
; =====================================================================
gen_gradient:
    mov     rcx, rdi
    xor     rdx, rdx
.row:
    cmp     rdx, rcx
    jae     .done
    xor     r8, r8
.col:
    cmp     r8, rcx
    jae     .row_done
    mov     rax, rdx
    imul    rax, rcx
    add     rax, r8
    shl     rax, 2
    ; B = col/2, G = row/2, R = (col+row)/2 mod 256
    mov     r9, r8
    shr     r9, 1
    mov     [buf_orig + rax + 0], r9b
    mov     r9, rdx
    shr     r9, 1
    mov     [buf_orig + rax + 1], r9b
    mov     r9, r8
    add     r9, rdx
    shr     r9, 1
    and     r9d, 0xFF
    mov     [buf_orig + rax + 2], r9b
    mov     byte [buf_orig + rax + 3], 0
    inc     r8
    jmp     .col
.row_done:
    inc     rdx
    jmp     .row
.done:
    ret

reset_work:
    mov     rcx, rdi
    shl     rcx, 2
    lea     rsi, [buf_orig]
    lea     rdi, [buf_work]
    cld
    rep movsb
    ret

write_bmp:
    push    rbp
    mov     rbp, rsp
    push    rbx
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 8

    mov     r12, rdi
    mov     r13, rsi
    mov     r14, rdx

    mov     eax, SYS_OPEN
    mov     rdi, r13
    mov     esi, OUT_FLAGS
    mov     edx, MODE0644
    syscall
    test    rax, rax
    js      .ret
    mov     r15d, eax

    mov     word [bmp_hdr + 0], 0x4D42
    mov     rax, r12
    imul    rax, r12
    shl     rax, 2
    add     rax, 54
    mov     [bmp_hdr + 2], eax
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

    mov     eax, SYS_WRITE
    mov     edi, r15d
    lea     rsi, [bmp_hdr]
    mov     edx, 54
    syscall

    mov     eax, SYS_WRITE
    mov     edi, r15d
    mov     rsi, r14
    mov     rdx, r12
    imul    rdx, r12
    shl     rdx, 2
    syscall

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
