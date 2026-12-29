/*
 * This source code is subject to the terms of the BSD 3-Clause Clear License
 * and the Alliance for Open Media Patent License 1.0. See the LICENSE and
 * PATENTS files in the root of the source tree.
 */

#include <arm_neon.h>
#include <stddef.h>

#include "av2/common/gdf_block.h"
#include "common_dsp_rtcd.h"

typedef struct GdfInferParams {
    const uint16_t*  rec;          // +0
    int64_t          rec_stride_b; // +8
    uint16_t* const* lap;          // +16
    int64_t          lap_stride_b; // +24
    const uint32_t*  cls;          // +32
    int64_t          cls_stride_b; // +40
    int16_t*         err;          // +48
    int64_t          err_stride_b; // +56
    const int16_t*   alpha;        // +64
    const int16_t*   weight;       // +72
    const int32_t*   bias;         // +80
    const int8_t*    lut;          // +88
    const int64_t*   offsets_b;    // +96
    int32_t          height_2x;    // +104
    int32_t          width_b;      // +108
    int32_t          bins;         // +112
    int32_t          pxl_shift;    // +116
} GdfInferParams;

_Static_assert(offsetof(GdfInferParams, rec) == 0, "GdfInferParams.rec");
_Static_assert(offsetof(GdfInferParams, offsets_b) == 96, "GdfInferParams.offsets_b");
_Static_assert(offsetof(GdfInferParams, height_2x) == 104, "GdfInferParams.height_2x");
_Static_assert(offsetof(GdfInferParams, pxl_shift) == 116, "GdfInferParams.pxl_shift");
_Static_assert(GDF_NET_INP_REC_NUM == 18 && GDF_NET_INP_GRD_NUM == 4 && GDF_OPTS_INP_TOT == 22 &&
                   GDF_NET_LUT_IDX_NUM == 3 && GDF_TRAIN_CLS_NUM == 4 && GDF_TEST_INP_PREC == 10 &&
                   GDF_TRAIN_INP_PREC == 0 && GDF_TRAIN_PAR_SCALE_LOG2 == 5 && GDF_TRAIN_GRD_SHIFT == 4,
               "GDF ASM constants must match gdf_block.h");

extern void svt_gdf_inference_unit_2row_asm(const GdfInferParams* cfg);

// Expand four per-class coefficients to eight pixels. Each adjacent pair
// shares a class. Only the first eight bytes of the table are addressed.
static inline int16x8_t gdf_coeff(const int16_t* coeff, uint8x16_t indices) {
    const int16x4_t table = vld1_s16(coeff);
    return vreinterpretq_s16_u8(vqtbl1q_u8(vreinterpretq_u8_s16(vcombine_s16(table, table)), indices));
}

static inline int16x8_t gdf_delta(const uint16_t* src, int16x8_t center, int16x8_t shift, int16x8_t alpha) {
    // 8/10-bit differences normalized to 10 bits fit in a signed halfword.
    int16x8_t delta = vsubq_s16(vreinterpretq_s16_u16(vld1q_u16(src)), center);
    return vmaxq_s16(vnegq_s16(alpha), vminq_s16(alpha, vshlq_s16(delta, shift)));
}

static inline int32x4_t gdf_bin(int32x4_t sum, int bins) {
    const int shift = GDF_TEST_INP_PREC - GDF_TRAIN_INP_PREC + GDF_TRAIN_PAR_SCALE_LOG2;
    const int mid   = bins / 2;
    int32x4_t x     = vmulq_n_s32(sum, mid);
    // The scalar path rounds ties away from zero. Subtract one from
    // negative products before the NEON rounding right shift.
    x = vrshlq_s32(vaddq_s32(x, vshrq_n_s32(x, 31)), vdupq_n_s32(-shift));
    x = vaddq_s32(x, vdupq_n_s32(mid));
    return vmaxq_s32(vdupq_n_s32(0), vminq_s32(x, vdupq_n_s32(bins - 1)));
}

static inline int32x4_t gdf_index(int32x4_t a, int32x4_t b, int32x4_t c, int bins) {
    const int32x4_t ab = vmlaq_n_s32(gdf_bin(b, bins), gdf_bin(a, bins), bins);
    return vmlaq_n_s32(gdf_bin(c, bins), ab, bins);
}

void gdf_inference_unit_neon(int i_min, int i_max, int j_min, int j_max, int qp_idx, const uint16_t* rec,
                             int rec_stride, uint16_t* const* lap, int lap_stride, const uint32_t* cls, int cls_stride,
                             int16_t* err, int err_stride, int pxl_shift, int ref_dst_idx) {
    const int width = j_max - j_min;
    if ((width & 7) || (pxl_shift != 0 && pxl_shift != 2)) {
        gdf_inference_unit_c(i_min,
                             i_max,
                             j_min,
                             j_max,
                             qp_idx,
                             rec,
                             rec_stride,
                             lap,
                             lap_stride,
                             cls,
                             cls_stride,
                             err,
                             err_stride,
                             pxl_shift,
                             ref_dst_idx);
        return;
    }

    const int       ref        = ref_dst_idx - 1;
    const int       bins       = ref_dst_idx ? GDF_NET_LUT_IDX_INTER_MAX : GDF_NET_LUT_IDX_INTRA_MAX;
    const int16_t*  alpha      = ref_dst_idx ? gdf_inter_alpha_table[ref][qp_idx] : gdf_intra_alpha_table[qp_idx];
    const int16_t*  weight     = ref_dst_idx ? gdf_inter_weight_table[ref][qp_idx] : gdf_intra_weight_table[qp_idx];
    const int32_t*  bias       = ref_dst_idx ? gdf_inter_bias_table[ref][qp_idx] : gdf_intra_bias_table[qp_idx];
    const int8_t*   lut        = ref_dst_idx ? gdf_inter_error_table[ref][qp_idx] : gdf_intra_error_table[qp_idx];
    const int16x8_t shift      = vdupq_n_s16(pxl_shift);
    const int16x8_t grad_shift = vdupq_n_s16(pxl_shift - GDF_TRAIN_GRD_SHIFT);
    const int       limit      = 1 << (GDF_TEST_INP_PREC - 1);
    const int height = i_max - i_min;
    if (height <= 0 || width <= 0) {
        return;
    }
    int     offsets[GDF_NET_INP_REC_NUM];
    int64_t offsets_b[GDF_NET_INP_REC_NUM];
    for (int k = 0; k < GDF_NET_INP_REC_NUM; ++k) {
        // The backward tap is the reflection of the forward tap.
        offsets[k]   = rec_stride * gdf_guided_sample_coordinates_fwd[k][0] + gdf_guided_sample_coordinates_fwd[k][1];
        offsets_b[k] = (int64_t)offsets[k] * (int64_t)sizeof(uint16_t);
    }
    int       i  = 0;
    const int h2 = height & ~1;
    if (h2 > 0) {
        const GdfInferParams cfg = {
            .rec          = rec,
            .rec_stride_b = (int64_t)rec_stride * (int64_t)sizeof(uint16_t),
            .lap          = lap,
            .lap_stride_b = (int64_t)lap_stride * (int64_t)sizeof(uint16_t),
            .cls          = cls,
            .cls_stride_b = (int64_t)cls_stride * (int64_t)sizeof(uint32_t),
            .err          = err,
            .err_stride_b = (int64_t)err_stride * (int64_t)sizeof(int16_t),
            .alpha        = alpha,
            .weight       = weight,
            .bias         = bias,
            .lut          = lut,
            .offsets_b    = offsets_b,
            .height_2x    = h2,
            .width_b      = width * (int32_t)sizeof(uint16_t),
            .bins         = bins,
            .pxl_shift    = pxl_shift,
        };
        svt_gdf_inference_unit_2row_asm(&cfg);
        i = h2;
        rec += (ptrdiff_t)h2 * rec_stride;
        err += (ptrdiff_t)h2 * err_stride;
    }
    for (; i < height; ++i) {
        for (int j = 0; j < width; j += 8) {
            const uint32x4_t classes = vld1q_u32(cls + (i >> 1) * cls_stride + (j >> 1));
            // Generate byte offsets for the repeated 16-bit coefficients
            // and the four 32-bit biases in the selected classes.
            const uint8x16_t coeff_idx = vreinterpretq_u8_u32(
                vmlaq_n_u32(vdupq_n_u32(0x01000100), classes, 0x02020202));
            const uint8x16_t bias_idx = vreinterpretq_u8_u32(vmlaq_n_u32(vdupq_n_u32(0x03020100), classes, 0x04040404));
            int32x4_t        lo[GDF_NET_LUT_IDX_NUM], hi[GDF_NET_LUT_IDX_NUM];
            for (int d = 0; d < GDF_NET_LUT_IDX_NUM; ++d) {
                const uint8x16_t table = vreinterpretq_u8_s32(vld1q_s32(bias + d * GDF_TRAIN_CLS_NUM));
                const int32x4_t  b     = vreinterpretq_s32_u8(vqtbl1q_u8(table, bias_idx));
                lo[d]                  = vzip1q_s32(b, b);
                hi[d]                  = vzip2q_s32(b, b);
            }
            const int16x8_t center = vreinterpretq_s16_u16(vld1q_u16(rec + j));
            for (int k = 0; k < GDF_OPTS_INP_TOT; ++k) {
                const int16x8_t a = gdf_coeff(alpha + k * GDF_TRAIN_CLS_NUM, coeff_idx);
                int16x8_t       input;
                if (k < GDF_NET_INP_REC_NUM) {
                    const int16x8_t f = gdf_delta(rec + j + offsets[k], center, shift, a);
                    const int16x8_t b = gdf_delta(rec + j - offsets[k], center, shift, a);
                    input             = vaddq_s16(f, b);
                } else {
                    const uint16_t* grad = lap[k - GDF_NET_INP_REC_NUM] + (i >> 1) * lap_stride + j;
                    // Combine the two shifts before narrowing the unsigned gradient.
                    input = vminq_s16(a, vreinterpretq_s16_u16(vshlq_u16(vld1q_u16(grad), grad_shift)));
                }
                input = vmaxq_s16(vdupq_n_s16(-limit), vminq_s16(input, vdupq_n_s16(limit - 1)));
                for (int d = 0; d < GDF_NET_LUT_IDX_NUM; ++d) {
                    const int16x8_t w = gdf_coeff(weight + (d * GDF_OPTS_INP_TOT + k) * GDF_TRAIN_CLS_NUM, coeff_idx);
                    lo[d]             = vmlal_s16(lo[d], vget_low_s16(input), vget_low_s16(w));
                    hi[d]             = vmlal_high_s16(hi[d], input, w);
                }
            }
            int32_t index[8];
            vst1q_s32(index, gdf_index(lo[0], lo[1], lo[2], bins));
            vst1q_s32(index + 4, gdf_index(hi[0], hi[1], hi[2], bins));
            for (int x = 0; x < 8; ++x) {
                err[j + x] = lut[index[x]];
            }
        }
        rec += rec_stride;
        err += err_stride;
    }
}

extern void svt_gdf_rdo_error_unit_8x_asm(const uint16_t* rec_pnt, ptrdiff_t rec_stride_b, const uint16_t* org_pnt,
                                          ptrdiff_t org_stride_b, const int16_t* err_pnt, ptrdiff_t err_stride_b,
                                          const int32_t* cfg, int64_t* out_err);

void gdf_rdo_error_unit_neon(const uint16_t* rec_pnt, const int rec_stride, const uint16_t* org_pnt,
                             const int org_stride, const int16_t* err_pnt, const int err_stride, const int err_shift,
                             const int pxl_max, const int blk_height, const int blk_width, int64_t* rec_err,
                             int64_t* flg_err) {
    if (blk_height <= 0 || blk_width <= 0) {
        return;
    }
    const int err_shift_half = err_shift > 0 ? 1 << (err_shift - 1) : 0;
    const int j_neon         = blk_width & ~7;

    if (j_neon > 0 && GDF_RDO_SCALE_NUM == 4 && err_shift >= 0 && err_shift < 31) {
        const int32_t cfg[5]     = {err_shift_half, -err_shift, pxl_max, blk_height, j_neon};
        int64_t       out_err[5] = {0, 0, 0, 0, 0};
        svt_gdf_rdo_error_unit_8x_asm(rec_pnt,
                                      (ptrdiff_t)rec_stride * (ptrdiff_t)sizeof(uint16_t),
                                      org_pnt,
                                      (ptrdiff_t)org_stride * (ptrdiff_t)sizeof(uint16_t),
                                      err_pnt,
                                      (ptrdiff_t)err_stride * (ptrdiff_t)sizeof(int16_t),
                                      cfg,
                                      out_err);
        if (rec_err) {
            *rec_err += out_err[0];
        }
        for (int s = 0; s < GDF_RDO_SCALE_NUM; s++) {
            flg_err[s] += out_err[s + 1];
        }
        if (j_neon == blk_width) {
            return;
        }
        // Handle remaining tail columns (< 8) identically to C reference
        gdf_rdo_error_unit_c(rec_pnt + j_neon,
                             rec_stride,
                             org_pnt + j_neon,
                             org_stride,
                             err_pnt + j_neon,
                             err_stride,
                             err_shift,
                             pxl_max,
                             blk_height,
                             blk_width - j_neon,
                             rec_err,
                             flg_err);
        return;
    }

    gdf_rdo_error_unit_c(rec_pnt,
                         rec_stride,
                         org_pnt,
                         org_stride,
                         err_pnt,
                         err_stride,
                         err_shift,
                         pxl_max,
                         blk_height,
                         blk_width,
                         rec_err,
                         flg_err);
}
