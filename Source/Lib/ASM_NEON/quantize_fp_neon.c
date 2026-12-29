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

#include <stdint.h>

#include "aom_dsp_rtcd.h"
#include "config/av2_rtcd.h"
#include "avm_dsp/avm_dsp_common.h"
#include "avm_ports/mem.h"

extern void svt_highbd_quantize_fp_asm(const tran_low_t* coeff_ptr, tran_low_t* qcoeff_ptr, tran_low_t* dqcoeff_ptr,
                                       const int16_t* iscan, uint16_t* eob_ptr, const int64_t* meta);
extern void svt_highbd_quantize_b_asm(const tran_low_t* coeff_ptr, tran_low_t* qcoeff_ptr, tran_low_t* dqcoeff_ptr,
                                      const int16_t* iscan, uint16_t* eob_ptr, const int64_t* meta);

void av2_highbd_quantize_fp_neon(const tran_low_t* coeff_ptr, intptr_t n_coeffs, const int32_t* zbin_ptr,
                                 const int32_t* round_ptr, const int32_t* quant_ptr, const int32_t* quant_shift_ptr,
                                 tran_low_t* qcoeff_ptr, tran_low_t* dqcoeff_ptr, const int32_t* dequant_ptr,
                                 uint16_t* eob_ptr, const int16_t* scan, const int16_t* iscan, int16_t log_scale,
                                 int use_tcq_deadzone_boost) {
    if (n_coeffs < 4 || (n_coeffs & 3) != 0 || log_scale < 0 || log_scale > 2 || dequant_ptr[0] <= 0 ||
        dequant_ptr[1] <= 0) {
        av2_highbd_quantize_fp_c(coeff_ptr,
                                 n_coeffs,
                                 zbin_ptr,
                                 round_ptr,
                                 quant_ptr,
                                 quant_shift_ptr,
                                 qcoeff_ptr,
                                 dqcoeff_ptr,
                                 dequant_ptr,
                                 eob_ptr,
                                 scan,
                                 iscan,
                                 log_scale,
                                 use_tcq_deadzone_boost);
        return;
    }

    const int64_t abs_scale     = (use_tcq_deadzone_boost == 1) ? 9 : 1;
    const int64_t dequant_scale = (use_tcq_deadzone_boost == 1) ? 10 : 1;
    const int64_t denom         = abs_scale << (1 + log_scale + QUANT_TABLE_BITS);
    const int64_t dz_min_dc     = (dequant_scale * (int64_t)dequant_ptr[0] + denom - 1) / denom;
    const int64_t dz_min_ac     = (dequant_scale * (int64_t)dequant_ptr[1] + denom - 1) / denom;

    const int64_t meta[11] = {
        (int64_t)n_coeffs,
        (int64_t)ROUND_POWER_OF_TWO(round_ptr[0], log_scale),
        (int64_t)ROUND_POWER_OF_TWO(round_ptr[1], log_scale),
        (int64_t)quant_ptr[0],
        (int64_t)quant_ptr[1],
        (int64_t)dequant_ptr[0],
        (int64_t)dequant_ptr[1],
        dz_min_dc,
        dz_min_ac,
        (int64_t)-(16 - log_scale + QUANT_FP_BITS),
        (int64_t)-log_scale,
    };

    svt_highbd_quantize_fp_asm(coeff_ptr, qcoeff_ptr, dqcoeff_ptr, iscan, eob_ptr, meta);
}

void avm_highbd_quantize_b_neon(int use_tcq_deadzone_boost, const tran_low_t* coeff_ptr, intptr_t n_coeffs,
                                const int32_t* zbin_ptr, const int32_t* round_ptr, const int32_t* quant_ptr,
                                const int32_t* quant_shift_ptr, tran_low_t* qcoeff_ptr, tran_low_t* dqcoeff_ptr,
                                const int32_t* dequant_ptr, uint16_t* eob_ptr, const int16_t* scan,
                                const int16_t* iscan, const int log_scale) {
    if (n_coeffs < 4 || (n_coeffs & 3) != 0 || log_scale < 0 || log_scale > 2 || dequant_ptr[0] < 0 ||
        dequant_ptr[1] < 0) {
        avm_highbd_quantize_b_c(use_tcq_deadzone_boost,
                                coeff_ptr,
                                n_coeffs,
                                zbin_ptr,
                                round_ptr,
                                quant_ptr,
                                quant_shift_ptr,
                                qcoeff_ptr,
                                dqcoeff_ptr,
                                dequant_ptr,
                                eob_ptr,
                                scan,
                                iscan,
                                log_scale);
        return;
    }

    const int64_t zbin_dc = (int64_t)ROUND_POWER_OF_TWO(zbin_ptr[0], log_scale);
    const int64_t zbin_ac = (int64_t)ROUND_POWER_OF_TWO(zbin_ptr[1], log_scale);
    if (zbin_dc <= 0 || zbin_ac <= 0) {
        avm_highbd_quantize_b_c(use_tcq_deadzone_boost,
                                coeff_ptr,
                                n_coeffs,
                                zbin_ptr,
                                round_ptr,
                                quant_ptr,
                                quant_shift_ptr,
                                qcoeff_ptr,
                                dqcoeff_ptr,
                                dequant_ptr,
                                eob_ptr,
                                scan,
                                iscan,
                                log_scale);
        return;
    }

    const int64_t meta[13] = {
        (int64_t)n_coeffs,
        zbin_dc,
        zbin_ac,
        (int64_t)ROUND_POWER_OF_TWO(round_ptr[0], log_scale),
        (int64_t)ROUND_POWER_OF_TWO(round_ptr[1], log_scale),
        (int64_t)quant_ptr[0],
        (int64_t)quant_ptr[1],
        (int64_t)quant_shift_ptr[0],
        (int64_t)quant_shift_ptr[1],
        (int64_t)dequant_ptr[0],
        (int64_t)dequant_ptr[1],
        (int64_t)-(16 - log_scale + AVM_QM_BITS),
        (int64_t)-log_scale,
    };

    svt_highbd_quantize_b_asm(coeff_ptr, qcoeff_ptr, dqcoeff_ptr, iscan, eob_ptr, meta);
}
