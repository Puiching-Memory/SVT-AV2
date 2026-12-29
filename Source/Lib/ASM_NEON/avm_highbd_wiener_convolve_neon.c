/*
 * This source code is subject to the terms of the BSD 3-Clause Clear License
 * and the Alliance for Open Media Patent License 1.0. See the LICENSE and
 * PATENTS files in the root of the source tree.
 */

#include <assert.h>
#include <stddef.h>
#include <stdint.h>

#include "config/av2_rtcd.h"
#include "av2/common/convolve2.h"
#include "av2/encoder/pickrst.h"

void svt_wienerns_gather_features_1x16_asm(int16_t* feat, int feat_stride, const uint16_t* dgd, const uint16_t* luma,
                                           int num_feat, const uint8_t* num_center, const uint8_t* num_dgd,
                                           const uint8_t* num_luma, const int* offsets);

void svt_convolve_sym_dual_highbd_asm(const uint16_t* dgd, const uint16_t* dgd_dual, uint16_t* dst,
                                      const int32_t* sym_byte_offs, const int16_t* sym_coeffs,
                                      const int32_t* dual_byte_offs, const int16_t* dual_coeffs,
                                      const int64_t* meta);

void av2_wienerns_gather_features_1x16_neon(int16_t* feat, int feat_stride, const uint16_t* dgd, const uint16_t* luma,
                                            const WienernsGatherTaps* g) {
    svt_wienerns_gather_features_1x16_asm(
        feat, feat_stride, dgd, luma, g->num_feat, g->num_center, g->num_dgd, g->num_luma, g->offsets);
}

void av2_convolve_symmetric_highbd_neon(const uint16_t* dgd, int stride, const NonsepFilterConfig* cfg,
                                        const int16_t* filter, uint16_t* dst, int dst_stride, int bit_depth,
                                        int row_begin, int row_end, int col_begin, int col_end) {
    assert(!cfg->subtract_center);
    const int width  = col_end - col_begin;
    const int height = row_end - row_begin;
    if (width <= 0 || height <= 0) {
        return;
    }

    const int num_sym_taps = cfg->num_pixels / 2;
    assert(num_sym_taps <= 24);
    int32_t singleton_tap = 1 << cfg->prec_bits;
    if (cfg->num_pixels & 1) {
        singleton_tap += filter[cfg->config[cfg->num_pixels - 1][NONSEP_BUF_POS]];
    }

    int32_t sym_byte_offs[24];
    int16_t sym_coeffs[24];
    for (int k = 0; k < num_sym_taps; ++k) {
        const int r      = cfg->config[2 * k][NONSEP_ROW_ID];
        const int c      = cfg->config[2 * k][NONSEP_COL_ID];
        sym_byte_offs[k] = (r * stride + c) * (int32_t)sizeof(uint16_t);
        sym_coeffs[k]    = filter[cfg->config[2 * k][NONSEP_BUF_POS]];
    }

    const uint32_t neg_prec  = (uint32_t)(-cfg->prec_bits);
    const uint32_t max_pixel = (uint32_t)((1 << bit_depth) - 1);
    const int64_t  meta[10]  = {
        (int64_t)stride * (int64_t)sizeof(uint16_t),
        0,
        (int64_t)dst_stride * (int64_t)sizeof(uint16_t),
        width,
        height,
        num_sym_taps,
        0,
        singleton_tap,
        0,
        (int64_t)((uint64_t)neg_prec | ((uint64_t)max_pixel << 32)),
    };

    svt_convolve_sym_dual_highbd_asm(dgd + (ptrdiff_t)row_begin * stride + col_begin,
                                     NULL,
                                     dst + (ptrdiff_t)row_begin * dst_stride + col_begin,
                                     sym_byte_offs,
                                     sym_coeffs,
                                     NULL,
                                     NULL,
                                     meta);
}

void av2_convolve_symmetric_dual_highbd_neon(const uint16_t* dgd, int dgd_stride, const uint16_t* dgd_dual,
                                             int dgd_dual_stride, const NonsepFilterConfig* cfg, const int16_t* filter,
                                             uint16_t* dst, int dst_stride, int bit_depth, int row_begin, int row_end,
                                             int col_begin, int col_end) {
    assert(!cfg->subtract_center);
    const int width  = col_end - col_begin;
    const int height = row_end - row_begin;
    if (width <= 0 || height <= 0) {
        return;
    }

    const int num_sym_taps  = cfg->num_pixels / 2;
    const int num_taps_dual = cfg->num_pixels2 & ~1;
    assert(num_sym_taps <= 24);
    assert(num_taps_dual <= 24);

    int32_t singleton_tap = 1 << cfg->prec_bits;
    if (cfg->num_pixels & 1) {
        singleton_tap += filter[cfg->config[cfg->num_pixels - 1][NONSEP_BUF_POS]];
    }
    int32_t singleton_tap_dual = 0;
    if (cfg->num_pixels2 & 1) {
        const int last = cfg->num_pixels2 - 1;
        assert(cfg->config2[last][NONSEP_ROW_ID] == 0 && cfg->config2[last][NONSEP_COL_ID] == 0);
        singleton_tap_dual += filter[cfg->config2[last][NONSEP_BUF_POS]];
    }

    int32_t sym_byte_offs[24];
    int16_t sym_coeffs[24];
    for (int k = 0; k < num_sym_taps; ++k) {
        const int r      = cfg->config[2 * k][NONSEP_ROW_ID];
        const int c      = cfg->config[2 * k][NONSEP_COL_ID];
        sym_byte_offs[k] = (r * dgd_stride + c) * (int32_t)sizeof(uint16_t);
        sym_coeffs[k]    = filter[cfg->config[2 * k][NONSEP_BUF_POS]];
    }

    int32_t dual_byte_offs[24];
    int16_t dual_coeffs[24];
    for (int k = 0; k < num_taps_dual; ++k) {
        const int r       = cfg->config2[k][NONSEP_ROW_ID];
        const int c       = cfg->config2[k][NONSEP_COL_ID];
        dual_byte_offs[k] = (r * dgd_dual_stride + c) * (int32_t)sizeof(uint16_t);
        dual_coeffs[k]    = filter[cfg->config2[k][NONSEP_BUF_POS]];
    }

    const uint32_t neg_prec  = (uint32_t)(-cfg->prec_bits);
    const uint32_t max_pixel = (uint32_t)((1 << bit_depth) - 1);
    const int64_t  meta[10]  = {
        (int64_t)dgd_stride * (int64_t)sizeof(uint16_t),
        (int64_t)dgd_dual_stride * (int64_t)sizeof(uint16_t),
        (int64_t)dst_stride * (int64_t)sizeof(uint16_t),
        width,
        height,
        num_sym_taps,
        num_taps_dual,
        singleton_tap,
        singleton_tap_dual,
        (int64_t)((uint64_t)neg_prec | ((uint64_t)max_pixel << 32)),
    };

    svt_convolve_sym_dual_highbd_asm(dgd + (ptrdiff_t)row_begin * dgd_stride + col_begin,
                                     dgd_dual + (ptrdiff_t)row_begin * dgd_dual_stride + col_begin,
                                     dst + (ptrdiff_t)row_begin * dst_stride + col_begin,
                                     sym_byte_offs,
                                     sym_coeffs,
                                     dual_byte_offs,
                                     dual_coeffs,
                                     meta);
}
