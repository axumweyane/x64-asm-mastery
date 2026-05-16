; challenge.asm — flagwatch_hard: same REPL grammar as the basic
; flag-watcher, but the per-op output is a single TSV-style line
; instead of a multi-line block. Easier to diff against a golden, and
; easier to grep when reviewing a long script.
;
;     op           a              b              CF PF AF ZF SF OF  changed
;     set a 0x... 0x7fff...      0x0000..0      0  0  0  0  0  0
;     set b 1     0x7fff...      0x0000..1      0  0  0  0  0  0
;     add          0x8000..0      0x0000..1      0  1  1  0  1  1   PF AF SF OF
;
; The "changed" column lists the flag names that just flipped (relative
; to the previous line). That makes it easy to scan a long script for
; the single op that "actually flipped CF".
;
; This is a focused upgrade over the basic project — same engine, output
; format optimized for review.

bits 64
default rel

%define SYS_READ  0
%define SYS_WRITE 1
%define SYS_EXIT  60
%define STDOUT    1
%define STDIN     0

%define INBUF_SZ  4096

section .bss
align 64
in_buf:    resb INBUF_SZ
saved_a:   resq 1
saved_b:   resq 1
saved_fl:  resq 1
new_fl:    resq 1
line_save: resb 96                    ; copy of the verb-line for the trace

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
sp_str:     db " ", 0
header:     db "op                          a                  b                  CF PF AF ZF SF OF  changed", 10, 0
sep:        db " | ", 0
unknown_v:  db "  (unknown verb)", 10, 0
bad_arg_msg: db "  (bad integer literal)", 10, 0
need_arg:   db "  (missing argument)", 10, 0

names_cf:   db "CF ", 0
names_pf:   db "PF ", 0
names_af:   db "AF ", 0
names_zf:   db "ZF ", 0
names_sf:   db "SF ", 0
names_of:   db "OF ", 0

section .text
global _start

_start:
    mov     qword [saved_fl], 0
    mov     qword [saved_a],  0
    mov     qword [saved_b],  0
    mov     qword [new_fl],   0

    ; Print header
    lea     rdi, [header]
    call    print_cstr

.main_loop:
    mov     eax, SYS_READ
    mov     edi, STDIN
    lea     rsi, [in_buf]
    mov     edx, INBUF_SZ
    syscall
    test    rax, rax
    jle     .done
    mov     r12, rax

    lea     r13, [in_buf]
    mov     r14, r13
    add     r12, r14

.scan_line:
    cmp     r14, r12
    jae     .main_loop
    mov     al, [r14]
    inc     r14
    cmp     al, 10
    jne     .scan_line

    mov     rdi, r13
    mov     rsi, r14
    dec     rsi
    call    handle_line
    mov     r13, r14
    jmp     .scan_line

.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- handle_line(rdi=start, rsi=end_exclusive) ----------------------
handle_line:
    push    rbp
    mov     rbp, rsp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 8

    mov     r12, rdi
    mov     r13, rsi

    ; copy line (up to 95 chars) into line_save, NUL-terminated, with
    ; newline already stripped (r13 points at newline).
    mov     rax, r13
    sub     rax, r12
    cmp     rax, 95
    jbe     .len_ok
    mov     rax, 95
.len_ok:
    test    rax, rax
    jz      .empty
    mov     rcx, rax
    lea     rdi, [line_save]
    mov     rsi, r12
    rep movsb
    mov     byte [rdi], 0

    ; Parse verb (same as flagwatch.asm).
.skip_lead:
    cmp     r12, r13
    jae     .empty
    mov     al, [r12]
    cmp     al, ' '
    je      .skip_one
    cmp     al, 9
    je      .skip_one
    cmp     al, '#'
    je      .empty
    cmp     al, 10
    je      .empty
    jmp     .verb_start
.skip_one:
    inc     r12
    jmp     .skip_lead

.verb_start:
    mov     r14, r12
.verb_end:
    cmp     r14, r13
    jae     .verb_done
    mov     al, [r14]
    cmp     al, ' '
    je      .verb_done
    cmp     al, 9
    je      .verb_done
    inc     r14
    jmp     .verb_end
.verb_done:
    mov     byte [r14], 0

    mov     r15, r14
    inc     r15
.skip_arg_ws:
    cmp     r15, r13
    jae     .args_done
    mov     al, [r15]
    cmp     al, ' '
    je      .arg_ws_one
    cmp     al, 9
    je      .arg_ws_one
    jmp     .args_done
.arg_ws_one:
    inc     r15
    jmp     .skip_arg_ws
.args_done:
    mov     byte [r13], 0
    call    dispatch

.empty:
    add     rsp, 8
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    ret

; r12 = verb, r15 = args
dispatch:
    push    rbx

    mov     rdi, r12
    lea     rsi, [str_set]
    call    streq
    test    rax, rax
    jnz     .v_set
    mov     rdi, r12
    lea     rsi, [str_add]
    call    streq
    test    rax, rax
    jnz     .v_add
    mov     rdi, r12
    lea     rsi, [str_sub]
    call    streq
    test    rax, rax
    jnz     .v_sub
    mov     rdi, r12
    lea     rsi, [str_and]
    call    streq
    test    rax, rax
    jnz     .v_and
    mov     rdi, r12
    lea     rsi, [str_or]
    call    streq
    test    rax, rax
    jnz     .v_or
    mov     rdi, r12
    lea     rsi, [str_xor]
    call    streq
    test    rax, rax
    jnz     .v_xor
    mov     rdi, r12
    lea     rsi, [str_neg]
    call    streq
    test    rax, rax
    jnz     .v_neg
    mov     rdi, r12
    lea     rsi, [str_inc]
    call    streq
    test    rax, rax
    jnz     .v_inc
    mov     rdi, r12
    lea     rsi, [str_dec]
    call    streq
    test    rax, rax
    jnz     .v_dec
    mov     rdi, r12
    lea     rsi, [str_cmp]
    call    streq
    test    rax, rax
    jnz     .v_cmp
    lea     rdi, [unknown_v]
    call    print_cstr
    pop     rbx
    ret

; ---- per-verb -------------------------------------------------------
.v_set:
    mov     al, [r15]
    test    al, al
    jz      .need_arg
    mov     bl, al
    inc     r15
.s_skip:
    mov     al, [r15]
    cmp     al, ' '
    je      .s_skip_one
    cmp     al, 9
    je      .s_skip_one
    jmp     .s_have
.s_skip_one:
    inc     r15
    jmp     .s_skip
.s_have:
    test    al, al
    jz      .need_arg
    mov     rdi, r15
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    cmp     bl, 'a'
    jne     .sb
    mov     [saved_a], rax
    jmp     .print_set
.sb:
    cmp     bl, 'b'
    jne     .bad_arg
    mov     [saved_b], rax
    jmp     .print_set
.print_set:
    ; "set" doesn't update new_fl; we want the trace line to still
    ; print the *current* a, b and unchanged flags.
    call    print_trace
    pop     rbx
    ret

.v_add:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    add     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_sub:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    sub     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_and:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    and     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_or:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    or      rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_xor:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    xor     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_neg:
    mov     rax, [saved_a]
    neg     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_inc:
    mov     rax, [saved_a]
    inc     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_dec:
    mov     rax, [saved_a]
    dec     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after

.v_cmp:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    cmp     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    jmp     .print_after

.print_after:
    call    print_trace
    pop     rbx
    ret

.need_arg:
    lea     rdi, [need_arg]
    call    print_cstr
    pop     rbx
    ret
.bad_arg:
    lea     rdi, [bad_arg_msg]
    call    print_cstr
    pop     rbx
    ret

; ---- print_trace ----------------------------------------------------
; Format: <line-padded-to-28> <a> <b> CF PF AF ZF SF OF  <changed names>
print_trace:
    push    rbx
    push    r12
    push    r13

    ; Print line (padded to 28 cols)
    lea     rdi, [line_save]
    call    print_padded28

    ; print a
    mov     rdi, [saved_a]
    call    print_hex64_0x
    lea     rdi, [sp_str]
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    ; print b
    mov     rdi, [saved_b]
    call    print_hex64_0x
    lea     rdi, [sp_str]
    call    print_cstr
    lea     rdi, [sp_str]
    call    print_cstr

    mov     r12, [new_fl]
    mov     r13, [saved_fl]
    xor     r13, r12

    ; bit positions and labels
    mov     rax, r12
    and     eax, 1
    call    print_bit_sp           ; CF
    mov     rax, r12
    shr     rax, 2
    and     eax, 1
    call    print_bit_sp           ; PF
    mov     rax, r12
    shr     rax, 4
    and     eax, 1
    call    print_bit_sp           ; AF
    mov     rax, r12
    shr     rax, 6
    and     eax, 1
    call    print_bit_sp           ; ZF
    mov     rax, r12
    shr     rax, 7
    and     eax, 1
    call    print_bit_sp           ; SF
    mov     rax, r12
    shr     rax, 11
    and     eax, 1
    call    print_bit_sp           ; OF

    ; spacer then changed names
    lea     rdi, [sp_str]
    call    print_cstr

    bt      r13, 0
    jnc     .skip_cf
    lea     rdi, [names_cf]
    call    print_cstr
.skip_cf:
    bt      r13, 2
    jnc     .skip_pf
    lea     rdi, [names_pf]
    call    print_cstr
.skip_pf:
    bt      r13, 4
    jnc     .skip_af
    lea     rdi, [names_af]
    call    print_cstr
.skip_af:
    bt      r13, 6
    jnc     .skip_zf
    lea     rdi, [names_zf]
    call    print_cstr
.skip_zf:
    bt      r13, 7
    jnc     .skip_sf
    lea     rdi, [names_sf]
    call    print_cstr
.skip_sf:
    bt      r13, 11
    jnc     .skip_of
    lea     rdi, [names_of]
    call    print_cstr
.skip_of:

    lea     rdi, [nl]
    call    print_cstr

    ; commit
    mov     rax, [new_fl]
    mov     [saved_fl], rax

    pop     r13
    pop     r12
    pop     rbx
    ret

; print bit value (0 or 1) plus a single space
print_bit_sp:
    push    r8
    push    r10
    push    r11
    add     eax, '0'
    sub     rsp, 16
    mov     [rsp], al
    mov     byte [rsp + 1], ' '
    mov     byte [rsp + 2], ' '
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 3
    syscall
    add     rsp, 16
    pop     r11
    pop     r10
    pop     r8
    ret

; print c-string padded with spaces to exactly 28 chars (truncate if longer)
print_padded28:
    push    rbx
    push    r12
    mov     rbx, rdi                ; ptr
    mov     r12, rdi
.find_end:
    cmp     byte [r12], 0
    je      .got_end
    inc     r12
    jmp     .find_end
.got_end:
    mov     rdx, r12
    sub     rdx, rbx                ; len
    cmp     rdx, 28
    jbe     .pad_only
    mov     rdx, 28
.pad_only:
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rbx
    syscall

    ; write spaces to fill remainder
    mov     rcx, 28
    sub     rcx, rdx
    test    rcx, rcx
    jz      .done
    sub     rsp, 32
    mov     rdi, rsp
    mov     al, ' '
    rep     stosb
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    sub     rcx, 28
    neg     rcx
    add     rcx, 28                  ; (no-op; rcx already correct above? recompute)
    mov     rdx, 28
    sub     rdx, r12
    add     rdx, rbx                 ; rdx = pad count
    syscall
    add     rsp, 32
.done:
    pop     r12
    pop     rbx
    ret

; ---- helpers --------------------------------------------------------
section .rodata
str_set: db "set", 0
str_add: db "add", 0
str_sub: db "sub", 0
str_and: db "and", 0
str_or:  db "or",  0
str_xor: db "xor", 0
str_neg: db "neg", 0
str_inc: db "inc", 0
str_dec: db "dec", 0
str_cmp: db "cmp", 0

section .text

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
.eq: mov eax, 1
    ret
.neq: xor eax, eax
    ret

parse_int64:
    xor     rdx, rdx
    xor     rax, rax
    xor     r8d, r8d
    xor     r9d, r9d
    cmp     byte [rdi], '-'
    jne     .no_neg
    inc     rdi
    inc     r8d
.no_neg:
    cmp     byte [rdi], '0'
    jne     .dec_loop
    cmp     byte [rdi + 1], 'x'
    je      .hex_path
    cmp     byte [rdi + 1], 'X'
    je      .hex_path
.dec_loop:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    cmp     ecx, 10
    je      .end
    cmp     ecx, 13
    je      .end
    cmp     ecx, ' '
    je      .end
    sub     ecx, '0'
    cmp     ecx, 9
    ja      .err
    inc     r9d
    imul    rax, rax, 10
    add     rax, rcx
    inc     rdi
    jmp     .dec_loop
.hex_path:
    add     rdi, 2
.hex_loop:
    movzx   ecx, byte [rdi]
    test    ecx, ecx
    jz      .end
    cmp     ecx, 10
    je      .end
    cmp     ecx, 13
    je      .end
    cmp     ecx, ' '
    je      .end
    inc     r9d
    cmp     r9d, 16
    ja      .err
    sub     ecx, '0'
    cmp     ecx, 9
    jbe     .hex_digit
    sub     ecx, 'a' - '0'
    cmp     ecx, 5
    jbe     .hex_letter
    sub     ecx, 'A' - 'a'
    cmp     ecx, 5
    ja      .err
.hex_letter:
    add     ecx, 10
.hex_digit:
    shl     rax, 4
    or      rax, rcx
    inc     rdi
    jmp     .hex_loop
.end:
    test    r9d, r9d
    jz      .err
    test    r8d, r8d
    jz      .ok
    neg     rax
.ok:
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

print_hex64_0x:
    sub     rsp, 32
    mov     rax, rdi
    lea     rsi, [rsp]
    mov     byte [rsi], '0'
    inc     rsi
    mov     byte [rsi], 'x'
    inc     rsi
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
    mov     edx, 18
    syscall
    add     rsp, 32
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
