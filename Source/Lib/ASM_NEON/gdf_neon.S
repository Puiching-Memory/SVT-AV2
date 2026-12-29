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

// Macro: evaluate one scale step for 8 pixels (lo in v6, hi in v7) and accumulate
// exact 64-bit squared errors into acc (int64x2_t).
// Inputs:
//   v6, v7   = (s+1) * err  (lo, hi int32x4)
//   v25, v26 = rec          (lo, hi int32x4)
//   v27, v28 = org          (lo, hi int32x4)
//   v21 = err_shift_half, v22 = -err_shift, v23 = pxl_max, v24 = 0
// Scratch: v0..v5
.macro GDF_SCALE_ACC8 acc
    sshr    v0.4s, v6.4s, #31
    sshr    v1.4s, v7.4s, #31
    abs     v2.4s, v6.4s
    abs     v3.4s, v7.4s
    add     v2.4s, v2.4s, v21.4s
    add     v3.4s, v3.4s, v21.4s
    ushl    v2.4s, v2.4s, v22.4s
    ushl    v3.4s, v3.4s, v22.4s
    eor     v2.16b, v2.16b, v0.16b
    eor     v3.16b, v3.16b, v1.16b
    sub     v2.4s, v2.4s, v0.4s
    sub     v3.4s, v3.4s, v1.4s
    add     v2.4s, v2.4s, v25.4s
    add     v3.4s, v3.4s, v26.4s
    smax    v2.4s, v2.4s, v24.4s
    smax    v3.4s, v3.4s, v24.4s
    smin    v2.4s, v2.4s, v23.4s
    smin    v3.4s, v3.4s, v23.4s
    sub     v2.4s, v2.4s, v27.4s
    sub     v3.4s, v3.4s, v28.4s
    smlal   \acc\().2d, v2.2s, v2.2s
    smlal2  \acc\().2d, v2.4s, v2.4s
    smlal   \acc\().2d, v3.2s, v3.2s
    smlal2  \acc\().2d, v3.4s, v3.4s
.endm

// ============================================================================
// void svt_gdf_rdo_error_unit_8x_asm(
//     const uint16_t* rec_pnt,   // x0
//     ptrdiff_t rec_stride_b,    // x1 (bytes)
//     const uint16_t* org_pnt,   // x2
//     ptrdiff_t org_stride_b,    // x3 (bytes)
//     const int16_t* err_pnt,    // x4
//     ptrdiff_t err_stride_b,    // x5 (bytes)
//     const int32_t* cfg,        // x6: [0]=err_shift_half, [1]=-err_shift, [2]=pxl_max, [3]=blk_height, [4]=width_8x
//     int64_t* out_err)          // x7: [0]=rec_err_delta, [1..4]=flg_err_delta[0..3]
//
// Pure leaf AArch64 NEON kernel (zero callee-saved regs, zero stack spills,
// exact 64-bit smlal accumulation) for GDF_RDO_SCALE_NUM == 4, processing
// width_8x (multiple of 8, >= 8) pixels per row.
// ============================================================================
    .p2align 5
    .global svt_gdf_rdo_error_unit_8x_asm
    .hidden svt_gdf_rdo_error_unit_8x_asm
    .type svt_gdf_rdo_error_unit_8x_asm, %function
svt_gdf_rdo_error_unit_8x_asm:
    ldr     w8,  [x6, #0]           // err_shift_half
    ldr     w9,  [x6, #4]           // -err_shift
    ldr     w10, [x6, #8]           // pxl_max
    ldr     w11, [x6, #12]          // blk_height
    ldr     w12, [x6, #16]          // width_8x (>= 8, multiple of 8)

    dup     v21.4s, w8
    dup     v22.4s, w9
    dup     v23.4s, w10
    movi    v24.4s, #0

    movi    v16.2d, #0              // rec_acc
    movi    v17.2d, #0              // flg_acc[0]
    movi    v18.2d, #0              // flg_acc[1]
    movi    v19.2d, #0              // flg_acc[2]
    movi    v20.2d, #0              // flg_acc[3]

    .p2align 4
.Lgdf_row_loop:
    mov     x13, x0                 // rp
    mov     x14, x2                 // op
    mov     x15, x4                 // ep
    mov     w16, w12                // w

    .p2align 4
.Lgdf_col_loop:
    ldr     q0, [x13], #16          // rec[0..7] u16
    ldr     q1, [x14], #16          // org[0..7] u16
    ldr     q2, [x15], #16          // err[0..7] s16

    uxtl    v25.4s, v0.4h
    uxtl2   v26.4s, v0.8h
    uxtl    v27.4s, v1.4h
    uxtl2   v28.4s, v1.8h
    sxtl    v29.4s, v2.4h
    sxtl2   v30.4s, v2.8h

    // rec_err += (rec - org)^2
    sub     v3.4s, v25.4s, v27.4s
    sub     v4.4s, v26.4s, v28.4s
    smlal   v16.2d, v3.2s, v3.2s
    smlal2  v16.2d, v3.4s, v3.4s
    smlal   v16.2d, v4.2s, v4.2s
    smlal2  v16.2d, v4.4s, v4.4s

    // scale = 1 (v = err)
    mov     v6.16b, v29.16b
    mov     v7.16b, v30.16b
    GDF_SCALE_ACC8 v17

    // scale = 2 (v = 2 * err)
    add     v6.4s, v6.4s, v29.4s
    add     v7.4s, v7.4s, v30.4s
    GDF_SCALE_ACC8 v18

    // scale = 3 (v = 3 * err)
    add     v6.4s, v6.4s, v29.4s
    add     v7.4s, v7.4s, v30.4s
    GDF_SCALE_ACC8 v19

    // scale = 4 (v = 4 * err)
    add     v6.4s, v6.4s, v29.4s
    add     v7.4s, v7.4s, v30.4s
    GDF_SCALE_ACC8 v20

    subs    w16, w16, #8
    b.ne    .Lgdf_col_loop

    add     x0, x0, x1
    add     x2, x2, x3
    add     x4, x4, x5
    subs    w11, w11, #1
    b.ne    .Lgdf_row_loop

    addp    d16, v16.2d
    addp    d17, v17.2d
    addp    d18, v18.2d
    addp    d19, v19.2d
    addp    d20, v20.2d
    str     d16, [x7, #0]
    str     d17, [x7, #8]
    str     d18, [x7, #16]
    str     d19, [x7, #24]
    str     d20, [x7, #32]
    ret
    .size svt_gdf_rdo_error_unit_8x_asm, .-svt_gdf_rdo_error_unit_8x_asm

    .section .note.GNU-stack,"",%progbits
