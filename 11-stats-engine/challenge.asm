; challenge.asm — stats_hard: single-pass online stats using Welford's
; algorithm, plus sample-vs-population variance, plus min/max/range,
; plus min->max threshold counts.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o stats_hard
;
; The naive two-pass algorithm in `stats.asm`:
;   1) sum everything, divide by N for the mean,
;   2) sum (x - mean)^2, divide by N for the population variance.
;
; Welford's recurrence is single-pass and more numerically stable:
;   n = 0; mean = 0; M2 = 0
;   for x in input:
;     n += 1
;     delta  = x - mean
;     mean  += delta / n
;     delta2 = x - mean
;     M2    += delta * delta2
;   variance_pop  = M2 / n
;   variance_samp = M2 / (n - 1)     (Bessel-corrected)
;
; The lesson: even on "easy" inputs the two algorithms agree to many
; decimal places; the win is in extreme inputs (huge numbers with tiny
; spread) where the naive version loses bits in `sum((x-mean)^2)`.

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDIN     0
%define STDOUT    1

%define MAX_VALUES 100000
%define INBUF_SZ (1 << 20)

; BSS alignment is set on the section, so we don't have to use the
; `alignb` directive between blocks. The 64-byte alignment fits a
; cache line; resq guarantees 8-byte alignment for each qword anyway.
section .bss align=64
in_buf:    resb INBUF_SZ
values:    resq MAX_VALUES
n_count:   resq 1
mean_d:    resq 1
M2_d:      resq 1
var_pop:   resq 1
var_samp:  resq 1
sd_pop:    resq 1
sd_samp:   resq 1

section .rodata
nl:         db 10, 0
minus_sign: db "-", 0
dot_str:    db ".", 0

lbl_n:        db "n            = ", 0
lbl_mean:     db "mean         = ", 0
lbl_var_pop:  db "variance (population, /n)     = ", 0
lbl_var_samp: db "variance (sample,     /(n-1)) = ", 0
lbl_sd_pop:   db "stddev (population)           = ", 0
lbl_sd_samp:  db "stddev (sample)               = ", 0
lbl_min:      db "min          = ", 0
lbl_max:      db "max          = ", 0
lbl_range:    db "range        = ", 0

err_no_data:  db "error: no integers on stdin", 10, 0
err_oversize: db "error: too many values", 10, 0
err_singleton: db "  (sample variance undefined for n=1)", 10, 0

align 8
one_million:  dq 1000000.0
zero_d:       dq 0.0
half_d:       dq 0.5

section .text
global _start

_start:
    xor     r12, r12
.read_more:
    mov     eax, SYS_READ
    mov     edi, STDIN
    lea     rsi, [in_buf]
    add     rsi, r12
    mov     rdx, INBUF_SZ
    sub     rdx, r12
    test    rdx, rdx
    jz      .read_done
    syscall
    test    rax, rax
    jle     .read_done
    add     r12, rax
    jmp     .read_more
.read_done:
    test    r12, r12
    jz      .no_data
    cmp     r12, INBUF_SZ
    jae     .no_sentinel
    mov     byte [in_buf + r12], ' '
    inc     r12
.no_sentinel:

    ; Parse
    lea     r13, [in_buf]
    mov     r14, r13
    add     r14, r12
    xor     r15, r15
.parse:
    cmp     r13, r14
    jae     .parsed
    mov     al, [r13]
    cmp     al, '-'
    je      .num
    cmp     al, '+'
    je      .num
    cmp     al, '0'
    jb      .skip
    cmp     al, '9'
    ja      .skip
    jmp     .num
.skip:
    inc     r13
    jmp     .parse
.num:
    xor     rbx, rbx
    xor     r8d, r8d
    cmp     byte [r13], '-'
    jne     .check_p
    inc     r13
    inc     r8d
    jmp     .digits
.check_p:
    cmp     byte [r13], '+'
    jne     .digits
    inc     r13
.digits:
    mov     al, [r13]
    cmp     al, '0'
    jb      .end_num
    cmp     al, '9'
    ja      .end_num
    sub     eax, '0'
    movzx   eax, al
    imul    rbx, rbx, 10
    add     rbx, rax
    inc     r13
    jmp     .digits
.end_num:
    test    r8d, r8d
    jz      .store
    neg     rbx
.store:
    cmp     r15, MAX_VALUES
    jae     .oversize
    mov     [values + r15*8], rbx
    inc     r15
    jmp     .parse

.parsed:
    test    r15, r15
    jz      .no_data
    mov     [n_count], r15

    ; ---- Welford pass ---------------------------------------------
    ; xmm0 = mean, xmm1 = M2, rcx = i (1-based)
    pxor    xmm0, xmm0                 ; mean = 0
    pxor    xmm1, xmm1                 ; M2 = 0
    xor     rcx, rcx
.welford:
    cmp     rcx, r15
    jae     .welford_done
    inc     rcx
    mov     rdx, [values + rcx*8 - 8]
    cvtsi2sd xmm2, rdx                 ; xmm2 = x as double
    movapd  xmm3, xmm2
    subsd   xmm3, xmm0                 ; delta = x - mean
    ; mean += delta / n
    cvtsi2sd xmm4, rcx                 ; xmm4 = n
    movapd  xmm5, xmm3
    divsd   xmm5, xmm4
    addsd   xmm0, xmm5                 ; mean updated
    ; delta2 = x - mean
    movapd  xmm6, xmm2
    subsd   xmm6, xmm0
    ; M2 += delta * delta2
    mulsd   xmm3, xmm6
    addsd   xmm1, xmm3
    jmp     .welford
.welford_done:
    movsd   [mean_d], xmm0
    movsd   [M2_d], xmm1

    ; variance pop = M2 / n
    cvtsi2sd xmm4, r15
    movsd   xmm0, [M2_d]
    divsd   xmm0, xmm4
    movsd   [var_pop], xmm0
    sqrtsd  xmm0, xmm0
    movsd   [sd_pop], xmm0

    ; variance samp = M2 / (n - 1), if n >= 2
    cmp     r15, 1
    jbe     .skip_samp
    mov     rax, r15
    dec     rax
    cvtsi2sd xmm4, rax
    movsd   xmm0, [M2_d]
    divsd   xmm0, xmm4
    movsd   [var_samp], xmm0
    sqrtsd  xmm0, xmm0
    movsd   [sd_samp], xmm0
.skip_samp:

    ; ---- min / max -----------------------------------------------
    mov     rbx, [values]               ; min
    mov     r9,  [values]               ; max
    xor     rcx, rcx
.mm_loop:
    cmp     rcx, r15
    jae     .mm_done
    mov     rdx, [values + rcx*8]
    cmp     rdx, rbx
    jge     .mm_not_smaller
    mov     rbx, rdx
.mm_not_smaller:
    cmp     rdx, r9
    jle     .mm_not_bigger
    mov     r9, rdx
.mm_not_bigger:
    inc     rcx
    jmp     .mm_loop
.mm_done:

    ; ---- print everything ----------------------------------------
    lea     rdi, [lbl_n]
    call    print_cstr
    mov     rdi, r15
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_min]
    call    print_cstr
    mov     rdi, rbx
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_max]
    call    print_cstr
    mov     rdi, r9
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_range]
    call    print_cstr
    mov     rdi, r9
    sub     rdi, rbx
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_mean]
    call    print_cstr
    movsd   xmm0, [mean_d]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_var_pop]
    call    print_cstr
    movsd   xmm0, [var_pop]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_var_samp]
    call    print_cstr
    cmp     qword [n_count], 1
    jbe     .singleton
    movsd   xmm0, [var_samp]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr
    jmp     .after_samp_var
.singleton:
    lea     rdi, [err_singleton]
    call    print_cstr
.after_samp_var:

    lea     rdi, [lbl_sd_pop]
    call    print_cstr
    movsd   xmm0, [sd_pop]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_sd_samp]
    call    print_cstr
    cmp     qword [n_count], 1
    jbe     .singleton2
    movsd   xmm0, [sd_samp]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr
    jmp     .end
.singleton2:
    lea     rdi, [err_singleton]
    call    print_cstr

.end:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.oversize:
    lea     rdi, [err_oversize]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.no_data:
    lea     rdi, [err_no_data]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; =====================================================================
;                       PRINTING HELPERS (same as basic)
; =====================================================================
print_double6:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 16
    movsd   xmm1, [zero_d]
    ucomisd xmm0, xmm1
    jae     .non_neg
    push    rdi
    lea     rdi, [minus_sign]
    call    print_cstr
    pop     rdi
    movsd   xmm1, [zero_d]
    subsd   xmm1, xmm0
    movsd   xmm0, xmm1
.non_neg:
    cvttsd2si rax, xmm0
    push    rax
    cvtsi2sd xmm1, rax
    subsd   xmm0, xmm1
    mulsd   xmm0, [one_million]
    addsd   xmm0, [half_d]
    cvttsd2si rcx, xmm0
    pop     rax
    mov     rdx, 1000000
    cmp     rcx, rdx
    jb      .frac_ok
    sub     rcx, rdx
    inc     rax
.frac_ok:
    push    rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [dot_str]
    call    print_cstr
    pop     rcx
    mov     rdi, rcx
    mov     rsi, 6
    call    print_uint_padded
    leave
    ret

print_uint_padded:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32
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
    mov     byte [rdi], '0'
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

print_int_signed:
    mov     rax, rdi
    test    rax, rax
    jns     .pos
    push    rax
    lea     rdi, [minus_sign]
    call    print_cstr
    pop     rax
    neg     rax
    mov     rdi, rax
.pos:
    jmp     print_uint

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
