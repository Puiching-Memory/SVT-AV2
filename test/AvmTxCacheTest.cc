/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE.md and PATENTS in the project root.
 */

#include "gtest/gtest.h"
#include "common_dsp_rtcd.h"
#include "config/av2_rtcd.h"

#if HAVE_ARM_CRC32 && defined(__linux__) && defined(__aarch64__)
TEST(ArmTxCache, MatchesC) {
    if (!(svt_aom_get_cpu_flags_to_use() & SVT_CPU_FLAGS_ARM_CRC32))
        GTEST_SKIP();

    int16_t residual[129 * 128 + 3];
    uint32_t state = 1;
    for (int16_t &value : residual) {
        state = state * 1664525u + 1013904223u;
        value = static_cast<int16_t>(state >> 16);
    }

    for (int width : {4, 8, 12, 16, 32, 64, 128}) {
        for (int height : {4, 8, 16, 32, 64, 128}) {
            for (int offset = 0; offset < 4; ++offset) {
                const int stride = width + (offset & 1);
                const int qindex = 85 * offset;
                const int skip = height % 7;
                const int sign = width % 3;
                EXPECT_EQ(av2_tx_cache_hash_c(residual + offset, stride, width,
                                              height, qindex, skip, sign),
                          av2_tx_cache_hash_crc32(residual + offset, stride,
                                                  width, height, qindex, skip,
                                                  sign));
            }
        }
    }
}
#endif
