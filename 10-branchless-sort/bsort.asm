; bsort.asm — sort N int64 values two ways and benchmark with RDTSC.
;
; Build:   nasm -f elf64 -g -F dwarf bsort.asm -o bsort.o
;          ld -no-pie bsort.o -o bsort
; Run:     ./bsort         # default: 64 element runs, 1000 iterations
;          ./bsort 128 500 # custom N, iterations
;
; Two sort implementations:
;
;   sort_branchy(buf, n):
;     classic insertion sort. The inner "shift right" loop uses a
;     conditional branch — every comparison is a Jcc. Predictable on
;     sorted/reverse-sorted input, ugly on random.
;
;   sort_branchless(buf, n):
;     same algorithm shape, but each compare-and-shift step uses CMOVcc
;     instead of a branch. The branch predictor can't fail because there
;     IS no branch — at the cost of always doing the work.
;
; The shootout:
;   * Generate a random buffer (xorshift PRNG seeded with RDTSC).
;   * Measure cycles for K iterations of each, on the same data.
;   * Print the totals and the per-element cost.
;
; What this teaches:
;   * The CMOVcc family: same conditions as Jcc, but instead of jumping,
;     conditionally COPY the source if the condition is true.
;   * RDTSC for cycle-accurate measurement on x86. Caveats:
;     - The TSC is invariant on modern CPUs (it ticks at base clock,
;       not actual core clock), so it's good for *relative* measurements.
;     - We use RDTSCP to fence reordering on both ends, and CPUID
;       (a serializing instruction) before each measurement to flush
;       the OoO pipeline.

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

%define DEFAULT_N 64
%define DEFAULT_K 1000
%define MAX_N     1024

section .bss
align 64
buf_orig:  resq MAX_N                ; pristine random data
buf_work:  resq MAX_N                ; what each sort actually mutates
prng_state: resq 1

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0

hdr_line:    db "n=", 0
hdr_k:       db " iterations=", 0
hdr_branchy: db "branchy   total cycles: ", 0
hdr_branchless: db "branchless total cycles: ", 0
hdr_per:     db "  (per element: ", 0
hdr_speedup: db "speedup (branchy / branchless) = ", 0
err_too_big: db "error: N exceeds compile-time MAX_N", 10, 0
err_n:       db "error: bad numeric arg (N or K)", 10, 0
err_not_sorted: db "error: sort produced non-sorted output (bug!)", 10, 0
suffix_close: db ")", 10, 0
fp_dot:      db ".", 0

section .text
global _start

_start:
    pop     rcx                      ; argc
    pop     rax                      ; argv[0]

    mov     r12, DEFAULT_N           ; N
    mov     r13, DEFAULT_K           ; K (iterations)

    cmp     rcx, 2
    jl      .have_args
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_n
    mov     r12, rax

    cmp     rcx, 3
    jl      .have_args
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_n
    mov     r13, rax
.have_args:

    cmp     r12, MAX_N
    jbe     .ok_n
    lea     rdi, [err_too_big]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.ok_n:

    ; Seed PRNG with RDTSC's low 64 bits.
    rdtsc
    shl     rdx, 32
    or      rax, rdx
    mov     [prng_state], rax

    ; Generate buf_orig with N random int64s
    mov     rdi, r12
    call    fill_random

    ; Print "n=N iterations=K"
    lea     rdi, [hdr_line]
    call    print_cstr
    mov     rdi, r12
    call    print_uint
    lea     rdi, [hdr_k]
    call    print_cstr
    mov     rdi, r13
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    ; ----- branchy run + correctness check -----
    xor     rbx, rbx                 ; total cycles accumulator
    mov     rcx, r13                 ; iterations remaining
.b_loop:
    test    rcx, rcx
    jz      .b_done
    push    rbx
    push    rcx
    ; restore working buffer
    mov     rdi, r12
    call    reset_buf
    ; measure
    call    rdtsc_serialized_start
    push    rax
    mov     rdi, buf_work
    mov     rsi, r12
    call    sort_branchy
    pop     r10                      ; r10 = start cycles
    call    rdtsc_serialized_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .b_loop
.b_done:
    mov     r14, rbx                 ; r14 = branchy total
    ; Sanity check: ensure the most recent sort actually sorted buf_work.
    mov     rdi, r12
    call    assert_sorted

    lea     rdi, [hdr_branchy]
    call    print_cstr
    mov     rdi, r14
    call    print_uint
    lea     rdi, [hdr_per]
    call    print_cstr
    ; per-element = total / (K * N)
    mov     rax, r14
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r12
    test    rcx, rcx
    jz      .skip_branchy_per
    div     rcx
    mov     rdi, rax
    call    print_uint
.skip_branchy_per:
    lea     rdi, [suffix_close]
    call    print_cstr

    ; ----- branchless run -----
    xor     rbx, rbx
    mov     rcx, r13
.l_loop:
    test    rcx, rcx
    jz      .l_done
    push    rbx
    push    rcx
    mov     rdi, r12
    call    reset_buf
    call    rdtsc_serialized_start
    push    rax
    mov     rdi, buf_work
    mov     rsi, r12
    call    sort_branchless
    pop     r10
    call    rdtsc_serialized_end
    sub     rax, r10
    pop     rcx
    pop     rbx
    add     rbx, rax
    dec     rcx
    jmp     .l_loop
.l_done:
    mov     r15, rbx                 ; r15 = branchless total
    mov     rdi, r12
    call    assert_sorted

    lea     rdi, [hdr_branchless]
    call    print_cstr
    mov     rdi, r15
    call    print_uint
    lea     rdi, [hdr_per]
    call    print_cstr
    mov     rax, r15
    xor     rdx, rdx
    mov     rcx, r13
    imul    rcx, r12
    test    rcx, rcx
    jz      .skip_branchless_per
    div     rcx
    mov     rdi, rax
    call    print_uint
.skip_branchless_per:
    lea     rdi, [suffix_close]
    call    print_cstr

    ; ----- speedup (branchy / branchless, scaled by 100) -----
    ; We print the ratio as "<whole>.<two-digit-frac>" by saving the
    ; pieces in callee-saved registers (rbx, r12 here aren't free, so
    ; we use the stack) before calling print_uint, which clobbers rdx.
    lea     rdi, [hdr_speedup]
    call    print_cstr
    mov     rax, r14
    test    r15, r15
    jz      .skip_speed
    imul    rax, 100                  ; pre-scale: rax = branchy * 100
    xor     rdx, rdx
    div     r15                       ; rax = (branchy*100)/branchless

    xor     rdx, rdx
    mov     r9d, 100
    div     r9d                       ; eax = whole, edx = fractional*100
    push    rdx                       ; preserve fractional across calls

    mov     rdi, rax
    call    print_uint
    lea     rdi, [fp_dot]
    call    print_cstr

    pop     rdx                       ; reload fractional
    cmp     edx, 10
    jae     .frac_two_digit
    ; one-digit fraction -> pad with leading '0' so "0.05" not "0.5"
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
.frac_two_digit:
    mov     rdi, rdx
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
.skip_speed:

    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

.bad_n:
    lea     rdi, [err_n]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; assert_sorted(rdi=n) — exits with rc=3 if buf_work isn't ascending
assert_sorted:
    test    rdi, rdi
    jz      .ok
    lea     rsi, [buf_work]
    mov     rcx, 1
.loop:
    cmp     rcx, rdi
    jae     .ok
    mov     rax, [rsi + rcx*8 - 8]
    mov     rdx, [rsi + rcx*8]
    cmp     rax, rdx
    jg      .not_sorted
    inc     rcx
    jmp     .loop
.ok:
    ret
.not_sorted:
    lea     rdi, [err_not_sorted]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 3
    syscall

; =====================================================================
;                      SORT IMPLEMENTATIONS
; =====================================================================

; sort_branchy(rdi=ptr, rsi=n) — classic insertion sort with Jcc
sort_branchy:
    mov     rax, 1                   ; i = 1
.outer:
    cmp     rax, rsi
    jae     .done
    mov     rcx, [rdi + rax*8]       ; x = a[i]
    mov     rdx, rax                 ; j = i
.inner:
    test    rdx, rdx
    jz      .place
    mov     r8, [rdi + rdx*8 - 8]    ; a[j-1]
    cmp     r8, rcx
    jle     .place                   ; if a[j-1] <= x, stop
    mov     [rdi + rdx*8], r8        ; a[j] = a[j-1]
    dec     rdx
    jmp     .inner
.place:
    mov     [rdi + rdx*8], rcx       ; a[j] = x
    inc     rax
    jmp     .outer
.done:
    ret

; sort_branchless(rdi=ptr, rsi=n) — same algorithm, but each compare-and-
; shift uses CMOV instead of a branch.
;
; The inner loop always runs i iterations for element i (rather than
; stopping early), and at each step we conditionally move a[j-1] over
; a[j] and conditionally update x and the destination index. This trades
; some additional work for zero branch mispredicts.
sort_branchless:
    mov     rax, 1
.outer:
    cmp     rax, rsi
    jae     .done
    mov     rcx, [rdi + rax*8]       ; rcx = x (running smallest seen)
    mov     rdx, rax                 ; rdx = position where x lands so far
    mov     r9,  rax                 ; r9  = current scan index j = i
.inner:
    test    r9, r9
    jz      .place
    mov     r8,  [rdi + r9*8 - 8]    ; r8 = a[j-1]
    cmp     r8,  rcx                 ; (a[j-1] - x)
    ; If a[j-1] > x, we want to move a[j-1] into slot j and keep
    ; scanning. We always write back the "next" value at the current
    ; position (CMOVG picks a[j-1] if a[j-1] > x, else picks x itself
    ; — but writing x to a position that already holds x is a no-op
    ; that we still want to do unconditionally to keep the code
    ; branch-free).
    mov     r11, rcx                 ; tentative store = x
    cmovg   r11, r8                  ; if a[j-1] > x, store a[j-1]
    mov     [rdi + r9*8], r11

    ; If a[j-1] > x, the running "insertion point" should move down.
    ; Otherwise rdx already correctly points at the final slot.
    lea     r10, [r9 - 1]
    cmovg   rdx, r10
    dec     r9
    jmp     .inner
.place:
    mov     [rdi + rdx*8], rcx
    inc     rax
    jmp     .outer
.done:
    ret

; =====================================================================
;                         HELPERS
; =====================================================================

; fill_random(rdi=count) — fills buf_orig with `count` xorshift64 values
fill_random:
    mov     rcx, rdi
    lea     r9, [buf_orig]
    mov     rax, [prng_state]
.next:
    test    rcx, rcx
    jz      .done
    ; xorshift64*: x ^= x<<13; x ^= x>>7; x ^= x<<17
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

; reset_buf(rdi=count) — copy count qwords from buf_orig to buf_work
reset_buf:
    mov     rcx, rdi
    lea     rsi, [buf_orig]
    lea     rdi, [buf_work]
    cld
    rep movsq
    ret

; rdtsc_serialized_start -> rax = TSC value
rdtsc_serialized_start:
    push    rbx
    xor     eax, eax
    cpuid                            ; serialize before measurement
    rdtsc
    shl     rdx, 32
    or      rax, rdx
    pop     rbx
    ret

; rdtsc_serialized_end -> rax = TSC value (uses RDTSCP which fences too)
rdtsc_serialized_end:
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
