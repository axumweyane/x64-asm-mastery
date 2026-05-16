/* callback.c — tiny C helpers that asm calls back into.
 *
 * The asm in asm_call_back simply passes its second argument as the
 * sole int argument to a function pointer.
 */

#include <stdint.h>

uint64_t squarer(uint64_t x) {
    return x * x;
}

uint64_t triple_plus_one(uint64_t x) {
    return 3 * x + 1;
}
