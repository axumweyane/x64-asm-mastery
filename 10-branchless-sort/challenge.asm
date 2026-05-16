; challenge.asm — bsort_hard: a clearer Jcc-vs-CMOV shootout.
;
; The basic project's insertion sort showed that branchless code isn't
; automatically faster — the predictable inner loop of insertion sort
; rewards Jcc. This challenge sets up an *unpredictable* branch, the
; kind where CMOV reliably wins.
;
; Build:   nasm -f elf64 -g -F dwarf challenge.asm -o challenge.o
;          ld -no-pie challenge.o -o bsort_hard
; Run:     ./bsort_hard          # default N=1<<16, K=200
;          ./bsort_hard 1000000 50
;
; Benchmarks:
;   count_pos_branchy(buf, n):  for each element, JG to increment counter
;   count_pos_setcc(buf, n):    SETG + ADD (no branch at all)
;   count_pos_cmov(buf, n):     CMOVG to conditionally bump a temp counter
;
; On a uniformly random buffer, the JG branch is 50/50 → branch predictor
; misses constantly → branchy is materially slower than the branchless
; alternatives.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

%define DEFAULT_N (1 << 16)
%define DEFAULT_K 200
%define MAX_N (1 << 24)

section .bss
align 64
buf:        resq MAX_N
prng_state: resq 1

section .rodata
nl:         db 10, 0
hdr_line:   db "n=", 0
hdr_k:      db " iterations=", 0
hdr_pos:    db " positive=", 0
hdr_branchy:  db "branchy (JG)        total cycles: ", 0
hdr_setcc:    db "branchless (SETG)   total cycles: ", 0
hdr_cmov:     db "branchless (CMOV)   total cycles: ", 0
hdr_per:      db "  (per element cycles: ", 0
suf_close:    db ")", 10, 0
hdr_speed_setcc: db "branchy / setcc  ratio = ", 0
hdr_speed_cmov:  db "branchy / cmov   ratio = ", 0
fp_dot:       db ".", 0
err_size:     db "error: N exceeds MAX_N or bad arg", 10, 0
err_disagree: db "error: count routines disagree (bug!)", 10, 0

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
    call    parse_u64
    test    rdx, rdx
    jnz     .bad
    mov     r12, rax
    cmp     rcx, 3
    jl      .have
    pop     rdi
    call    parse_u64
    test    rdx, rdx
    jnz     .bad
    mov     r13, rax
.have:
    cmp     r12, MAX_N
    ja      .bad
    test    r12, r12
    jz      .bad

    ; PRNG seed
    rdtsc
    shl     rdx, 32
    or      rax, rdx
    mov     [prng_state], rax

    mov     rdi, r12
    call    fill_random

    lea     rdi, [hdr_line]
    call    print_cstr
    mov     rdi, r12
    call    print_uint
    lea     rdi, [hdr_k]
    call    print_cstr
    mov     rdi, r13
    call    print_uint

    ; Reference count via branchy. Used to verify other routines agree.
    mov     rdi, buf
    mov     rsi, r12
    call    count_pos_branchy
    mov     r14, rax                  ; r14 = reference count

    lea     rdi, [hdr_pos]
    call    print_cstr
    mov     rdi, r14
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; ----- bench branchy -----
    xor     rbx, rbx
    mov     rcx, r13
.b_loop:
    test    rcx, rcx
    jz      .b_done
    push    rbx
    push    rcx
    call    rdtsc_start
    push    rax
    mov     rdi, buf
    mov     rsi, r12
    call    count_pos_branchy
    pop     r10
    push    rax
    call    rdtsc_end
    sub     rax, r10
    pop     r11                     ; r11 = count
    cmp     r11, r14
    jne     .disagree
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .b_loop
.b_done:
    mov     r15, rbx                  ; r15 = branchy total

    call    print_total_branchy

    ; ----- bench setcc -----
    xor     rbx, rbx
    mov     rcx, r13
.s_loop:
    test    rcx, rcx
    jz      .s_done
    push    rbx
    push    rcx
    call    rdtsc_start
    push    rax
    mov     rdi, buf
    mov     rsi, r12
    call    count_pos_setcc
    pop     r10
    push    rax
    call    rdtsc_end
    sub     rax, r10
    pop     r11
    cmp     r11, r14
    jne     .disagree
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .s_loop
.s_done:
    push    r15
    push    rbx                       ; remember setcc total briefly
    lea     rdi, [hdr_setcc]
    call    print_cstr
    pop     rbx
    push    rbx                       ; rbx = setcc total
    mov     rdi, rbx
    call    print_uint
    lea     rdi, [hdr_per]
    call    print_cstr
    mov     rax, rbx
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r12
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx                       ; rbx = setcc total again
    pop     r15

    ; speedup setcc
    push    rbx
    push    r15
    lea     rdi, [hdr_speed_setcc]
    call    print_cstr
    pop     r15
    pop     rbx
    mov     rax, r15
    imul    rax, 100
    xor     rdx, rdx
    div     rbx                       ; (branchy * 100) / setcc
    call    print_ratio_x100

    ; ----- bench cmov -----
    xor     rbx, rbx
    mov     rcx, r13
.c_loop:
    test    rcx, rcx
    jz      .c_done
    push    rbx
    push    rcx
    call    rdtsc_start
    push    rax
    mov     rdi, buf
    mov     rsi, r12
    call    count_pos_cmov
    pop     r10
    push    rax
    call    rdtsc_end
    sub     rax, r10
    pop     r11
    cmp     r11, r14
    jne     .disagree
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .c_loop
.c_done:
    push    r15
    push    rbx
    lea     rdi, [hdr_cmov]
    call    print_cstr
    pop     rbx
    push    rbx
    mov     rdi, rbx
    call    print_uint
    lea     rdi, [hdr_per]
    call    print_cstr
    mov     rax, rbx
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r12
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     rbx
    pop     r15

    push    rbx
    push    r15
    lea     rdi, [hdr_speed_cmov]
    call    print_cstr
    pop     r15
    pop     rbx
    mov     rax, r15
    imul    rax, 100
    xor     rdx, rdx
    div     rbx
    call    print_ratio_x100

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.bad:
    lea     rdi, [err_size]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.disagree:
    lea     rdi, [err_disagree]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

print_total_branchy:
    push    r15
    lea     rdi, [hdr_branchy]
    call    print_cstr
    pop     r15
    push    r15
    mov     rdi, r15
    call    print_uint
    lea     rdi, [hdr_per]
    call    print_cstr
    mov     rax, r15
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r12
    div     rcx
    mov     rdi, rax
    call    print_uint
    lea     rdi, [suf_close]
    call    print_cstr
    pop     r15
    ret

; print_ratio_x100(rax = value*100) -> "X.YY\n"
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

; ---- count_pos_branchy(rdi=buf, rsi=n) -> rax = count of positives ---
count_pos_branchy:
    xor     rax, rax
    test    rsi, rsi
    jz      .ret
    xor     rcx, rcx
.loop:
    mov     rdx, [rdi + rcx*8]
    test    rdx, rdx
    jle     .skip                    ; <-- the branchy branch
    inc     rax
.skip:
    inc     rcx
    cmp     rcx, rsi
    jb      .loop
.ret:
    ret

; ---- count_pos_setcc(rdi=buf, rsi=n) -> rax = count -----------------
; SETG sets dl to 1 if last cmp was "greater than zero" (signed).
; Then ADD adds 0 or 1 unconditionally.
count_pos_setcc:
    xor     rax, rax
    test    rsi, rsi
    jz      .ret
    xor     rcx, rcx
.loop:
    mov     rdx, [rdi + rcx*8]
    test    rdx, rdx
    setg    dl
    movzx   edx, dl
    add     rax, rdx
    inc     rcx
    cmp     rcx, rsi
    jb      .loop
.ret:
    ret

; ---- count_pos_cmov(rdi=buf, rsi=n) -> rax = count ------------------
; Keep two counters in registers; CMOV picks the right one.
count_pos_cmov:
    xor     rax, rax
    xor     r8, r8
    mov     r9, 1
    test    rsi, rsi
    jz      .ret
    xor     rcx, rcx
.loop:
    mov     rdx, [rdi + rcx*8]
    test    rdx, rdx
    mov     r10, r8                   ; tentative bump = 0
    cmovg   r10, r9                   ; if positive, bump by 1
    add     rax, r10
    inc     rcx
    cmp     rcx, rsi
    jb      .loop
.ret:
    ret

; =====================================================================
;                         HELPERS
; =====================================================================
fill_random:
    mov     rcx, rdi
    lea     r9, [buf]
    mov     rax, [prng_state]
.next:
    test    rcx, rcx
    jz      .done
    mov     rdx, rax
    shl     rdx, 13
    xor     rax, rdx
    mov     rdx, rax
    shr     rdx, 7
    xor     rax, rdx
    mov     rdx, rax
    shl     rdx, 17
    xor     rax, rdx
    mov     [r9], rax
    add     r9, 8
    dec     rcx
    jmp     .next
.done:
    mov     [prng_state], rax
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

parse_u64:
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
