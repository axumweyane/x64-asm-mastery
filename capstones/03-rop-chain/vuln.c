/* vuln.c — a deliberately vulnerable target for the ROP-chain capstone.
 *
 * Build with:
 *     gcc -no-pie -fno-stack-protector -z noexecstack -O0 -g \
 *         vuln.c gadgets.S -o vuln
 *
 * What's deliberate:
 *   * read(0, buf, 256) into a 64-byte stack buffer — classic stack
 *     overflow that overwrites saved rbp and saved RIP.
 *   * -fno-stack-protector so there's no canary in the way.
 *   * -no-pie so the binary loads at a fixed virtual address (0x400000)
 *     and our exploit can hardcode every address it needs.
 *   * The data symbol `success_msg` lives at a known location; the ROP
 *     chain points at it.
 *   * gadgets.S provides a `useful_gadgets` symbol at a known location
 *     with `pop rdi/rsi/rdx/rax; ret` plus `syscall; ret`, so we don't
 *     need to scavenge the binary for those byte patterns.
 *
 * This is NOT how you write secure code. Stack canaries, PIE, ASLR,
 * and NX exist precisely to make this attack hard. We turn them off
 * for pedagogy.
 */

#include <unistd.h>
#include <stdio.h>

/* The exploit will make a sys_write call pointing at this buffer. */
char success_msg[] = "exploit successful: ROP chain executed\n";
const unsigned long success_msg_len = sizeof(success_msg) - 1;

static void vulnerable(void) {
    char buf[64];
    /* The bug: we don't bound-check, so 256 bytes will happily clobber
     * saved rbp + saved RIP + further up the stack. */
    ssize_t n = read(0, buf, 256);
    (void)n;
}

int main(void) {
    setbuf(stdout, NULL);
    write(1, "ready: send your payload\n", 25);
    vulnerable();
    write(1, "returned safely (no exploit)\n", 29);
    return 0;
}
