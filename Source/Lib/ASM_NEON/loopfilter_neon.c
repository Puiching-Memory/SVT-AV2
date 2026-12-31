/*
 * Copyright (c) 2021, Alliance for Open Media. All rights reserved
 *
 * This source code is subject to the terms of the BSD 3-Clause Clear License
 * and the Alliance for Open Media Patent License 1.0.
 */

#include <arm_neon.h>
#include <stdlib.h>

#include "avm_compat/avm_dsp/avm_dsp_common.h"
#include "avm_compat/avm_dsp/loopfilter.h"
#include "common_dsp_rtcd.h"

static inline int filt_choice_highbd_inline(const uint16_t* s, int pitch, int max_filt_neg, int max_filt_pos,
                                            uint16_t q_thresh, uint16_t side_thresh, const uint16_t* t) {
    if (!q_thresh || !side_thresh) {
        return 0;
    }

    const int max_samples_neg = max_filt_neg == 0 ? 0 : (max_filt_neg >> 1) - 1;
    const int max_samples_pos = (max_filt_pos >> 1) - 1;
    if (max_samples_pos < 1 || max_samples_pos < max_samples_neg) {
        return 0;
    }

    const int sd_m2 = (abs((int)s[-3 * pitch] - ((int)s[-2 * pitch] << 1) + (int)s[-pitch]) +
                       abs((int)t[-3 * pitch] - ((int)t[-2 * pitch] << 1) + (int)t[-pitch]) + 1) >>
        1;
    if (sd_m2 > side_thresh) {
        return 0;
    }
    const int sd_p1 = (abs((int)s[0] - ((int)s[pitch] << 1) + (int)s[2 * pitch]) +
                       abs((int)t[0] - ((int)t[pitch] << 1) + (int)t[2 * pitch]) + 1) >>
        1;
    if (sd_p1 > side_thresh) {
        return 0;
    }
    if (max_samples_pos == 1) {
        return 1;
    }

    const int side_thresh2 = side_thresh >> 2;
    if (sd_m2 > side_thresh2 || sd_p1 > side_thresh2) {
        return 1;
    }
    const int sd_m1 = (abs((int)s[-2 * pitch] - ((int)s[-pitch] << 1) + (int)s[0]) +
                       abs((int)t[-2 * pitch] - ((int)t[-pitch] << 1) + (int)t[0]) + 1) >>
        1;
    const int sd_0 = (abs((int)s[-pitch] - ((int)s[0] << 1) + (int)s[pitch]) +
                      abs((int)t[-pitch] - ((int)t[0] << 1) + (int)t[pitch]) + 1) >>
        1;
    const int sd_sum = sd_m1 + sd_0;
    if (sd_sum > q_thresh * DF_6_THRESH) {
        return 1;
    }

    const int side_thresh3 = side_thresh >> FILT_8_THRESH_SHIFT;
    if (sd_m2 > side_thresh3 || sd_p1 > side_thresh3 || sd_sum > q_thresh * DF_8_THRESH) {
        return 2;
    }

    const int sm1 = s[-pitch], sm2 = s[-2 * pitch], s0 = s[0], s1 = s[pitch];
    const int tm1 = t[-pitch], tm2 = t[-2 * pitch], t0 = t[0], t1 = t[pitch];
    const int dsm = sm1 - sm2, dsp = s0 - s1;
    const int dtm = tm1 - tm2, dtp = t0 - t1;

    int end_dir_thresh = (side_thresh * 3) >> 4;
    if (max_samples_neg > 2) {
        const int v = (abs((sm1 - (int)s[-4 * pitch]) - 3 * dsm) +
                       abs((tm1 - (int)t[-4 * pitch]) - 3 * dtm) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 2;
        }
    }
    {
        const int v = (abs((s0 - (int)s[3 * pitch]) - 3 * dsp) +
                       abs((t0 - (int)t[3 * pitch]) - 3 * dtp) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 2;
        }
    }
    if (max_samples_pos == 3) {
        return 3;
    }

    const int transition = sd_sum << DF_Q_THRESH_SHIFT;
    // dist = 4
    if (transition > q_thresh * q_first[0]) {
        return 3;
    }
    end_dir_thresh = (side_thresh * 4) >> 4;
    if (max_samples_neg >= 4) {
        const int v = (abs((sm1 - (int)s[-5 * pitch]) - 4 * dsm) +
                       abs((tm1 - (int)t[-5 * pitch]) - 4 * dtm) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 3;
        }
    }
    {
        const int v = (abs((s0 - (int)s[4 * pitch]) - 4 * dsp) +
                       abs((t0 - (int)t[4 * pitch]) - 4 * dtp) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 3;
        }
    }
    if (max_samples_pos <= 4) {
        return 4;
    }

    // dist = 6
    if (transition > q_thresh * q_first[2]) {
        return 4;
    }
    end_dir_thresh = (side_thresh * 6) >> 4;
    if (max_samples_neg >= 6) {
        const int v = (abs((sm1 - (int)s[-7 * pitch]) - 6 * dsm) +
                       abs((tm1 - (int)t[-7 * pitch]) - 6 * dtm) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 4;
        }
    }
    {
        const int v = (abs((s0 - (int)s[6 * pitch]) - 6 * dsp) +
                       abs((t0 - (int)t[6 * pitch]) - 6 * dtp) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 4;
        }
    }
    if (max_samples_pos <= 6) {
        return 6;
    }

    // dist = 8 (uses offset 7)
    if (transition > q_thresh * q_first[4]) {
        return 6;
    }
    end_dir_thresh = (side_thresh * 8) >> 4;
    if (max_samples_neg >= 7) {
        const int v = (abs((sm1 - (int)s[-8 * pitch]) - 7 * dsm) +
                       abs((tm1 - (int)t[-8 * pitch]) - 7 * dtm) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 6;
        }
    }
    {
        const int v = (abs((s0 - (int)s[7 * pitch]) - 7 * dsp) +
                       abs((t0 - (int)t[7 * pitch]) - 7 * dtp) + 1) >>
            1;
        if (v > end_dir_thresh) {
            return 6;
        }
    }
    return MAX_DBL_FLT_LEN;
}

static inline int32x4_t lpf_calc_delta_m2_neon(int32x4_t p1, int32x4_t p0, int32x4_t q0, int32x4_t q1,
                                               int q_threshold, int width) {
    int32x4_t d0       = vsubq_s32(q0, p0);
    int32x4_t d1       = vsubq_s32(q1, p1);
    int32x4_t delta_m2 = vshlq_n_s32(vsubq_s32(vaddq_s32(d0, vshlq_n_s32(d0, 1)), d1), 2);
    int       q_clamp  = q_threshold * q_thresh_mults[width - 1];
    return vminq_s32(vmaxq_s32(delta_m2, vdupq_n_s32(-q_clamp)), vdupq_n_s32(q_clamp));
}

static inline uint16x4_t lpf_add_clip_neon(int32x4_t pix, int32x4_t delta, int weight, int32x4_t zero,
                                           int32x4_t max_val) {
    int32x4_t adj = vrshrq_n_s32(vmulq_n_s32(delta, weight), 3 + DF_SHIFT);
    int32x4_t res = vminq_s32(vmaxq_s32(vaddq_s32(pix, adj), zero), max_val);
    return vmovn_u32(vreinterpretq_u32_s32(res));
}

static inline uint16x4_t lpf_sub_clip_neon(int32x4_t pix, int32x4_t delta, int weight, int32x4_t zero,
                                           int32x4_t max_val) {
    int32x4_t adj = vrshrq_n_s32(vmulq_n_s32(delta, weight), 3 + DF_SHIFT);
    int32x4_t res = vminq_s32(vmaxq_s32(vsubq_s32(pix, adj), zero), max_val);
    return vmovn_u32(vreinterpretq_u32_s32(res));
}

static inline void transpose_4x4_u16(uint16x4_t* a0, uint16x4_t* a1, uint16x4_t* a2, uint16x4_t* a3) {
    uint16x4_t t0 = vtrn1_u16(*a0, *a1);
    uint16x4_t t1 = vtrn2_u16(*a0, *a1);
    uint16x4_t t2 = vtrn1_u16(*a2, *a3);
    uint16x4_t t3 = vtrn2_u16(*a2, *a3);
    *a0           = vreinterpret_u16_u32(vtrn1_u32(vreinterpret_u32_u16(t0), vreinterpret_u32_u16(t2)));
    *a1           = vreinterpret_u16_u32(vtrn1_u32(vreinterpret_u32_u16(t1), vreinterpret_u32_u16(t3)));
    *a2           = vreinterpret_u16_u32(vtrn2_u32(vreinterpret_u32_u16(t0), vreinterpret_u32_u16(t2)));
    *a3           = vreinterpret_u16_u32(vtrn2_u32(vreinterpret_u32_u16(t1), vreinterpret_u32_u16(t3)));
}

void avm_highbd_lpf_horizontal_generic_neon(uint16_t* s, int pitch, int filt_width_neg, int filt_width_pos,
                                            const uint16_t* q_thresh, const uint16_t* side_thresh, int bd,
                                            int is_lossless_neg, int is_lossless_pos) {
    const int filt_neg = (filt_width_neg >> 1) - 1;
    const int filter =
        filt_choice_highbd_inline(s, pitch, filt_width_neg, filt_width_pos, *q_thresh, *side_thresh, s + 3);
    const int width_neg = filter < filt_neg ? filter : filt_neg;
    const int width_pos = filter;
    if (width_neg < 1 || width_pos < 1) {
        return;
    }

    const int       width   = width_neg > width_pos ? width_neg : width_pos;
    const int32x4_t p1      = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(s - 2 * pitch)));
    const int32x4_t p0      = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(s - pitch)));
    const int32x4_t q0      = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(s)));
    const int32x4_t q1      = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(s + pitch)));
    const int32x4_t delta   = lpf_calc_delta_m2_neon(p1, p0, q0, q1, *q_thresh, width);
    const int32x4_t zero    = vdupq_n_s32(0);
    const int32x4_t max_val = vdupq_n_s32((1 << bd) - 1);

    if (!is_lossless_neg) {
        const int32x4_t dneg = vmulq_n_s32(delta, w_mult[width_neg - 1]);
        vst1_u16(s - pitch, lpf_add_clip_neon(p0, dneg, width_neg, zero, max_val));
        if (width_neg >= 2) {
            vst1_u16(s - 2 * pitch, lpf_add_clip_neon(p1, dneg, width_neg - 1, zero, max_val));
            for (int i = 2; i < width_neg; ++i) {
                uint16_t* row = s - (i + 1) * pitch;
                int32x4_t pix = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(row)));
                vst1_u16(row, lpf_add_clip_neon(pix, dneg, width_neg - i, zero, max_val));
            }
        }
    }

    if (!is_lossless_pos) {
        const int32x4_t dpos = vmulq_n_s32(delta, w_mult[width_pos - 1]);
        vst1_u16(s, lpf_sub_clip_neon(q0, dpos, width_pos, zero, max_val));
        if (width_pos >= 2) {
            vst1_u16(s + pitch, lpf_sub_clip_neon(q1, dpos, width_pos - 1, zero, max_val));
            for (int i = 2; i < width_pos; ++i) {
                uint16_t* row = s + i * pitch;
                int32x4_t pix = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(row)));
                vst1_u16(row, lpf_sub_clip_neon(pix, dpos, width_pos - i, zero, max_val));
            }
        }
    }
}

static inline void lpf_vert_1col_update(uint16_t* base, int pitch, int32x4_t d, int weight, int sub, int32x4_t zero,
                                        int32x4_t max_val) {
    uint16x4_t v = vdup_n_u16(0);
    v            = vset_lane_u16(base[0], v, 0);
    v            = vset_lane_u16(base[pitch], v, 1);
    v            = vset_lane_u16(base[2 * pitch], v, 2);
    v            = vset_lane_u16(base[3 * pitch], v, 3);
    int32x4_t  p = vreinterpretq_s32_u32(vmovl_u16(v));
    uint16x4_t r = sub ? lpf_sub_clip_neon(p, d, weight, zero, max_val)
                       : lpf_add_clip_neon(p, d, weight, zero, max_val);
    base[0]         = vget_lane_u16(r, 0);
    base[pitch]     = vget_lane_u16(r, 1);
    base[2 * pitch] = vget_lane_u16(r, 2);
    base[3 * pitch] = vget_lane_u16(r, 3);
}

static inline void lpf_vert_2col_update(uint16_t* base, int pitch, int32x4_t d, int w0, int w1, int sub,
                                        int32x4_t zero, int32x4_t max_val) {
    uint32x4_t rows = vdupq_n_u32(0);
    rows            = vld1q_lane_u32((const uint32_t*)(base), rows, 0);
    rows            = vld1q_lane_u32((const uint32_t*)(base + pitch), rows, 1);
    rows            = vld1q_lane_u32((const uint32_t*)(base + 2 * pitch), rows, 2);
    rows            = vld1q_lane_u32((const uint32_t*)(base + 3 * pitch), rows, 3);
    uint16x4x2_t uz = vuzp_u16(vget_low_u16(vreinterpretq_u16_u32(rows)), vget_high_u16(vreinterpretq_u16_u32(rows)));
    int32x4_t    c0 = vreinterpretq_s32_u32(vmovl_u16(uz.val[0]));
    int32x4_t    c1 = vreinterpretq_s32_u32(vmovl_u16(uz.val[1]));
    uint16x4_t   r0 = sub ? lpf_sub_clip_neon(c0, d, w0, zero, max_val) : lpf_add_clip_neon(c0, d, w0, zero, max_val);
    uint16x4_t   r1 = sub ? lpf_sub_clip_neon(c1, d, w1, zero, max_val) : lpf_add_clip_neon(c1, d, w1, zero, max_val);
    uint16x4x2_t zp = vzip_u16(r0, r1);
    uint32x4_t   out = vreinterpretq_u32_u16(vcombine_u16(zp.val[0], zp.val[1]));
    vst1q_lane_u32((uint32_t*)(base), out, 0);
    vst1q_lane_u32((uint32_t*)(base + pitch), out, 1);
    vst1q_lane_u32((uint32_t*)(base + 2 * pitch), out, 2);
    vst1q_lane_u32((uint32_t*)(base + 3 * pitch), out, 3);
}

static inline void lpf_vert_4col_update(uint16_t* base, int pitch, int32x4_t d, int w0, int w1, int w2, int w3,
                                        int sub, int32x4_t zero, int32x4_t max_val) {
    uint16x4_t c0 = vld1_u16(base);
    uint16x4_t c1 = vld1_u16(base + pitch);
    uint16x4_t c2 = vld1_u16(base + 2 * pitch);
    uint16x4_t c3 = vld1_u16(base + 3 * pitch);
    transpose_4x4_u16(&c0, &c1, &c2, &c3);
    c0 = sub ? lpf_sub_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c0)), d, w0, zero, max_val)
             : lpf_add_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c0)), d, w0, zero, max_val);
    c1 = sub ? lpf_sub_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c1)), d, w1, zero, max_val)
             : lpf_add_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c1)), d, w1, zero, max_val);
    c2 = sub ? lpf_sub_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c2)), d, w2, zero, max_val)
             : lpf_add_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c2)), d, w2, zero, max_val);
    c3 = sub ? lpf_sub_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c3)), d, w3, zero, max_val)
             : lpf_add_clip_neon(vreinterpretq_s32_u32(vmovl_u16(c3)), d, w3, zero, max_val);
    transpose_4x4_u16(&c0, &c1, &c2, &c3);
    vst1_u16(base, c0);
    vst1_u16(base + pitch, c1);
    vst1_u16(base + 2 * pitch, c2);
    vst1_u16(base + 3 * pitch, c3);
}

void avm_highbd_lpf_vertical_generic_neon(uint16_t* s, int pitch, int filt_width_neg, int filt_width_pos,
                                          const uint16_t* q_thresh, const uint16_t* side_thresh, int bd,
                                          int is_lossless_neg, int is_lossless_pos) {
    const int filt_neg = (filt_width_neg >> 1) - 1;
    const int filter =
        filt_choice_highbd_inline(s, 1, filt_width_neg, filt_width_pos, *q_thresh, *side_thresh, s + 3 * pitch);
    const int width_neg = filter < filt_neg ? filter : filt_neg;
    const int width_pos = filter;
    if (width_neg < 1 || width_pos < 1) {
        return;
    }

    const int  width = width_neg > width_pos ? width_neg : width_pos;
    uint16x4_t r0    = vld1_u16(s - 2);
    uint16x4_t r1    = vld1_u16(s + pitch - 2);
    uint16x4_t r2    = vld1_u16(s + 2 * pitch - 2);
    uint16x4_t r3    = vld1_u16(s + 3 * pitch - 2);
    transpose_4x4_u16(&r0, &r1, &r2, &r3);

    const int32x4_t p1      = vreinterpretq_s32_u32(vmovl_u16(r0));
    const int32x4_t p0      = vreinterpretq_s32_u32(vmovl_u16(r1));
    const int32x4_t q0      = vreinterpretq_s32_u32(vmovl_u16(r2));
    const int32x4_t q1      = vreinterpretq_s32_u32(vmovl_u16(r3));
    const int32x4_t delta   = lpf_calc_delta_m2_neon(p1, p0, q0, q1, *q_thresh, width);
    const int32x4_t zero    = vdupq_n_s32(0);
    const int32x4_t max_val = vdupq_n_s32((1 << bd) - 1);

    int32x4_t dneg = vdupq_n_s32(0);
    if (!is_lossless_neg) {
        dneg = vmulq_n_s32(delta, w_mult[width_neg - 1]);
        r1   = lpf_add_clip_neon(p0, dneg, width_neg, zero, max_val);
        if (width_neg >= 2) {
            r0 = lpf_add_clip_neon(p1, dneg, width_neg - 1, zero, max_val);
        }
    }

    int32x4_t dpos = vdupq_n_s32(0);
    if (!is_lossless_pos) {
        dpos = vmulq_n_s32(delta, w_mult[width_pos - 1]);
        r2   = lpf_sub_clip_neon(q0, dpos, width_pos, zero, max_val);
        if (width_pos >= 2) {
            r3 = lpf_sub_clip_neon(q1, dpos, width_pos - 1, zero, max_val);
        }
    }

    transpose_4x4_u16(&r0, &r1, &r2, &r3);
    vst1_u16(s - 2, r0);
    vst1_u16(s + pitch - 2, r1);
    vst1_u16(s + 2 * pitch - 2, r2);
    vst1_u16(s + 3 * pitch - 2, r3);

    if (!is_lossless_neg && width_neg > 2) {
        if (width_neg == 3) {
            lpf_vert_1col_update(s - 3, pitch, dneg, 1, 0, zero, max_val);
        } else if (width_neg == 4) {
            lpf_vert_2col_update(s - 4, pitch, dneg, 1, 2, 0, zero, max_val);
        } else if (width_neg == 6) {
            lpf_vert_4col_update(s - 6, pitch, dneg, 1, 2, 3, 4, 0, zero, max_val);
        } else if (width_neg == 8) {
            lpf_vert_4col_update(s - 6, pitch, dneg, 3, 4, 5, 6, 0, zero, max_val);
            lpf_vert_2col_update(s - 8, pitch, dneg, 1, 2, 0, zero, max_val);
        } else {
            for (int i = 2; i < width_neg; ++i) {
                lpf_vert_1col_update(s - (i + 1), pitch, dneg, width_neg - i, 0, zero, max_val);
            }
        }
    }

    if (!is_lossless_pos && width_pos > 2) {
        if (width_pos == 3) {
            lpf_vert_1col_update(s + 2, pitch, dpos, 1, 1, zero, max_val);
        } else if (width_pos == 4) {
            lpf_vert_2col_update(s + 2, pitch, dpos, 2, 1, 1, zero, max_val);
        } else if (width_pos == 6) {
            lpf_vert_4col_update(s + 2, pitch, dpos, 4, 3, 2, 1, 1, zero, max_val);
        } else if (width_pos == 8) {
            lpf_vert_4col_update(s + 2, pitch, dpos, 6, 5, 4, 3, 1, zero, max_val);
            lpf_vert_2col_update(s + 6, pitch, dpos, 2, 1, 1, zero, max_val);
        } else {
            for (int i = 2; i < width_pos; ++i) {
                lpf_vert_1col_update(s + i, pitch, dpos, width_pos - i, 1, zero, max_val);
            }
        }
    }
}
