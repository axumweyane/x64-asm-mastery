/* hello_inline.c — same write(2) call, but using GCC inline asm from C.
 *
 * Build:   gcc -O0 -g -no-pie -masm=intel hello_inline.c -o hello_inline
 * Run:     ./hello_inline
 *
 * This is the fourth flavor of "hello world": no asm file at all, just a
 * GCC extended-asm block inside a C function.
 *
 * Things to notice:
 *   - We pass -masm=intel so the asm template uses Intel syntax (matching
 *     the rest of this repo). Default for gcc is AT&T.
 *   - The output constraint "=a"(ret) binds the C variable `ret` to RAX
 *     after the asm runs. Inputs:
 *         "0"  (1)        => RAX = 1 (sys_write)
 *         "D"  (1)        => RDI = 1 (fd = stdout)
 *         "S"  (msg)      => RSI = msg
 *         "d"  (sizeof…)  => RDX = length
 *   - Clobber list: "rcx", "r11", "memory" — SYSCALL itself trashes RCX
 *     (return address) and R11 (saved RFLAGS); "memory" tells the compiler
 *     not to reorder loads/stores across this asm.
 */

#include <stddef.h>
#include <sys/types.h>

int main(void) {
    static const char msg[] = "Hello, world! (inline asm)\n";
    long ret;

    __asm__ volatile (
        "syscall"
        : "=a"(ret)                        /* out: RAX */
        : "0"(1),                          /* in:  RAX = 1 (sys_write) */
          "D"(1),                          /*      RDI = 1 (stdout)    */
          "S"(msg),                        /*      RSI = buf           */
          "d"(sizeof(msg) - 1)             /*      RDX = len (no NUL)  */
        : "rcx", "r11", "memory"           /* clobbered by SYSCALL    */
    );

    return ret < 0 ? 1 : 0;
}
