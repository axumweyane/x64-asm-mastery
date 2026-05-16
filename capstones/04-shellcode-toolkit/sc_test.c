/* sc_test.c — load a raw shellcode file and execute it.
 *
 * Build:   gcc -O0 -g -no-pie sc_test.c -o sc_test
 * Run:     ./sc_test <shellcode.bin>
 *
 * The shellcode is loaded into a single 4 KiB RWX page. As a small
 * convenience, the page's address is passed in `rdi` to the shellcode
 * — useful for stage-N payloads that need a known address to read
 * the next stage into. The shellcode is also called with a fresh
 * stack-aligned-at-CALL convention, just like any ordinary function.
 */

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

int main(int argc, char *argv[]) {
    if (argc != 2) {
        fprintf(stderr, "usage: %s <shellcode.bin>\n", argv[0]);
        return 1;
    }

    int fd = open(argv[1], O_RDONLY);
    if (fd < 0) { perror("open"); return 2; }

    struct stat st;
    if (fstat(fd, &st) < 0) { perror("fstat"); return 2; }
    if (st.st_size > 4096) {
        fprintf(stderr, "shellcode too big (%lld bytes, max 4096)\n",
                (long long)st.st_size);
        return 2;
    }

    void *page = mmap(NULL, 4096,
                      PROT_READ | PROT_WRITE | PROT_EXEC,
                      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (page == MAP_FAILED) { perror("mmap"); return 3; }

    ssize_t n = read(fd, page, st.st_size);
    if (n != st.st_size) { perror("read"); return 4; }
    close(fd);

    /* Call the shellcode with the page address in rdi. */
    typedef void (*sc_fn)(void *);
    sc_fn fn = (sc_fn)page;
    fn(page);

    /* If the shellcode returned (rather than execve'd or exited),
     * we just exit normally. */
    return 0;
}
