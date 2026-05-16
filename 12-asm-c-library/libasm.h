/* libasm.h — declarations for the routines in libasm.asm.
 *
 * All routines follow the System V AMD64 ABI; from C you can call them
 * exactly as if they were ordinary C functions.
 */

#ifndef LIBASM_H
#define LIBASM_H

#include <stddef.h>
#include <stdint.h>

uint64_t asm_strlen(const char *s);
void     asm_memset(void *dst, int byte_value, size_t n);
uint64_t asm_sum_array(const int64_t *a, size_t n);
uint64_t asm_popcount64(uint64_t x);
double   asm_hypot(double x, double y);

typedef uint64_t (*asm_cb)(uint64_t);
uint64_t asm_call_back(asm_cb cb, uint64_t x);

#endif /* LIBASM_H */
