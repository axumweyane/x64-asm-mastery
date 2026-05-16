; libasm.asm — a small library of routines callable from C.
;
; Build (object only):
;   nasm -f elf64 -g -F dwarf libasm.asm -o libasm.o
;
; All routines follow the System V AMD64 ABI:
;   * integer/pointer args:  RDI, RSI, RDX, RCX, R8, R9, then stack.
;   * float/double args:     XMM0..XMM7.
;   * integer/pointer return: RAX (and RDX for the 128-bit return).
;   * float/double return:   XMM0.
;   * Callee-saved registers: RBX, RBP, R12..R15. Everything else
;     (including all XMM regs) is caller-saved.
;   * The stack must be 16-byte aligned at every CALL site. On entry
;     to a function it is therefore 8 mod 16 (CALL just pushed 8
;     bytes). A `push rbp` re-aligns it; if you don't push anything,
;     `sub rsp, 8` (or equivalent) does the same job.
;
; The routines:
;   uint64_t asm_strlen(const char *s)             — strlen
;   void     asm_memset(void *dst, int byte, size_t n)
;   uint64_t asm_sum_array(const int64_t *a, size_t n)
;   uint64_t asm_popcount64(uint64_t x)
;   double   asm_hypot(double x, double y)         — sqrt(x*x + y*y)
;   uint64_t asm_call_back(uint64_t (*cb)(uint64_t), uint64_t x)

bits 64
default rel

section .text
global asm_strlen
global asm_memset
global asm_sum_array
global asm_popcount64
global asm_hypot
global asm_call_back

; ---- asm_strlen(rdi=s) -> rax ----------------------------------------
asm_strlen:
    mov     rax, rdi                 ; preserve original ptr (we'll subtract)
.scan:
    cmp     byte [rax], 0
    je      .done
    inc     rax
    jmp     .scan
.done:
    sub     rax, rdi
    ret

; ---- asm_memset(rdi=dst, rsi=byte_value, rdx=n) ----------------------
asm_memset:
    ; The C signature is `void memset(void*, int, size_t)`, so rsi
    ; comes in as `int` (we only care about the low byte). REP STOSB
    ; uses AL as the byte value and RDI as the destination.
    mov     rax, rsi                 ; rax = byte value (low byte used)
    mov     rcx, rdx                 ; rcx = count
    cld
    rep stosb
    ret

; ---- asm_sum_array(rdi=ptr, rsi=n) -> rax ----------------------------
asm_sum_array:
    xor     rax, rax
    test    rsi, rsi
    jz      .done
    xor     rcx, rcx
.loop:
    add     rax, [rdi + rcx*8]
    inc     rcx
    cmp     rcx, rsi
    jb      .loop
.done:
    ret

; ---- asm_popcount64(rdi=x) -> rax ------------------------------------
asm_popcount64:
    popcnt  rax, rdi
    ret

; ---- asm_hypot(xmm0=x, xmm1=y) -> xmm0 -------------------------------
asm_hypot:
    mulsd   xmm0, xmm0
    mulsd   xmm1, xmm1
    addsd   xmm0, xmm1
    sqrtsd  xmm0, xmm0
    ret

; ---- asm_call_back(rdi=cb, rsi=x) -> rax = cb(x) ---------------------
; Demonstrates calling a C callback from asm.
asm_call_back:
    push    rbp                      ; align stack to 16 before CALL
    mov     rbp, rsp
    mov     rax, rdi                 ; rax = function pointer
    mov     rdi, rsi                 ; arg 1 = x (now in rdi as the ABI wants)
    call    rax                      ; cb(x) — return in rax
    pop     rbp
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
