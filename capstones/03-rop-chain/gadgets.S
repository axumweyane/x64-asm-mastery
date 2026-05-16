/* gadgets.S — guaranteed ROP gadgets for the capstone exploit.
 *
 * Real exploits scavenge the binary for byte sequences like 5F C3
 * (pop rdi; ret). Here we just emit the gadgets we need ourselves at
 * known offsets within `useful_gadgets`:
 *
 *     useful_gadgets + 0:   pop rdi ; ret
 *     useful_gadgets + 2:   pop rsi ; ret
 *     useful_gadgets + 4:   pop rdx ; ret
 *     useful_gadgets + 6:   pop rax ; ret
 *     useful_gadgets + 8:   syscall ; ret
 *
 * Each (pop reg; ret) is 2 bytes; (syscall; ret) is 3 bytes.
 *
 * AT&T syntax because we're letting gcc drive this through GAS.
 */

.intel_syntax noprefix

.text
.global useful_gadgets
.type   useful_gadgets, @function
useful_gadgets:
    pop  rdi
    ret
    pop  rsi
    ret
    pop  rdx
    ret
    pop  rax
    ret
    syscall
    ret
.size useful_gadgets, . - useful_gadgets

/* Required on modern toolchains so ld doesn't warn about an
 * implicitly-executable stack. */
.section .note.GNU-stack,"",@progbits
