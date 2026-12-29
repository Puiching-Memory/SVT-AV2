/*
 * Copyright (c) 2026, Alliance for Open Media. All rights reserved.
 *
 * This source code is subject to the terms of the BSD 2 Clause License and
 * the Alliance for Open Media Patent License 1.0. If the BSD 2 Clause License
 * was not distributed with this source code in the LICENSE file, you can
 * obtain it at https://www.aomedia.org/license/software-license. If the Alliance
 * for Open Media Patent License 1.0 was not distributed with this source code in
 * the PATENTS file, you can obtain it at https://www.aomedia.org/license/patent-license.
 */

#include <arm_neon.h>
#include <assert.h>
#include <pthread.h>
#include <stdint.h>

#include "config/av2_rtcd.h"
#include "avm_ports/mem.h"
#include "av2/common/av2_txfm.h"
#include "av2/common/common_data.h"
#include "av2/common/idct.h"
#include "av2/common/txb_common.h"

extern void svt_itx_prep_input_asm(const int32_t* input, int16_t* dst, int count, int sqrt2);
extern void svt_itx_transpose_s16_asm(const int16_t* src, int16_t* dst, int rows, int cols);
extern void svt_itx1d_idtx_asm(const int16_t* src, int16_t* dst, int size, int line, int shift, int coef_min,
                               int coef_max, int scale);
extern void svt_itx1d_dct2_4_asm(const int16_t* src, int16_t* dst, int line, int shift, int coef_min, int coef_max);
extern void svt_itx1d_dct2_8_asm(const int16_t* src, int16_t* dst, int line, int shift, int coef_min, int coef_max);
extern void svt_itx1d_dct2_16_asm(const int16_t* src, int16_t* dst, const int16_t* odd8x8, const int16_t* ev4x4,
                                  int line, int shift, int coef_min, int coef_max);
extern void svt_itx1d_dct2_32_asm(const int16_t* src, int16_t* dst, const int16_t* odd16x16, const int16_t* ev8x8,
                                  const int16_t* ev4x4, int line, int shift, int coef_min, int coef_max);
extern void svt_itx1d_mat_asm(const int16_t* src, int16_t* dst, const int16_t* mat, int n, int line, int shift,
                              int coef_min, int coef_max);
extern void svt_itx_add_lbd_asm(const int16_t* res, uint8_t* dest, int stride, int width, int height, int dbl_x,
                                int dbl_y);

// Compact int16_t sub-matrices derived once from AVM's authoritative tx_kernel_* tables.
static DECLARE_ALIGNED(16, int16_t, g_dct16_odd[8 * 8]);
static DECLARE_ALIGNED(16, int16_t, g_dct16_ev4[4 * 4]);
static DECLARE_ALIGNED(16, int16_t, g_dct32_odd[16 * 16]);
static DECLARE_ALIGNED(16, int16_t, g_dct32_ev8[8 * 8]);
static DECLARE_ALIGNED(16, int16_t, g_dct32_ev4[4 * 4]);

// Generic 1D matrices indexed by [tx_type - 2]: 0=ADST(DST7), 1=FDST(DCT8), 2=DDTX, 3=FDDT
static DECLARE_ALIGNED(16, int16_t, g_mat4[4][4 * 4]);
static DECLARE_ALIGNED(16, int16_t, g_mat8[4][8 * 8]);
static DECLARE_ALIGNED(16, int16_t, g_mat16[4][16 * 16]);

static pthread_once_t g_itx_tables_once = PTHREAD_ONCE_INIT;

static void init_itx_tables_once(void) {
    // DCT2-16 odd (rows 1,3,...,15, cols 0..7) and even-4 (rows 2,6,10,14, cols 0..3)
    for (int m = 0; m < 8; ++m) {
        for (int k = 0; k < 8; ++k) {
            g_dct16_odd[m * 8 + k] = (int16_t)tx_kernel_dct2_size16[INV_TXFM][2 * m + 1][k];
        }
    }
    for (int m = 0; m < 4; ++m) {
        for (int k = 0; k < 4; ++k) {
            g_dct16_ev4[m * 4 + k] = (int16_t)tx_kernel_dct2_size16[INV_TXFM][4 * m + 2][k];
        }
    }

    // DCT2-32 odd (rows 1,3,...,31, cols 0..15), even-8 (rows 2,6,...,30, cols 0..7), even-4 (rows 4,12,20,28, cols 0..3)
    for (int m = 0; m < 16; ++m) {
        for (int k = 0; k < 16; ++k) {
            g_dct32_odd[m * 16 + k] = (int16_t)tx_kernel_dct2_size32[INV_TXFM][2 * m + 1][k];
        }
    }
    for (int m = 0; m < 8; ++m) {
        for (int k = 0; k < 8; ++k) {
            g_dct32_ev8[m * 8 + k] = (int16_t)tx_kernel_dct2_size32[INV_TXFM][4 * m + 2][k];
        }
    }
    for (int m = 0; m < 4; ++m) {
        for (int k = 0; k < 4; ++k) {
            g_dct32_ev4[m * 4 + k] = (int16_t)tx_kernel_dct2_size32[INV_TXFM][8 * m + 4][k];
        }
    }

    // Size 4: ADST, FDST, DDTX, FDDT (flipped DDTX)
    for (int r = 0; r < 4; ++r) {
        for (int c = 0; c < 4; ++c) {
            g_mat4[0][r * 4 + c] = (int16_t)tx_kernel_adst_size4[INV_TXFM][r][c];
            g_mat4[1][r * 4 + c] = (int16_t)tx_kernel_fdst_size4[INV_TXFM][r][c];
            g_mat4[2][r * 4 + c] = (int16_t)tx_kernel_ddtx_size4[INV_TXFM][r][c];
            g_mat4[3][r * 4 + c] = (int16_t)tx_kernel_ddtx_size4[INV_TXFM][r][3 - c];
        }
    }
    // Size 8
    for (int r = 0; r < 8; ++r) {
        for (int c = 0; c < 8; ++c) {
            g_mat8[0][r * 8 + c] = (int16_t)tx_kernel_adst_size8[INV_TXFM][r][c];
            g_mat8[1][r * 8 + c] = (int16_t)tx_kernel_fdst_size8[INV_TXFM][r][c];
            g_mat8[2][r * 8 + c] = (int16_t)tx_kernel_ddtx_size8[INV_TXFM][r][c];
            g_mat8[3][r * 8 + c] = (int16_t)tx_kernel_ddtx_size8[INV_TXFM][r][7 - c];
        }
    }
    // Size 16
    for (int r = 0; r < 16; ++r) {
        for (int c = 0; c < 16; ++c) {
            g_mat16[0][r * 16 + c] = (int16_t)tx_kernel_adst_size16[INV_TXFM][r][c];
            g_mat16[1][r * 16 + c] = (int16_t)tx_kernel_fdst_size16[INV_TXFM][r][c];
            g_mat16[2][r * 16 + c] = (int16_t)tx_kernel_ddtx_size16[INV_TXFM][r][c];
            g_mat16[3][r * 16 + c] = (int16_t)tx_kernel_ddtx_size16[INV_TXFM][r][15 - c];
        }
    }
}

static inline void inv_txfm_1d_neon(const int16_t* src, int16_t* dst, int size, int line, int shift, int coef_min,
                                    int coef_max, int tx_type) {
    static const int kIdtxScale[4] = {128, 181, 256, 362};
    if (tx_type == DCT2) {
        switch (size) {
        case 4:
            svt_itx1d_dct2_4_asm(src, dst, line, shift, coef_min, coef_max);
            return;
        case 8:
            svt_itx1d_dct2_8_asm(src, dst, line, shift, coef_min, coef_max);
            return;
        case 16:
            svt_itx1d_dct2_16_asm(src, dst, g_dct16_odd, g_dct16_ev4, line, shift, coef_min, coef_max);
            return;
        case 32:
            svt_itx1d_dct2_32_asm(src, dst, g_dct32_odd, g_dct32_ev8, g_dct32_ev4, line, shift, coef_min, coef_max);
            return;
        default:
            assert(0);
            return;
        }
    }
    if (tx_type == IDT) {
        const int idx = (size == 4) ? 0 : (size == 8) ? 1 : (size == 16) ? 2 : 3;
        svt_itx1d_idtx_asm(src, dst, size, line, shift, coef_min, coef_max, kIdtxScale[idx]);
        return;
    }
    const int mat_idx = tx_type - 2; // DST7=2, DCT8=3, DDTX=4, FDDT=5
    assert(mat_idx >= 0 && mat_idx < 4);
    switch (size) {
    case 4:
        svt_itx1d_mat_asm(src, dst, g_mat4[mat_idx], 4, line, shift, coef_min, coef_max);
        return;
    case 8:
        svt_itx1d_mat_asm(src, dst, g_mat8[mat_idx], 8, line, shift, coef_min, coef_max);
        return;
    case 16:
        svt_itx1d_mat_asm(src, dst, g_mat16[mat_idx], 16, line, shift, coef_min, coef_max);
        return;
    default:
        assert(0);
        return;
    }
}

static inline void inv_txfm_8bit_core_neon(const tran_low_t* input, int16_t* buf0, int* out_w, int* out_h, int* out_txw,
                                           int* out_txh, const TxfmParam* txfm_param) {
    pthread_once(&g_itx_tables_once, init_itx_tables_once);

    const TX_SIZE         tx_size         = txfm_param->tx_size;
    const PRIMARY_TX_TYPE primary_tx_type = txfm_param->primary_tx_type;
    const int             txw             = tx_size_wide[tx_size];
    const int             txh             = tx_size_high[tx_size];
    const int             width           = AVMMIN(MAX_TX_SIZE >> 1, txw);
    const int             height          = AVMMIN(MAX_TX_SIZE >> 1, txh);

    int tx_type_row = g_hor_tx_type[primary_tx_type];
    int tx_type_col = g_ver_tx_type[primary_tx_type];
    if (txfm_param->use_ddt) {
        const int use_ddt_row = (width == 4 && REPLACE_ADST4) || (width == 8 && REPLACE_ADST8) ||
            (width == 16 && REPLACE_ADST16);
        if (use_ddt_row && (tx_type_row == DST7 || tx_type_row == DCT8)) {
            tx_type_row = (tx_type_row == DST7) ? DDTX : FDDT;
        }
        const int use_ddt_col = (height == 4 && REPLACE_ADST4) || (height == 8 && REPLACE_ADST8) ||
            (height == 16 && REPLACE_ADST16);
        if (use_ddt_col && (tx_type_col == DST7 || tx_type_col == DCT8)) {
            tx_type_col = (tx_type_col == DST7) ? DDTX : FDDT;
        }
    }

    const int sqrt2     = (tx_size_wide_log2[tx_size] + tx_size_high_log2[tx_size]) & 1;
    const int shift_1st = inv_tx_shift[tx_size][0];
    const int shift_2nd = inv_tx_shift[tx_size][1];

    DECLARE_ALIGNED(16, int16_t, buf1[1024]);

    // 1. Scale (optional 1/sqrt(2)) + clamp int32 -> int16 [-32768, 32767]
    svt_itx_prep_input_asm(input, buf0, width * height, sqrt2);

    // 2. Transpose [height][width] -> [width][height] for contiguous Pass 1
    svt_itx_transpose_s16_asm(buf0, buf1, height, width);

    // 3. Pass 1: 1D row transform along `width`, vectorized across `height` lines
    inv_txfm_1d_neon(buf1, buf0, width, height, shift_1st, -32768, 32767, tx_type_row);

    // 4. Transpose [width][height] -> [height][width] for contiguous Pass 2
    svt_itx_transpose_s16_asm(buf0, buf1, width, height);

    // 5. Pass 2: 1D col transform along `height`, vectorized across `width` lines
    //    Outputs row-major residuals clamped to [-256, 255] directly into buf0.
    inv_txfm_1d_neon(buf1, buf0, height, width, shift_2nd, -256, 255, tx_type_col);

    *out_w   = width;
    *out_h   = height;
    *out_txw = txw;
    *out_txh = txh;
}

static inline void add_res_row_u16_bd8_neon(const int16_t* res, uint16_t* dst, int width, int dup_x) {
    const int32x4_t vzero = vdupq_n_s32(0);
    const int32x4_t vmax  = vdupq_n_s32(255);
    if (!dup_x) {
        for (int x = 0; x < width; x += 4) {
            const int32x4_t r = vmovl_s16(vld1_s16(res + x));
            const int32x4_t d = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(dst + x)));
            const int32x4_t s = vminq_s32(vmaxq_s32(vaddq_s32(d, r), vzero), vmax);
            vst1_u16(dst + x, vqmovun_s32(s));
        }
    } else {
        for (int x = 0; x < width; x += 4) {
            const int16x4_t r4 = vld1_s16(res + x);
            const int32x4_t r0 = vmovl_s16(vzip1_s16(r4, r4));
            const int32x4_t r1 = vmovl_s16(vzip2_s16(r4, r4));
            const int32x4_t d0 = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(dst + 2 * x)));
            const int32x4_t d1 = vreinterpretq_s32_u32(vmovl_u16(vld1_u16(dst + 2 * x + 4)));
            vst1_u16(dst + 2 * x, vqmovun_s32(vminq_s32(vmaxq_s32(vaddq_s32(d0, r0), vzero), vmax)));
            vst1_u16(dst + 2 * x + 4, vqmovun_s32(vminq_s32(vmaxq_s32(vaddq_s32(d1, r1), vzero), vmax)));
        }
    }
}

void inv_txfm_neon(const tran_low_t* input, uint16_t* dest, int stride, const TxfmParam* txfm_param) {
    if (txfm_param->lossless || txfm_param->bd != 8) {
        inv_txfm_c(input, dest, stride, txfm_param);
        return;
    }

    DECLARE_ALIGNED(16, int16_t, buf0[1024]);
    int width, height, txw, txh;
    inv_txfm_8bit_core_neon(input, buf0, &width, &height, &txw, &txh, txfm_param);

    const int dup_x = width < txw;
    const int dup_y = height < txh;
    if (!dup_y) {
        for (int y = 0; y < height; ++y) {
            add_res_row_u16_bd8_neon(buf0 + y * width, dest + y * stride, width, dup_x);
        }
    } else {
        for (int y = 0; y < height; ++y) {
            const int16_t* const row = buf0 + y * width;
            add_res_row_u16_bd8_neon(row, dest + (2 * y) * stride, width, dup_x);
            add_res_row_u16_bd8_neon(row, dest + (2 * y + 1) * stride, width, dup_x);
        }
    }
}

void inv_txfm_lbd_neon(const tran_low_t* input, uint8_t* dest, int stride, const TxfmParam* txfm_param) {
    if (txfm_param->lossless) {
        assert(txfm_param->primary_tx_type == DCT_DCT);
        av2_iwht4x4_add_lbd(input, dest, stride, txfm_param->eob, txfm_param->bd);
        return;
    }

    DECLARE_ALIGNED(16, int16_t, buf0[1024]);
    int width, height, txw, txh;
    inv_txfm_8bit_core_neon(input, buf0, &width, &height, &txw, &txh, txfm_param);

    // 6. Add residuals to 8-bit dest and clip [0, 255] (with 64-wide/tall doubling if needed)
    svt_itx_add_lbd_asm(buf0, dest, stride, width, height, width < txw, height < txh);
}

extern void svt_cctx_rotate_asm(int32_t* c1, int32_t* c2, int ncoeffs, int32_t cos_t, int32_t sin_t, int32_t min_val,
                                int32_t max_val);

void av2_fwd_cross_chroma_tx_block_neon(tran_low_t* coeff_c1, tran_low_t* coeff_c2, TX_SIZE tx_size, CctxType cctx_type,
                                        const int bd) {
    if (cctx_type == CCTX_NONE) {
        return;
    }
    const int     ncoeffs   = av2_get_max_eob(tx_size);
    const int     angle_idx = cctx_type - CCTX_START;
    const int     bit       = AVMMIN(8 + bd, 31);
    const int32_t min_val   = -(1 << (bit - 1));
    const int32_t max_val   = (1 << (bit - 1)) - 1;
    svt_cctx_rotate_asm(
        (int32_t*)coeff_c1, (int32_t*)coeff_c2, ncoeffs, cctx_mtx[angle_idx][0], cctx_mtx[angle_idx][1], min_val, max_val);
}

void av2_inv_cross_chroma_tx_block_neon(tran_low_t* dqcoeff_c1, tran_low_t* dqcoeff_c2, TX_SIZE tx_size,
                                        CctxType cctx_type, const int bd) {
    if (cctx_type == CCTX_NONE) {
        return;
    }
    const int     ncoeffs   = av2_get_max_eob(tx_size);
    const int     angle_idx = cctx_type - CCTX_START;
    const int     bit       = AVMMIN(8 + bd, 31);
    const int32_t min_val   = -(1 << (bit - 1));
    const int32_t max_val   = (1 << (bit - 1)) - 1;
    svt_cctx_rotate_asm((int32_t*)dqcoeff_c1,
                        (int32_t*)dqcoeff_c2,
                        ncoeffs,
                        cctx_mtx[angle_idx][0],
                        -cctx_mtx[angle_idx][1],
                        min_val,
                        max_val);
}
