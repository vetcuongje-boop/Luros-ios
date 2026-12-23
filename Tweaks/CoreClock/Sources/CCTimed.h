// SPDX-License-Identifier: MIT
//
// The clock of the core this runs on, without asking iOS: each addition needs
// the result of the one before, so a core does exactly one per cycle, and the
// time they take gives the cycles per second. An interruption can only make it
// look slower, never faster.
#pragma once
#include <mach/mach_time.h>
#include <stdint.h>

/// 16 cycles for each of `loops`.
static inline double CCTimedMHz(uint64_t loops) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    uint64_t left = loops, value = 0, start = mach_absolute_time();
    __asm__ volatile(
        "1:\n"
        "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
        "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
        "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
        "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
        "subs %[n], %[n], #1\n"
        "b.ne 1b\n"
        : [v] "+r"(value), [n] "+r"(left)
        :
        : "cc");
    double ns = (double)(mach_absolute_time() - start) * base.numer / base.denom;
    return ns > 0 ? (double)loops * 16 * 1000 / ns : -1;
}
