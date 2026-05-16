/* c_driver.c — C driver that exercises every routine in libasm.
 *
 * Build:
 *     gcc -O0 -g -Wall -no-pie -masm=intel c_driver.c libasm.o callback.c -o libasm_demo
 *
 * The interesting bits:
 *   * Calling an asm routine that returns in rax (integer)         -> ints
 *   * Calling an asm routine that returns in xmm0 (double)          -> doubles
 *   * Passing a C function pointer INTO asm, and having asm CALL it -> callback
 *     This is the asm-to-C direction of the asm/C interplay.
 */

#include <assert.h>
#include <stdio.h>
#include <string.h>

#include "libasm.h"

/* Defined in callback.c. The asm_call_back helper invokes this through
 * a function pointer. Demonstrates the asm -> C direction. */
extern uint64_t squarer(uint64_t x);
extern uint64_t triple_plus_one(uint64_t x);

int main(void) {
    int passes = 0, fails = 0;
    #define CHECK(cond, desc)                                                \
        do {                                                                  \
            if (cond) {                                                       \
                printf("  ok  %s\n", (desc));                                 \
                passes++;                                                     \
            } else {                                                          \
                printf("FAIL  %s\n", (desc));                                 \
                fails++;                                                      \
            }                                                                 \
        } while (0)

    /* --- asm_strlen ---------------------------------------------- */
    CHECK(asm_strlen("") == 0,                  "asm_strlen(\"\") == 0");
    CHECK(asm_strlen("hi") == 2,                "asm_strlen(\"hi\") == 2");
    CHECK(asm_strlen("hello, world") == 12,     "asm_strlen of 12 char string");

    /* --- asm_memset --------------------------------------------- */
    char buf[16] = {0};
    asm_memset(buf, 'A', 12);
    buf[12] = '\0';
    CHECK(strcmp(buf, "AAAAAAAAAAAA") == 0,     "asm_memset fills buffer");

    asm_memset(buf, 0xAA, sizeof buf);
    int all_aa = 1;
    for (int i = 0; i < (int)sizeof buf; ++i) {
        if ((unsigned char)buf[i] != 0xAA) all_aa = 0;
    }
    CHECK(all_aa,                                "asm_memset handles non-printable byte");

    /* --- asm_sum_array ------------------------------------------ */
    int64_t arr[] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10};
    CHECK(asm_sum_array(arr, 10) == 55,         "asm_sum_array 1..10 == 55");

    int64_t arr2[] = {-3, 7, -1};
    CHECK((int64_t)asm_sum_array(arr2, 3) == 3, "asm_sum_array signed result");

    /* --- asm_popcount64 ----------------------------------------- */
    CHECK(asm_popcount64(0) == 0,               "asm_popcount64(0) == 0");
    CHECK(asm_popcount64(0xff) == 8,            "asm_popcount64(0xff) == 8");
    CHECK(asm_popcount64(~(uint64_t)0) == 64,    "asm_popcount64(~0) == 64");

    /* --- asm_hypot ---------------------------------------------- */
    double h = asm_hypot(3.0, 4.0);
    CHECK(h == 5.0,                              "asm_hypot(3, 4) == 5.0");

    h = asm_hypot(0.0, 0.0);
    CHECK(h == 0.0,                              "asm_hypot(0, 0) == 0.0");

    /* --- asm_call_back ------------------------------------------ */
    /* asm calls a C function for us. */
    CHECK(asm_call_back(squarer, 7) == 49,       "asm_call_back(squarer, 7) == 49");
    CHECK(asm_call_back(triple_plus_one, 4) == 13, "asm_call_back(triple_plus_one, 4) == 13");

    /* --- mixing libc with asm ---------------------------------- */
    /* Make sure that a single TU using both is fine. */
    char *needle = "needle in";
    printf("  (libc says strlen says %zu, asm says %llu)\n",
           strlen(needle), (unsigned long long)asm_strlen(needle));
    CHECK(strlen(needle) == asm_strlen(needle), "libc strlen == asm_strlen on same buffer");

    printf("\n%d passed, %d failed\n", passes, fails);
    return fails == 0 ? 0 : 1;
}
