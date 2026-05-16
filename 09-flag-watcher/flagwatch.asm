; flagwatch.asm — a tiny REPL that lets the user nudge two registers
; (a, b) and runs ALU ops on them, printing which RFLAGS bits changed.
;
; Build:   nasm -f elf64 -g -F dwarf flagwatch.asm -o flagwatch.o
;          ld -no-pie flagwatch.o -o flagwatch
;
; Drive it from stdin (one command per line):
;
;     printf 'set a 0x7fffffffffffffff\nset b 1\nadd\n' | ./flagwatch
;
; Supported verbs:
;     set a <int>      set register a (RAX-shadow)
;     set b <int>      set register b (RBX-shadow)
;     show             print a, b, and current flags
;     add | sub | and | or | xor    a OP= b
;     not                            a = ~a
;     neg                            a = -a
;     inc | dec                      a += 1 / a -= 1
;     mul                            a = a * b   (IMUL)
;     cmp                            cmp a, b   (no result; flags only)
;     test                           test a, b
;     shl N | shr N | sar N          shift a by N bits
;     #                              line comment (ignored)
;
; Output highlights flag bits that *changed* relative to the previous
; observed flag image with a trailing asterisk:
;
;     flags: CF=0 OF=1* SF=1* ZF=0 PF=1* AF=1*
;
; Integers may be decimal, 0xHEX, or negative.
;
; What this teaches:
;   * How to capture RFLAGS with PUSHFQ and reason about which ops update
;     which bits.
;   * Building a tiny line-buffered REPL on top of plain `read(2)`.
;   * Calling a single "user op" while keeping all OTHER bookkeeping
;     code from disturbing the flags.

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
saved_fl:  resq 1                    ; previous flag image
new_fl:    resq 1                    ; new flag image after op

section .rodata
hex_digits: db "0123456789abcdef"
nl:         db 10, 0
prompt:     db "> ", 0
sp_str:     db " ", 0
asterisk:   db "*", 0
eq_str:     db "=", 0
hex_pre:    db "0x", 0
unknown_v:  db "  (unknown verb; try: set/show/add/sub/and/or/xor/not/neg/inc/dec/mul/cmp/test/shl/shr/sar)", 10, 0
bad_arg_msg: db "  (bad integer literal)", 10, 0
need_arg:   db "  (missing argument)", 10, 0

lbl_a:      db "  a = ", 0
lbl_b:      db "  b = ", 0
lbl_flags:  db "  flags:", 0
lbl_cf:     db " CF=", 0
lbl_of:     db " OF=", 0
lbl_sf:     db " SF=", 0
lbl_zf:     db " ZF=", 0
lbl_pf:     db " PF=", 0
lbl_af:     db " AF=", 0

section .text
global _start

; ---- entry ------------------------------------------------------------
_start:
    ; Initial flag image: all zero (so the first op marks every set bit
    ; as changed, which is what you'd want when starting cold).
    mov     qword [saved_fl], 0
    mov     qword [saved_a],  0
    mov     qword [saved_b],  0

.main_loop:
    ; read into in_buf
    mov     eax, SYS_READ
    mov     edi, STDIN
    lea     rsi, [in_buf]
    mov     edx, INBUF_SZ
    syscall
    test    rax, rax
    jle     .done                    ; EOF or error
    mov     r12, rax                 ; r12 = bytes read

    ; Process lines: r13 = start of current line, r14 = scan ptr
    lea     r13, [in_buf]
    mov     r14, r13
    add     r12, r14                 ; r12 = end pointer

.scan_line:
    cmp     r14, r12
    jae     .read_more
    mov     al, [r14]
    inc     r14
    cmp     al, 10
    jne     .scan_line

    ; r13..r14-1 is the current line (newline included at end)
    mov     rdi, r13
    mov     rsi, r14
    dec     rsi                       ; rsi points to newline
    call    handle_line
    mov     r13, r14
    jmp     .scan_line

.read_more:
    ; If there's a partial line left, drop it (small lecture buffer).
    jmp     .main_loop

.done:
    mov     eax, SYS_EXIT
    xor     edi, edi
    syscall

; ---- handle_line(rdi=start, rsi=end_exclusive) ----------------------
; Tokenize: skip whitespace, read verb, optional args. Dispatch.
handle_line:
    push    rbp
    mov     rbp, rsp
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 24

    mov     r12, rdi                 ; line start
    mov     r13, rsi                 ; line end

    ; Skip leading whitespace
.skip_lead:
    cmp     r12, r13
    jae     .empty
    mov     al, [r12]
    cmp     al, ' '
    je      .lead_skip_one
    cmp     al, 9
    je      .lead_skip_one
    jmp     .have_verb_start
.lead_skip_one:
    inc     r12
    jmp     .skip_lead

.have_verb_start:
    mov     al, [r12]
    cmp     al, '#'
    je      .empty
    cmp     al, 10
    je      .empty
    cmp     al, 13
    je      .empty

    ; Find end of verb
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

    ; NUL-terminate the verb by storing 0 at the end of the line (we
    ; have at least the newline byte we can overwrite).
    push    r15
    mov     r15b, [r14]
    mov     byte [r14], 0

    ; Skip ws to start of args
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

    ; NUL-terminate rest of line (overwrite the newline if any)
    mov     byte [r13], 0

    ; Dispatch on verb (NUL-terminated at r12).
    call    dispatch
    pop     r15

.empty:
    add     rsp, 24
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rbp
    ret

; ---- dispatch: r12 = verb cstring, r15 = args cstring -------------
dispatch:
    push    rbx

    ; set
    mov     rdi, r12
    lea     rsi, [str_set]
    call    streq
    test    rax, rax
    jnz     .v_set
    ; show
    mov     rdi, r12
    lea     rsi, [str_show]
    call    streq
    test    rax, rax
    jnz     .v_show
    ; add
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
    lea     rsi, [str_not]
    call    streq
    test    rax, rax
    jnz     .v_not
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
    lea     rsi, [str_mul]
    call    streq
    test    rax, rax
    jnz     .v_mul
    mov     rdi, r12
    lea     rsi, [str_cmp]
    call    streq
    test    rax, rax
    jnz     .v_cmp
    mov     rdi, r12
    lea     rsi, [str_test]
    call    streq
    test    rax, rax
    jnz     .v_test
    mov     rdi, r12
    lea     rsi, [str_shl]
    call    streq
    test    rax, rax
    jnz     .v_shl
    mov     rdi, r12
    lea     rsi, [str_shr]
    call    streq
    test    rax, rax
    jnz     .v_shr
    mov     rdi, r12
    lea     rsi, [str_sar]
    call    streq
    test    rax, rax
    jnz     .v_sar
    ; Unknown
    lea     rdi, [unknown_v]
    call    print_cstr
    pop     rbx
    ret

; ---- per-verb handlers -----------------------------------------------
.v_set:
    ; expects args: "a NN" or "b NN"
    mov     al, [r15]
    test    al, al
    jz      .need_arg
    mov     bl, al                   ; bl = 'a' or 'b'
    ; find second word (the number)
    inc     r15
.skip_letter_ws:
    mov     al, [r15]
    cmp     al, ' '
    je      .skip_more
    cmp     al, 9
    je      .skip_more
    jmp     .have_num
.skip_more:
    inc     r15
    jmp     .skip_letter_ws
.have_num:
    test    al, al
    jz      .need_arg
    mov     rdi, r15
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    cmp     bl, 'a'
    jne     .set_b
    mov     [saved_a], rax
    jmp     .show
.set_b:
    cmp     bl, 'b'
    jne     .bad_arg
    mov     [saved_b], rax
    jmp     .show

.v_show:
    jmp     .show

; Each ALU verb sets up rax=saved_a, rbx=saved_b, then does the op
; immediately followed by PUSHFQ so no other code disturbs the flags.
.v_add:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    add     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_sub:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    sub     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_and:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    and     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_or:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    or      rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_xor:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    xor     rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_not:
    mov     rax, [saved_a]
    not     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_neg:
    mov     rax, [saved_a]
    neg     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_inc:
    mov     rax, [saved_a]
    inc     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_dec:
    mov     rax, [saved_a]
    dec     rax
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_mul:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    imul    rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_cmp:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    cmp     rax, rbx                ; no result, just flags
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    ; saved_a not changed
    jmp     .print_after_op

.v_test:
    mov     rax, [saved_a]
    mov     rbx, [saved_b]
    test    rax, rbx
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    jmp     .print_after_op

.v_shl:
    mov     al, [r15]
    test    al, al
    jz      .need_arg
    mov     rdi, r15
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rcx, rax                ; shift count
    mov     rax, [saved_a]
    shl     rax, cl
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_shr:
    mov     al, [r15]
    test    al, al
    jz      .need_arg
    mov     rdi, r15
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rcx, rax
    mov     rax, [saved_a]
    shr     rax, cl
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

.v_sar:
    mov     al, [r15]
    test    al, al
    jz      .need_arg
    mov     rdi, r15
    call    parse_int64
    test    rdx, rdx
    jnz     .bad_arg
    mov     rcx, rax
    mov     rax, [saved_a]
    sar     rax, cl
    pushfq
    pop     rcx
    mov     [new_fl], rcx
    mov     [saved_a], rax
    jmp     .print_after_op

; ---- print after an ALU op ------------------------------------------
.print_after_op:
.show:
    call    print_state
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

; ---- print_state -----------------------------------------------------
print_state:
    push    rbx
    push    r12
    push    r13

    lea     rdi, [lbl_a]
    call    print_cstr
    lea     rdi, [hex_pre]
    call    print_cstr
    mov     rdi, [saved_a]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_b]
    call    print_cstr
    lea     rdi, [hex_pre]
    call    print_cstr
    mov     rdi, [saved_b]
    call    print_hex64
    lea     rdi, [nl]
    call    print_cstr

    lea     rdi, [lbl_flags]
    call    print_cstr

    ; r12 = new flags image, r13 = changed mask. Both callee-saved
    ; survive print_cstr (which clobbers rdx and other caller-saved regs).
    mov     r12, [new_fl]
    mov     r13, [saved_fl]
    xor     r13, r12

    ; CF=bit 0
    lea     rdi, [lbl_cf]
    call    print_cstr
    mov     rax, r12
    and     eax, 1
    call    print_bit
    bt      r13, 0
    setc    al
    call    maybe_star

    ; PF=bit 2
    lea     rdi, [lbl_pf]
    call    print_cstr
    mov     rax, r12
    shr     rax, 2
    and     eax, 1
    call    print_bit
    bt      r13, 2
    setc    al
    call    maybe_star

    ; AF=bit 4
    lea     rdi, [lbl_af]
    call    print_cstr
    mov     rax, r12
    shr     rax, 4
    and     eax, 1
    call    print_bit
    bt      r13, 4
    setc    al
    call    maybe_star

    ; ZF=bit 6
    lea     rdi, [lbl_zf]
    call    print_cstr
    mov     rax, r12
    shr     rax, 6
    and     eax, 1
    call    print_bit
    bt      r13, 6
    setc    al
    call    maybe_star

    ; SF=bit 7
    lea     rdi, [lbl_sf]
    call    print_cstr
    mov     rax, r12
    shr     rax, 7
    and     eax, 1
    call    print_bit
    bt      r13, 7
    setc    al
    call    maybe_star

    ; OF=bit 11
    lea     rdi, [lbl_of]
    call    print_cstr
    mov     rax, r12
    shr     rax, 11
    and     eax, 1
    call    print_bit
    bt      r13, 11
    setc    al
    call    maybe_star

    lea     rdi, [nl]
    call    print_cstr

    ; Commit new flag image as previous
    mov     rax, [new_fl]
    mov     [saved_fl], rax

    pop     r13
    pop     r12
    pop     rbx
    ret

; print_bit(eax=0 or 1)
print_bit:
    push    r8
    push    r10
    push    r11
    add     eax, '0'
    sub     rsp, 16
    mov     [rsp], al
    mov     eax, SYS_WRITE
    mov     edi, STDOUT
    mov     rsi, rsp
    mov     edx, 1
    syscall
    add     rsp, 16
    pop     r11
    pop     r10
    pop     r8
    ret

; maybe_star(al=0 or 1) — append '*' if al!=0
maybe_star:
    test    al, al
    jz      .done
    lea     rdi, [asterisk]
    push    r8
    push    r10
    push    r11
    call    print_cstr
    pop     r11
    pop     r10
    pop     r8
.done:
    ret

; ---- helpers ---------------------------------------------------------
section .rodata
str_set:    db "set",    0
str_show:   db "show",   0
str_add:    db "add",    0
str_sub:    db "sub",    0
str_and:    db "and",    0
str_or:     db "or",     0
str_xor:    db "xor",    0
str_not:    db "not",    0
str_neg:    db "neg",    0
str_inc:    db "inc",    0
str_dec:    db "dec",    0
str_mul:    db "mul",    0
str_cmp:    db "cmp",    0
str_test:   db "test",   0
str_shl:    db "shl",    0
str_shr:    db "shr",    0
str_sar:    db "sar",    0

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

; parse_int64(rdi=cstr) -> rax, rdx=0/1 (err)
parse_int64:
    xor     rdx, rdx
    xor     rax, rax
    xor     r8d, r8d                ; negate
    xor     r9d, r9d                ; digit count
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
    cmp     ecx, 10                  ; allow stop on \n or anything < '0'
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
