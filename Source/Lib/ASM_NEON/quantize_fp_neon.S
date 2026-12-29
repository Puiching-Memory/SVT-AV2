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

    .arch armv8.2-a
    .text

// ============================================================================
// void svt_highbd_quantize_fp_qm_asm(
//     const int32_t* coeff_ptr,   // x0
//     int32_t* qcoeff_ptr,        // x1
//     int32_t* dqcoeff_ptr,       // x2
//     const int16_t* iscan,       // x3
//     const uint8_t* qm_ptr,      // x4
//     const uint8_t* iqm_ptr,     // x5
//     uint16_t* eob_ptr,          // x6
//     const int64_t* meta)        // x7
//
// Sequential 4-wide AArch64 NEON quantization with QM/IQM matrices, exact 64-bit
// intermediates (umull/umull2), and 3-instruction all-zero / deadzone fast skips.
// 100% bit-exact with highbd_quantize_fp_helper_c() for count >= 4, count % 4 == 0.
//
// meta layout (int64_t[12]):
//   [0]  count (multiple of 4, >= 4)
//   [1]  round_dc = ROUND_POWER_OF_TWO(round_ptr[0], log_scale)
//   [2]  round_ac = ROUND_POWER_OF_TWO(round_ptr[1], log_scale)
//   [3]  quant_dc = quant_ptr[0]
//   [4]  quant_ac = quant_ptr[1]
//   [5]  dequant_dc = dequant_ptr[0]
//   [6]  dequant_ac = dequant_ptr[1]
//   [7]  dz_thresh_dc = dequant_ptr_scale * ((int64_t)dequant_ptr[0] << (4 - log_scale))
//   [8]  dz_thresh_ac = dequant_ptr_scale * ((int64_t)dequant_ptr[1] << (4 - log_scale))
//   [9]  abs_scale_x8 = abs_coeff_scale << 3  (8 or 72)
//   [10] neg_qshift = -(25 - log_scale)       (-25, -24, or -23)
//   [11] neg_log_scale = -log_scale           (0, -1, or -2)
// ============================================================================
    .p2align 5
    .global svt_highbd_quantize_fp_qm_asm
    .hidden svt_highbd_quantize_fp_qm_asm
    .type svt_highbd_quantize_fp_qm_asm, %function
svt_highbd_quantize_fp_qm_asm:
    // Leaf function using only caller-saved registers x0..x17 and v0..v7, v16..v31.
    ldr     x8,  [x7, #0]           // count
    ldr     w9,  [x7, #8]           // round_dc
    ldr     w10, [x7, #16]          // round_ac
    ldr     w11, [x7, #24]          // quant_dc
    ldr     w12, [x7, #32]          // quant_ac
    ldr     w13, [x7, #40]          // dequant_dc
    ldr     w14, [x7, #48]          // dequant_ac

    // Build initial DC+3*AC vectors for rc = 0..3:
    //   v20 = round, v21 = quant, v22 = dequant, v23 = dz_lo (dc,ac), v24 = dz_hi (ac,ac)
    dup     v20.4s, w10
    ins     v20.s[0], w9
    dup     v21.4s, w12
    ins     v21.s[0], w11
    dup     v22.4s, w14
    ins     v22.s[0], w13

    ldr     x15, [x7, #56]          // dz_thresh_dc
    ldr     x16, [x7, #64]          // dz_thresh_ac
    dup     v24.2d, x16             // dz_hi = {ac, ac}
    mov     v23.16b, v24.16b
    ins     v23.d[0], x15           // dz_lo = {dc, ac}

    // Constants
    ldr     w15, [x7, #72]          // abs_scale_x8
    dup     v25.4s, w15
    ldr     x15, [x7, #80]          // neg_qshift
    dup     v26.2d, x15
    ldr     x15, [x7, #88]          // neg_log_scale
    dup     v27.2d, x15
    movi    v28.4s, #16             // (1 << (AVM_QM_BITS - 1)) = 16
    mov     x15, #4                 // (1 << (QUANT_TABLE_BITS - 1)) = 4
    dup     v29.2d, x15
    movi    v30.4s, #1              // +1 for iscan+1
    movi    v31.4s, #0              // running max_eob

    // ---- Process first 4 coefficients (rc = 0..3, with lane 0 = DC) ----
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lq_dc_zero

    ldr     q0, [x0]                // coeff[0..3]
    sshr    v1.4s, v0.4s, #31       // sign
    abs     v2.4s, v0.4s            // abs_coeff
    ldr     s3, [x4]                // qm_ptr[0..3]
    uxtl    v3.8h, v3.8b
    uxtl    v3.4s, v3.4h            // wt

    mul     v5.4s, v3.4s, v25.4s    // wt * abs_scale_x8
    umull   v6.2d, v2.2s, v5.2s
    umull2  v7.2d, v2.4s, v5.4s
    cmhs    v6.2d, v6.2d, v23.2d
    cmhs    v7.2d, v7.2d, v24.2d
    uzp1    v5.4s, v6.4s, v7.4s     // dz_mask

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lq_dc_zero

    ldr     s4, [x5]                // iqm_ptr[0..3]
    uxtl    v4.8h, v4.8b
    uxtl    v4.4s, v4.4h            // iwt

    add     v6.4s, v2.4s, v20.4s    // tmp = abs_coeff + round
    mul     v7.4s, v21.4s, v3.4s    // quant * wt
    umull   v16.2d, v6.2s, v7.2s
    umull2  v17.2d, v6.4s, v7.4s
    ushl    v16.2d, v16.2d, v26.2d
    ushl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b  // abs_qcoeff

    eor     v7.16b, v6.16b, v1.16b
    sub     v7.4s, v7.4s, v1.4s
    str     q7, [x1]

    mov     v16.16b, v28.16b
    mla     v16.4s, v22.4s, v4.4s
    ushr    v16.4s, v16.4s, #5      // dequant
    umull   v17.2d, v6.2s, v16.2s
    umull2  v18.2d, v6.4s, v16.4s
    add     v17.2d, v17.2d, v29.2d
    add     v18.2d, v18.2d, v29.2d
    ushr    v17.2d, v17.2d, #3
    ushr    v18.2d, v18.2d, #3
    ushl    v17.2d, v17.2d, v27.2d
    ushl    v18.2d, v18.2d, v27.2d
    uzp1    v16.4s, v17.4s, v18.4s  // abs_dqcoeff

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s
    b       .Lq_ac_prep

.Lq_dc_zero:
    stp     xzr, xzr, [x1]
    stp     xzr, xzr, [x2]

.Lq_ac_prep:
    subs    x8, x8, #4
    b.le    .Lq_done

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8
    add     x4, x4, #4
    add     x5, x5, #4

    // Switch lane 0 from DC to AC for all remaining coefficients (rc >= 4)
    dup     v20.4s, w10             // round_ac
    dup     v21.4s, w12             // quant_ac
    dup     v22.4s, w14             // dequant_ac
    mov     v23.16b, v24.16b        // dz_thresh_ac

// ---- Main AC loop: 4 coefficients per iteration ----
    .p2align 4
.Lq_ac_loop:
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lq_ac_zero

    ldr     q0, [x0]
    sshr    v1.4s, v0.4s, #31
    abs     v2.4s, v0.4s
    ldr     s3, [x4]
    uxtl    v3.8h, v3.8b
    uxtl    v3.4s, v3.4h

    mul     v5.4s, v3.4s, v25.4s
    umull   v6.2d, v2.2s, v5.2s
    umull2  v7.2d, v2.4s, v5.4s
    cmhs    v6.2d, v6.2d, v23.2d
    cmhs    v7.2d, v7.2d, v23.2d
    uzp1    v5.4s, v6.4s, v7.4s

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lq_ac_zero

    ldr     s4, [x5]
    uxtl    v4.8h, v4.8b
    uxtl    v4.4s, v4.4h

    add     v6.4s, v2.4s, v20.4s
    mul     v7.4s, v21.4s, v3.4s
    umull   v16.2d, v6.2s, v7.2s
    umull2  v17.2d, v6.4s, v7.4s
    ushl    v16.2d, v16.2d, v26.2d
    ushl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b

    eor     v7.16b, v6.16b, v1.16b
    sub     v7.4s, v7.4s, v1.4s
    str     q7, [x1]

    mov     v16.16b, v28.16b
    mla     v16.4s, v22.4s, v4.4s
    ushr    v16.4s, v16.4s, #5
    umull   v17.2d, v6.2s, v16.2s
    umull2  v18.2d, v6.4s, v16.4s
    add     v17.2d, v17.2d, v29.2d
    add     v18.2d, v18.2d, v29.2d
    ushr    v17.2d, v17.2d, #3
    ushr    v18.2d, v18.2d, #3
    ushl    v17.2d, v17.2d, v27.2d
    ushl    v18.2d, v18.2d, v27.2d
    uzp1    v16.4s, v17.4s, v18.4s

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8
    add     x4, x4, #4
    add     x5, x5, #4
    subs    x8, x8, #4
    b.gt    .Lq_ac_loop
    b       .Lq_done

.Lq_ac_zero:
    stp     xzr, xzr, [x1], #16
    stp     xzr, xzr, [x2], #16
    add     x0, x0, #16
    add     x3, x3, #8
    add     x4, x4, #4
    add     x5, x5, #4
    subs    x8, x8, #4
    b.gt    .Lq_ac_loop

.Lq_done:
    umaxv   s31, v31.4s
    fmov    w0, s31
    strh    w0, [x6]
    ret
    .size svt_highbd_quantize_fp_qm_asm, .-svt_highbd_quantize_fp_qm_asm


// ============================================================================
// void svt_highbd_quantize_fp_asm(
//     const int32_t* coeff_ptr,   // x0
//     int32_t* qcoeff_ptr,        // x1
//     int32_t* dqcoeff_ptr,       // x2
//     const int16_t* iscan,       // x3
//     uint16_t* eob_ptr,          // x4
//     const int64_t* meta)        // x5
//
// Sequential 4-wide AArch64 NEON quantization (no QM/IQM path, used by 8-bit
// default encoding), with exact 32-bit precomputed deadzone threshold, exact
// 64-bit umull quantize/dequantize, and 3-instruction all-zero / deadzone skips.
// 100% bit-exact with av2_highbd_quantize_fp_c() for count >= 4, count % 4 == 0.
//
// meta layout (int64_t[11]):
//   [0]  count (multiple of 4, >= 4)
//   [1]  round_dc
//   [2]  round_ac
//   [3]  quant_dc
//   [4]  quant_ac
//   [5]  dequant_dc
//   [6]  dequant_ac
//   [7]  dz_min_dc = ceil(dequant_scale * dequant_dc / (abs_scale << (4 + log_scale)))
//   [8]  dz_min_ac = ceil(dequant_scale * dequant_ac / (abs_scale << (4 + log_scale)))
//   [9]  neg_shift = -(16 - log_scale + QUANT_FP_BITS) = -(20 - log_scale)
//   [10] neg_log_scale = -log_scale
// ============================================================================
    .p2align 5
    .global svt_highbd_quantize_fp_asm
    .hidden svt_highbd_quantize_fp_asm
    .type svt_highbd_quantize_fp_asm, %function
svt_highbd_quantize_fp_asm:
    ldr     x8,  [x5, #0]           // count
    ldr     w9,  [x5, #8]           // round_dc
    ldr     w10, [x5, #16]          // round_ac
    ldr     w11, [x5, #24]          // quant_dc
    ldr     w12, [x5, #32]          // quant_ac
    ldr     w13, [x5, #40]          // dequant_dc
    ldr     w14, [x5, #48]          // dequant_ac
    ldr     w6,  [x5, #56]          // dz_min_dc
    ldr     w7,  [x5, #64]          // dz_min_ac

    // Initial DC+3*AC vectors for rc = 0..3
    dup     v20.4s, w10
    ins     v20.s[0], w9            // round
    dup     v21.4s, w12
    ins     v21.s[0], w11           // quant
    dup     v22.4s, w14
    ins     v22.s[0], w13           // dequant
    dup     v23.4s, w7
    ins     v23.s[0], w6            // dz_min

    ldr     x15, [x5, #72]          // neg_shift
    dup     v26.2d, x15
    ldr     x15, [x5, #80]          // neg_log_scale
    dup     v27.2d, x15
    mov     x15, #4                 // (1 << (QUANT_TABLE_BITS - 1)) = 4
    dup     v29.2d, x15
    movi    v30.4s, #1              // +1 for iscan+1
    movi    v31.4s, #0              // running max_eob

    // ---- rc = 0..3 (lane 0 = DC, lanes 1..3 = AC) ----
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lqf_dc_zero

    ldr     q0, [x0]
    sshr    v1.4s, v0.4s, #31       // sign
    abs     v2.4s, v0.4s            // abs_coeff
    cmhs    v5.4s, v2.4s, v23.4s    // abs_coeff >= dz_min (1 instruction!)

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lqf_dc_zero

    add     v6.4s, v2.4s, v20.4s    // tmp = abs_coeff + round
    umull   v16.2d, v6.2s, v21.2s
    umull2  v17.2d, v6.4s, v21.4s
    ushl    v16.2d, v16.2d, v26.2d
    ushl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b  // abs_qcoeff

    eor     v18.16b, v6.16b, v1.16b
    sub     v18.4s, v18.4s, v1.4s
    str     q18, [x1]

    umull   v16.2d, v6.2s, v22.2s
    umull2  v17.2d, v6.4s, v22.4s
    add     v16.2d, v16.2d, v29.2d
    add     v17.2d, v17.2d, v29.2d
    ushr    v16.2d, v16.2d, #3
    ushr    v17.2d, v17.2d, #3
    ushl    v16.2d, v16.2d, v27.2d
    ushl    v17.2d, v17.2d, v27.2d
    uzp1    v16.4s, v16.4s, v17.4s

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s
    b       .Lqf_ac_prep

.Lqf_dc_zero:
    stp     xzr, xzr, [x1]
    stp     xzr, xzr, [x2]

.Lqf_ac_prep:
    subs    x8, x8, #4
    b.le    .Lqf_done

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8

    // Switch lane 0 to AC for rc >= 4
    dup     v20.4s, w10
    dup     v21.4s, w12
    dup     v22.4s, w14
    dup     v23.4s, w7

    .p2align 4
.Lqf_ac_loop:
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lqf_ac_zero

    ldr     q0, [x0]
    sshr    v1.4s, v0.4s, #31
    abs     v2.4s, v0.4s
    cmhs    v5.4s, v2.4s, v23.4s

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lqf_ac_zero

    add     v6.4s, v2.4s, v20.4s
    umull   v16.2d, v6.2s, v21.2s
    umull2  v17.2d, v6.4s, v21.4s
    ushl    v16.2d, v16.2d, v26.2d
    ushl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b

    eor     v18.16b, v6.16b, v1.16b
    sub     v18.4s, v18.4s, v1.4s
    str     q18, [x1]

    umull   v16.2d, v6.2s, v22.2s
    umull2  v17.2d, v6.4s, v22.4s
    add     v16.2d, v16.2d, v29.2d
    add     v17.2d, v17.2d, v29.2d
    ushr    v16.2d, v16.2d, #3
    ushr    v17.2d, v17.2d, #3
    ushl    v16.2d, v16.2d, v27.2d
    ushl    v17.2d, v17.2d, v27.2d
    uzp1    v16.4s, v16.4s, v17.4s

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8
    subs    x8, x8, #4
    b.gt    .Lqf_ac_loop
    b       .Lqf_done

.Lqf_ac_zero:
    stp     xzr, xzr, [x1], #16
    stp     xzr, xzr, [x2], #16
    add     x0, x0, #16
    add     x3, x3, #8
    subs    x8, x8, #4
    b.gt    .Lqf_ac_loop

.Lqf_done:
    umaxv   s31, v31.4s
    fmov    w0, s31
    strh    w0, [x4]
    ret
    .size svt_highbd_quantize_fp_asm, .-svt_highbd_quantize_fp_asm


// ============================================================================
// void svt_highbd_quantize_b_asm(
//     const int32_t* coeff_ptr,   // x0
//     int32_t* qcoeff_ptr,        // x1
//     int32_t* dqcoeff_ptr,       // x2
//     const int16_t* iscan,       // x3
//     uint16_t* eob_ptr,          // x4
//     const int64_t* meta)        // x5
//
// Sequential 4-wide AArch64 NEON quantization for avm_highbd_quantize_b_neon,
// 100% bit-exact with avm_highbd_quantize_b_helper_c(qm=NULL, iqm=NULL) for
// count >= 4, count % 4 == 0, zbin > 0, dequant >= 0, log_scale in [0, 2].
//
// meta layout (int64_t[13]):
//   [0]  count (multiple of 4, >= 4)
//   [1]  zbin_dc = ROUND_POWER_OF_TWO(zbin_ptr[0], log_scale)  (> 0)
//   [2]  zbin_ac = ROUND_POWER_OF_TWO(zbin_ptr[1], log_scale)  (> 0)
//   [3]  round_dc = ROUND_POWER_OF_TWO(round_ptr[0], log_scale)
//   [4]  round_ac = ROUND_POWER_OF_TWO(round_ptr[1], log_scale)
//   [5]  quant_dc = quant_ptr[0]
//   [6]  quant_ac = quant_ptr[1]
//   [7]  qshift_dc = quant_shift_ptr[0]
//   [8]  qshift_ac = quant_shift_ptr[1]
//   [9]  dequant_dc = dequant_ptr[0]
//   [10] dequant_ac = dequant_ptr[1]
//   [11] neg_qshift = -(16 - log_scale + AVM_QM_BITS) = -(21 - log_scale)
//   [12] neg_log_scale = -log_scale
// ============================================================================
    .p2align 5
    .global svt_highbd_quantize_b_asm
    .hidden svt_highbd_quantize_b_asm
    .type svt_highbd_quantize_b_asm, %function
svt_highbd_quantize_b_asm:
    ldr     x8,  [x5, #0]           // count
    ldr     w6,  [x5, #8]           // zbin_dc
    ldr     w7,  [x5, #16]          // zbin_ac
    ldr     w9,  [x5, #24]          // round_dc
    ldr     w10, [x5, #32]          // round_ac
    ldr     w11, [x5, #40]          // quant_dc
    ldr     w12, [x5, #48]          // quant_ac
    ldr     w13, [x5, #56]          // qshift_dc
    ldr     w14, [x5, #64]          // qshift_ac

    dup     v23.4s, w7
    ins     v23.s[0], w6            // zbin
    dup     v20.4s, w10
    ins     v20.s[0], w9            // round
    dup     v21.4s, w12
    ins     v21.s[0], w11           // quant
    dup     v24.4s, w14
    ins     v24.s[0], w13           // qshift

    ldr     w13, [x5, #72]          // dequant_dc
    ldr     w14, [x5, #80]          // dequant_ac
    dup     v22.4s, w14
    ins     v22.s[0], w13           // dequant

    ldr     x15, [x5, #88]          // neg_qshift
    dup     v26.2d, x15
    ldr     x15, [x5, #96]          // neg_log_scale
    dup     v27.2d, x15
    mov     x15, #4                 // 1 << (QUANT_TABLE_BITS - 1)
    dup     v29.2d, x15
    movi    v30.4s, #1
    movi    v31.4s, #0              // running max_eob

    // ---- rc = 0..3 (lane 0 = DC, lanes 1..3 = AC) ----
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lqb_dc_zero

    ldr     q0, [x0]
    sshr    v1.4s, v0.4s, #31
    abs     v2.4s, v0.4s
    cmhs    v5.4s, v2.4s, v23.4s

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lqb_dc_zero

    add     v6.4s, v2.4s, v20.4s    // tmp1 = abs_coeff + round
    smull   v16.2d, v6.2s, v21.2s
    smull2  v17.2d, v6.4s, v21.4s
    sshr    v16.2d, v16.2d, #11     // (tmpw * quant) >> 16
    sshr    v17.2d, v17.2d, #11
    sxtl    v18.2d, v6.2s
    sxtl2   v19.2d, v6.4s
    shl     v18.2d, v18.2d, #5      // tmpw = tmp1 << 5
    shl     v19.2d, v19.2d, #5
    add     v16.2d, v16.2d, v18.2d  // tmp2
    add     v17.2d, v17.2d, v19.2d
    uzp1    v6.4s, v16.4s, v17.4s

    smull   v16.2d, v6.2s, v24.2s   // tmp2 * quant_shift
    smull2  v17.2d, v6.4s, v24.4s
    sshl    v16.2d, v16.2d, v26.2d  // >> (21 - log_scale)
    sshl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b  // abs_qcoeff

    eor     v18.16b, v6.16b, v1.16b
    sub     v18.4s, v18.4s, v1.4s
    str     q18, [x1]

    smull   v16.2d, v6.2s, v22.2s
    smull2  v17.2d, v6.4s, v22.4s
    add     v16.2d, v16.2d, v29.2d
    add     v17.2d, v17.2d, v29.2d
    sshr    v16.2d, v16.2d, #3
    sshr    v17.2d, v17.2d, #3
    sshl    v16.2d, v16.2d, v27.2d
    sshl    v17.2d, v17.2d, v27.2d
    uzp1    v16.4s, v16.4s, v17.4s

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s
    b       .Lqb_ac_prep

.Lqb_dc_zero:
    stp     xzr, xzr, [x1]
    stp     xzr, xzr, [x2]

.Lqb_ac_prep:
    subs    x8, x8, #4
    b.le    .Lqb_done

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8

    // Switch lane 0 from DC to AC for rc >= 4
    dup     v23.4s, w7              // zbin_ac
    dup     v20.4s, w10             // round_ac
    dup     v21.4s, w12             // quant_ac
    ldr     w13, [x5, #64]          // qshift_ac
    dup     v24.4s, w13
    dup     v22.4s, w14             // dequant_ac

    .p2align 4
.Lqb_ac_loop:
    ldp     x15, x17, [x0]
    orr     x15, x15, x17
    cbz     x15, .Lqb_ac_zero

    ldr     q0, [x0]
    sshr    v1.4s, v0.4s, #31
    abs     v2.4s, v0.4s
    cmhs    v5.4s, v2.4s, v23.4s

    umaxv   s6, v5.4s
    fmov    w15, s6
    cbz     w15, .Lqb_ac_zero

    add     v6.4s, v2.4s, v20.4s
    smull   v16.2d, v6.2s, v21.2s
    smull2  v17.2d, v6.4s, v21.4s
    sshr    v16.2d, v16.2d, #11
    sshr    v17.2d, v17.2d, #11
    sxtl    v18.2d, v6.2s
    sxtl2   v19.2d, v6.4s
    shl     v18.2d, v18.2d, #5
    shl     v19.2d, v19.2d, #5
    add     v16.2d, v16.2d, v18.2d
    add     v17.2d, v17.2d, v19.2d
    uzp1    v6.4s, v16.4s, v17.4s

    smull   v16.2d, v6.2s, v24.2s
    smull2  v17.2d, v6.4s, v24.4s
    sshl    v16.2d, v16.2d, v26.2d
    sshl    v17.2d, v17.2d, v26.2d
    uzp1    v6.4s, v16.4s, v17.4s
    and     v6.16b, v6.16b, v5.16b

    eor     v18.16b, v6.16b, v1.16b
    sub     v18.4s, v18.4s, v1.4s
    str     q18, [x1]

    smull   v16.2d, v6.2s, v22.2s
    smull2  v17.2d, v6.4s, v22.4s
    add     v16.2d, v16.2d, v29.2d
    add     v17.2d, v17.2d, v29.2d
    sshr    v16.2d, v16.2d, #3
    sshr    v17.2d, v17.2d, #3
    sshl    v16.2d, v16.2d, v27.2d
    sshl    v17.2d, v17.2d, v27.2d
    uzp1    v16.4s, v16.4s, v17.4s

    eor     v16.16b, v16.16b, v1.16b
    sub     v16.4s, v16.4s, v1.4s
    str     q16, [x2]

    cmtst   v17.4s, v6.4s, v6.4s
    ldr     d18, [x3]
    uxtl    v18.4s, v18.4h
    add     v18.4s, v18.4s, v30.4s
    and     v18.16b, v18.16b, v17.16b
    umax    v31.4s, v31.4s, v18.4s

    add     x0, x0, #16
    add     x1, x1, #16
    add     x2, x2, #16
    add     x3, x3, #8
    subs    x8, x8, #4
    b.gt    .Lqb_ac_loop
    b       .Lqb_done

.Lqb_ac_zero:
    stp     xzr, xzr, [x1], #16
    stp     xzr, xzr, [x2], #16
    add     x0, x0, #16
    add     x3, x3, #8
    subs    x8, x8, #4
    b.gt    .Lqb_ac_loop

.Lqb_done:
    umaxv   s31, v31.4s
    fmov    w0, s31
    strh    w0, [x4]
    ret
    .size svt_highbd_quantize_b_asm, .-svt_highbd_quantize_b_asm

    .section .note.GNU-stack,"",%progbits
