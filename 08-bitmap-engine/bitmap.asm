; bitmap.asm — a 1-bit-per-bit bitmap with a CLI front end.
;
; Build:   nasm -f elf64 -g -F dwarf bitmap.asm -o bitmap.o
;          ld -no-pie bitmap.o -o bitmap
;
; The bitmap is fixed-size at BITS bits, stored as 64-bit words in
; bits_buf. We expose a tiny verbed CLI:
;
;   ./bitmap set N           set bit N to 1
;   ./bitmap clear N         set bit N to 0
;   ./bitmap toggle N        flip bit N
;   ./bitmap test N          print "1" or "0"
;   ./bitmap count           print POPCNT of the bitmap
;   ./bitmap ffs             print index of lowest set bit (or "-1")
;   ./bitmap setrange A B    set bits [A..B] inclusive
;   ./bitmap demo            run a built-in sequence of operations
;
; Single-process: setN/clearN/etc. just update an in-memory bitmap that
; resets between invocations. The `demo` verb glues everything together
; in one run so you can see the full lifecycle.
;
; What this teaches:
;   * Bitmap addressing: word = bit / 64, mask = 1 << (bit % 64).
;   * `BTS`, `BTR`, `BTC`, `BT` — the "bit test" family of instructions
;     that read/write a single bit and report its old value in CF.
;   * `POPCNT` — count set bits in a register.
;   * `TZCNT` (or `BSF`) — find the lowest set bit.
;   * The difference between POPCNT/TZCNT (BMI / BMI1 extensions) and
;     the legacy BSF/BSR (no count when input is 0).

bits 64
default rel

%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1

%define BITS 256                  ; bitmap size in bits
%define WORDS (BITS / 64)

section .bss
align 64
bits_buf: resq WORDS

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0

usage_msg:
    db "verbs: set N | clear N | toggle N | test N | count | ffs |", 10
    db "       setrange A B | demo", 10, 0
err_arg:    db "error: bad numeric argument", 10, 0
err_verb:   db "error: unknown verb", 10, 0
err_range:  db "error: bit index out of range", 10, 0

verb_set:      db "set",      0
verb_clear:    db "clear",    0
verb_toggle:   db "toggle",   0
verb_test:     db "test",     0
verb_count:    db "count",    0
verb_ffs:      db "ffs",      0
verb_setrange: db "setrange", 0
verb_demo:     db "demo",     0

bit_one:  db "1", 10, 0
bit_zero: db "0", 10, 0
neg_one:  db "-1", 10, 0

demo_hdr_initial: db "initial:  ", 0
demo_hdr_after5:  db "after set 5, 17, 200:  ", 0
demo_hdr_count:   db "popcount: ", 0
demo_hdr_ffs:     db "ffs:      ", 0
demo_hdr_range:   db "after setrange 64..72:  ", 0
demo_hdr_count2:  db "popcount: ", 0

section .text
global _start

_start:
    pop     r12                      ; argc
    pop     rax                      ; argv[0]
    cmp     r12, 2
    jl      .usage

    pop     r13                      ; argv[1] = verb
    dec     r12                      ; account for verb in remaining count

    ; Dispatch on verb
    mov     rdi, r13
    lea     rsi, [verb_set]
    call    streq
    test    rax, rax
    jnz     .do_set

    mov     rdi, r13
    lea     rsi, [verb_clear]
    call    streq
    test    rax, rax
    jnz     .do_clear

    mov     rdi, r13
    lea     rsi, [verb_toggle]
    call    streq
    test    rax, rax
    jnz     .do_toggle

    mov     rdi, r13
    lea     rsi, [verb_test]
    call    streq
    test    rax, rax
    jnz     .do_test

    mov     rdi, r13
    lea     rsi, [verb_count]
    call    streq
    test    rax, rax
    jnz     .do_count

    mov     rdi, r13
    lea     rsi, [verb_ffs]
    call    streq
    test    rax, rax
    jnz     .do_ffs

    mov     rdi, r13
    lea     rsi, [verb_setrange]
    call    streq
    test    rax, rax
    jnz     .do_setrange

    mov     rdi, r13
    lea     rsi, [verb_demo]
    call    streq
    test    rax, rax
    jnz     .do_demo

    jmp     .bad_verb

; ---- verbs that take one bit index -----------------------------------
.do_set:
    cmp     r12, 1
    jl      .usage
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    mov     edi, eax
    call    bm_set
    jmp     .ok_silent

.do_clear:
    cmp     r12, 1
    jl      .usage
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    mov     edi, eax
    call    bm_clear
    jmp     .ok_silent

.do_toggle:
    cmp     r12, 1
    jl      .usage
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    mov     edi, eax
    call    bm_toggle
    jmp     .ok_silent

.do_test:
    cmp     r12, 1
    jl      .usage
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    mov     edi, eax
    call    bm_test
    test    eax, eax
    jz      .test_zero
    lea     rdi, [bit_one]
    call    print_cstr
    jmp     .ok_silent
.test_zero:
    lea     rdi, [bit_zero]
    call    print_cstr
    jmp     .ok_silent

; ---- verbs with no arg -----------------------------------------------
.do_count:
    call    bm_popcount
    mov     rdi, rax
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
    jmp     .ok_silent

.do_ffs:
    call    bm_ffs
    cmp     rax, -1
    je      .ffs_none
    mov     rdi, rax
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
    jmp     .ok_silent
.ffs_none:
    lea     rdi, [neg_one]
    call    print_cstr
    jmp     .ok_silent

; ---- setrange A B ----------------------------------------------------
.do_setrange:
    cmp     r12, 2
    jl      .usage
    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    mov     ebx, eax                 ; ebx = A

    pop     rdi
    call    parse_u32
    test    rdx, rdx
    jnz     .bad_arg
    cmp     rax, BITS
    jae     .bad_range
    cmp     eax, ebx
    jl      .bad_range
    mov     edi, ebx
    mov     esi, eax
    call    bm_setrange
    jmp     .ok_silent

; ---- demo -----------------------------------------------------------
.do_demo:
    lea     rdi, [demo_hdr_initial]
    call    print_cstr
    call    print_bitmap_hex

    mov     edi, 5
    call    bm_set
    mov     edi, 17
    call    bm_set
    mov     edi, 200
    call    bm_set
    lea     rdi, [demo_hdr_after5]
    call    print_cstr
    call    print_bitmap_hex

    lea     rdi, [demo_hdr_count]
    call    print_cstr
    call    bm_popcount
    mov     rdi, rax
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [demo_hdr_ffs]
    call    print_cstr
    call    bm_ffs
    mov     rdi, rax
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr

    mov     edi, 64
    mov     esi, 72
    call    bm_setrange
    lea     rdi, [demo_hdr_range]
    call    print_cstr
    call    print_bitmap_hex

    lea     rdi, [demo_hdr_count2]
    call    print_cstr
    call    bm_popcount
    mov     rdi, rax
    call    print_uint
    lea     rdi, [nl]
    call    print_cstr
    jmp     .ok_silent

.ok_silent:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall
.usage:
    lea     rdi, [usage_msg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 1
    syscall
.bad_verb:
    lea     rdi, [err_verb]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.bad_arg:
    lea     rdi, [err_arg]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall
.bad_range:
    lea     rdi, [err_range]
    call    print_cstr
    mov     eax, SYS_EXIT
    mov     edi, 2
    syscall

; =====================================================================
;                    BITMAP CORE OPERATIONS
; =====================================================================

; bm_set(edi=bit) — set bit edi to 1
bm_set:
    bts     qword [bits_buf], rdi
    ret

; bm_clear(edi=bit)
bm_clear:
    btr     qword [bits_buf], rdi
    ret

; bm_toggle(edi=bit)
bm_toggle:
    btc     qword [bits_buf], rdi
    ret

; bm_test(edi=bit) -> eax (0 or 1)
bm_test:
    bt      qword [bits_buf], rdi
    setc    al
    movzx   eax, al
    ret

; bm_popcount() -> rax (number of 1 bits across all words)
bm_popcount:
    xor     rax, rax
    mov     ecx, WORDS
    lea     rsi, [bits_buf]
.next:
    popcnt  rdx, [rsi]
    add     rax, rdx
    add     rsi, 8
    dec     ecx
    jnz     .next
    ret

; bm_ffs() -> rax (index of lowest set bit, or -1 if none)
bm_ffs:
    mov     ecx, WORDS
    lea     rsi, [bits_buf]
    xor     r8d, r8d                 ; r8d = current word index
.next:
    mov     rax, [rsi]
    test    rax, rax
    jnz     .found
    add     rsi, 8
    inc     r8d
    dec     ecx
    jnz     .next
    mov     rax, -1
    ret
.found:
    tzcnt   rax, rax                 ; rax = index of lowest set bit within word
    mov     edx, r8d
    shl     rdx, 6                   ; r8d * 64
    add     rax, rdx
    ret

; bm_setrange(edi=A, esi=B) — set bits [A..B] inclusive.
; Naive byte-by-byte loop; lecture is about correctness, not speed.
bm_setrange:
    mov     ecx, edi
.loop:
    cmp     ecx, esi
    ja      .done
    push    rdi
    push    rsi
    mov     edi, ecx
    call    bm_set
    pop     rsi
    pop     rdi
    inc     ecx
    jmp     .loop
.done:
    ret

; =====================================================================
;                          HELPERS
; =====================================================================

; streq(rdi, rsi) -> rax (1 if equal, 0 otherwise) — NUL-terminated
streq:
.next:
    mov     al, [rdi]
    cmp     al, [rsi]
    jne     .neq
    test    al, al
    jz      .eq
    inc     rdi
    inc     rsi
    jmp     .next
.eq:
    mov     eax, 1
    ret
.neq:
    xor     eax, eax
    ret

; parse_u32(rdi=cstring) -> rax (value), rdx (0=ok, 1=err)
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

; print_cstr(rdi=ptr)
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

; print_uint(rdi=value, decimal)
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

; print_bitmap_hex — print all WORDS qwords as hex, low-index word first
print_bitmap_hex:
    push    rbx
    xor     r12d, r12d
.next:
    mov     rdi, [bits_buf + r12*8]
    call    print_hex64
    cmp     r12d, WORDS - 1
    jae     .nl
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    sub     rsp, 16
    mov     byte [rsp], ' '
    mov     rsi, rsp
    mov     edx, 1
    syscall
    add     rsp, 16
.nl_next:
    inc     r12d
    cmp     r12d, WORDS
    jb      .next
    jmp     .out
.nl:
    inc     r12d
    cmp     r12d, WORDS
    jb      .next
.out:
    lea     rdi, [nl]
    call    print_cstr
    pop     rbx
    ret

print_hex64:
    sub     rsp, 24
    mov     rax, rdi
    lea     rsi, [rsp]
    lea     r8,  [rel hex_digits]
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
