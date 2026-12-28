/*
 * This source code is subject to the terms of the BSD 3-Clause Clear License
 * and the Alliance for Open Media Patent License 1.0. See the LICENSE and
 * PATENTS files in the root of the source tree.
 */

#include <arm_neon.h>

#include "config/av2_rtcd.h"
#include "av2/common/convolve2.h"

void av2_convolve_symmetric_highbd_neon(const uint16_t* dgd, int stride, const NonsepFilterConfig* cfg,
                                        const int16_t* filter, uint16_t* dst, int dst_stride, int bit_depth,
                                        int row_begin, int row_end, int col_begin, int col_end) {
    // Both Wiener entry points use the same symmetric taps. Process complete
    // 4x4 or 8x8 units in groups of four rows, without overreading edge blocks.
    const int width  = col_end - col_begin;
    const int height = row_end - row_begin;
    if ((width != 4 && width != 8) || (height != 4 && height != 8)) {
        av2_convolve_symmetric_highbd_c(
            dgd, stride, cfg, filter, dst, dst_stride, bit_depth, row_begin, row_end, col_begin, col_end);
        return;
    }
    int center = 1 << cfg->prec_bits;
    if (cfg->num_pixels & 1) {
        center += filter[cfg->config[cfg->num_pixels - 1][NONSEP_BUF_POS]];
    }

    for (int y = row_begin; y < row_end; y += 4) {
        for (int x = col_begin; x < col_end; x += 4) {
            const uint16_t* block = dgd + y * stride + x;
            uint16_t*       out   = dst + y * dst_stride + x;
            int32x4_t       sum[4];
            for (int r = 0; r < 4; ++r) {
                sum[r] = vmulq_n_s32(vreinterpretq_s32_u32(vmovl_u16(vld1_u16(block + r * stride))), center);
            }

            // Share tap addressing across rows and widen the product to 32 bits.
            for (int k = 0; k < cfg->num_pixels / 2; ++k) {
                const int*    tap    = cfg->config[2 * k];
                const int     offset = tap[NONSEP_ROW_ID] * stride + tap[NONSEP_COL_ID];
                const int16_t coeff  = filter[tap[NONSEP_BUF_POS]];
                for (int r = 0; r < 4; ++r) {
                    const uint16_t*  p    = block + r * stride;
                    const uint16x4_t pair = vadd_u16(vld1_u16(p - offset), vld1_u16(p + offset));
                    sum[r]                = vmlal_n_s16(sum[r], vreinterpret_s16_u16(pair), coeff);
                }
            }
            // Negative values clip to zero, so tie direction there is immaterial.
            const int32x4_t  shift     = vdupq_n_s32(-cfg->prec_bits);
            const uint16x4_t max_pixel = vdup_n_u16((1 << bit_depth) - 1);
            for (int r = 0; r < 4; ++r) {
                const uint16x4_t pixels = vqmovun_s32(vrshlq_s32(sum[r], shift));
                vst1_u16(out + r * dst_stride, vmin_u16(pixels, max_pixel));
            }
        }
    }
}
