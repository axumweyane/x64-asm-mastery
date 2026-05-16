; stats.asm — read whitespace-separated integers from stdin, print
; count, sum, min, max, mean, median, variance, and stddev.
;
; Build:   nasm -f elf64 -g -F dwarf stats.asm -o stats.o
;          ld -no-pie stats.o -o stats
; Run:     echo "1 2 3 4 5 6 7 8 9 10" | ./stats
;          seq 1 1000 | ./stats
;
; Integers are int64. Decimal, possibly signed. Whitespace = anything
; that's not [0-9-].
;
; The interesting parts:
;   * SSE2 scalar floats: CVTSI2SD, MULSD, SUBSD, ADDSD, SQRTSD.
;   * Converting a double back to a printable fixed-point string by
;     scaling, truncating to int64, and splitting whole/fraction.
;   * In-place insertion sort over the int64 array to find the median
;     (reuses the technique from lecture 10).

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDIN     0
%define STDOUT    1

%define MAX_VALUES 100000
%define INBUF_SZ   (1 << 20)             ; 1 MiB stdin slurp

section .bss align=64
in_buf:    resb INBUF_SZ
values:    resq MAX_VALUES                ; parsed ints
count:     resq 1
mean_d:    resq 1                         ; xmm-stored doubles via memory
var_d:     resq 1
stddev_d:  resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0
minus_sign: db "-", 0
dot_str:    db ".", 0

lbl_count:    db "count    = ", 0
lbl_sum:      db "sum      = ", 0
lbl_min:      db "min      = ", 0
lbl_max:      db "max      = ", 0
lbl_mean:     db "mean     = ", 0
lbl_median:   db "median   = ", 0
lbl_variance: db "variance = ", 0
lbl_stddev:   db "stddev   = ", 0

err_no_data: db "error: no integers on stdin", 10, 0
err_oversz:  db "error: too many values (compile-time cap)", 10, 0

align 8
one_million: dq 1000000.0
zero_d:      dq 0.0
half_d:      dq 0.5

section .text
global _start

_start:
    ; Slurp all of stdin into in_buf
    xor     r12, r12                    ; r12 = total bytes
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

    ; Append a sentinel space so the final token is terminated.
    cmp     r12, INBUF_SZ
    jae     .no_room_for_sentinel
    mov     byte [in_buf + r12], ' '
    inc     r12
.no_room_for_sentinel:

    ; Parse tokens
    lea     r13, [in_buf]
    mov     r14, r13
    add     r14, r12                    ; r14 = end
    xor     r15, r15                    ; count
.parse_loop:
    cmp     r13, r14
    jae     .parse_done

    ; Skip whitespace (anything that isn't digit, '+', '-')
    mov     al, [r13]
    cmp     al, '-'
    je      .start_num
    cmp     al, '+'
    je      .start_num
    cmp     al, '0'
    jb      .skip
    cmp     al, '9'
    ja      .skip
    jmp     .start_num
.skip:
    inc     r13
    jmp     .parse_loop

.start_num:
    xor     rbx, rbx                    ; accumulator
    xor     r8d, r8d                    ; negate flag
    cmp     byte [r13], '-'
    jne     .check_plus
    inc     r13
    inc     r8d
    jmp     .digits
.check_plus:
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
    jmp     .parse_loop

.parse_done:
    test    r15, r15
    jz      .no_data
    mov     [count], r15

    ; ----- count -----
    lea     rdi, [lbl_count]
    call    print_cstr
    mov     rdi, r15
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; ----- sum + min + max -----
    xor     rbx, rbx                    ; sum
    mov     r9,  [values]               ; min
    mov     r10, [values]               ; max
    xor     rcx, rcx
.smm_loop:
    cmp     rcx, r15
    jae     .smm_done
    mov     rdx, [values + rcx*8]
    add     rbx, rdx
    cmp     rdx, r9
    jge     .not_smaller
    mov     r9, rdx
.not_smaller:
    cmp     rdx, r10
    jle     .not_bigger
    mov     r10, rdx
.not_bigger:
    inc     rcx
    jmp     .smm_loop
.smm_done:
    ; print sum
    lea     rdi, [lbl_sum]
    call    print_cstr
    mov     rdi, rbx
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    ; save sum in r11 (callee-saved... wait r11 is caller-saved; use stack)
    push    rbx                          ; save sum
    push    r9                           ; save min
    push    r10                          ; save max
    ; print min
    lea     rdi, [lbl_min]
    call    print_cstr
    mov     rdi, r9
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    ; print max
    lea     rdi, [lbl_max]
    call    print_cstr
    mov     rdi, r10
    call    print_int_signed
    lea     rdi, [nl]
    call    print_cstr
    pop     r10                          ; max
    pop     r9                           ; min
    pop     rbx                          ; sum

    ; ----- mean = sum / count, in double -----
    cvtsi2sd xmm0, rbx                  ; sum -> double
    cvtsi2sd xmm1, r15                  ; n -> double
    divsd   xmm0, xmm1
    movsd   [mean_d], xmm0

    lea     rdi, [lbl_mean]
    call    print_cstr
    movsd   xmm0, [mean_d]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    ; ----- median -----
    ; Sort the values array in place (simple insertion sort; same shape
    ; as lecture 10). For large inputs this is O(N^2), so the lecture
    ; caps N at 100k which is still tractable enough.
    mov     rdi, r15
    call    sort_in_place

    lea     rdi, [lbl_median]
    call    print_cstr
    mov     rax, r15
    test    rax, 1
    jz      .median_even
    ; odd: middle element directly
    shr     rax, 1
    mov     rdi, [values + rax*8]
    call    print_int_signed
    jmp     .median_done
.median_even:
    ; even: average of two middles, possibly non-integer
    shr     rax, 1
    mov     rdx, [values + rax*8]
    dec     rax
    mov     r8,  [values + rax*8]
    add     rdx, r8
    ; print as double = sum_of_two / 2.0
    cvtsi2sd xmm0, rdx
    mov     rdx, 2
    cvtsi2sd xmm1, rdx
    divsd   xmm0, xmm1
    call    print_double6
.median_done:
    lea     rdi, [nl]
    call    print_cstr

    ; ----- variance + stddev (two-pass, population variance) -----
    ; mean already in [mean_d]
    pxor    xmm2, xmm2                  ; accumulator (sum of squared deviations)
    xor     rcx, rcx
.var_loop:
    cmp     rcx, r15
    jae     .var_done
    mov     rdx, [values + rcx*8]
    cvtsi2sd xmm0, rdx
    subsd   xmm0, [mean_d]
    mulsd   xmm0, xmm0
    addsd   xmm2, xmm0
    inc     rcx
    jmp     .var_loop
.var_done:
    cvtsi2sd xmm1, r15
    divsd   xmm2, xmm1
    movsd   [var_d], xmm2

    lea     rdi, [lbl_variance]
    call    print_cstr
    movsd   xmm0, [var_d]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    ; stddev = sqrt(variance)
    sqrtsd  xmm0, [var_d]
    movsd   [stddev_d], xmm0
    lea     rdi, [lbl_stddev]
    call    print_cstr
    movsd   xmm0, [stddev_d]
    call    print_double6
    lea     rdi, [nl]
    call    print_cstr

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.oversize:
    lea     rdi, [err_oversz]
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
;                       SORT (in-place insertion)
; =====================================================================
; sort_in_place(rdi=n)
sort_in_place:
    mov     rsi, rdi                    ; rsi = n
    lea     rdi, [values]
    mov     rax, 1
.outer:
    cmp     rax, rsi
    jae     .done
    mov     rcx, [rdi + rax*8]
    mov     rdx, rax
.inner:
    test    rdx, rdx
    jz      .place
    mov     r8, [rdi + rdx*8 - 8]
    cmp     r8, rcx
    jle     .place
    mov     [rdi + rdx*8], r8
    dec     rdx
    jmp     .inner
.place:
    mov     [rdi + rdx*8], rcx
    inc     rax
    jmp     .outer
.done:
    ret

; =====================================================================
;                       PRINTING HELPERS
; =====================================================================

; print_double6(xmm0=value) — print "[-]W.FFFFFF\n" (6 fractional digits)
print_double6:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 16

    movsd   xmm1, [zero_d]
    ucomisd xmm0, xmm1
    jae     .non_neg
    ; print '-' and negate
    push    rdi
    lea     rdi, [minus_sign]
    call    print_cstr
    pop     rdi
    movsd   xmm1, [zero_d]
    subsd   xmm1, xmm0
    movsd   xmm0, xmm1
.non_neg:

    ; whole_int = floor(xmm0)  (since xmm0 >= 0)
    cvttsd2si rax, xmm0                 ; truncate towards zero
    push    rax                          ; save whole

    ; fractional part: (xmm0 - whole) * 1e6, round to nearest int
    cvtsi2sd xmm1, rax
    subsd   xmm0, xmm1
    mulsd   xmm0, [one_million]
    addsd   xmm0, [half_d]               ; round half-up
    cvttsd2si rcx, xmm0                  ; rcx = fractional * 1e6

    pop     rax                          ; restore whole
    ; if rounding bumped fractional to 1e6, carry into whole
    mov     rdx, 1000000
    cmp     rcx, rdx
    jb      .frac_ok
    sub     rcx, rdx
    inc     rax
.frac_ok:

    ; Print whole part
    push    rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [dot_str]
    call    print_cstr
    pop     rcx

    ; Print fractional part with leading zeros to 6 digits
    mov     rdi, rcx
    mov     rsi, 6
    call    print_uint_padded

    leave
    ret

; print_uint_padded(rdi=value, rsi=width) — left-pads with '0' to `width`
print_uint_padded:
    push    rbp
    mov     rbp, rsp
    sub     rsp, 32
    mov     rax, rdi
    lea     rdi, [rbp - 1]
    mov     byte [rdi], 0
    mov     ecx, 10
    xor     r8d, r8d                    ; digits emitted
.next:
    xor     edx, edx
    div     rcx
    add     dl, '0'
    dec     rdi
    mov     [rdi], dl
    inc     r8d
    test    rax, rax
    jnz     .next
    ; pad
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
