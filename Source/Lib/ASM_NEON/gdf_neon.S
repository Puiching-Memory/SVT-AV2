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

// ============================================================================
// GDF 2-row fused inference kernel:
// void svt_gdf_inference_unit_2row_asm(const GdfInferParams* cfg);
//
// Exploits the 2x vertical subsampling of cls and lap (i>>1): processes row 2r
// and row 2r+1 simultaneously so classes, coeff_idx, bias, all 4 gradient
// inputs/accumulations, and all 22 alpha + 66 weight table lookups/TBLs are
// performed ONCE per 2x8 block instead of twice, with zero stack spills inside
// the pixel/tap loops and specialized immediate shifts for pxl_shift == 2 / 0.
// ============================================================================

.macro GDF_BIN out, in
    mul     \out\().4s, \in\().4s, v29.4s
    sshr    v26.4s, \out\().4s, #31
    add     \out\().4s, \out\().4s, v26.4s
    srshr   \out\().4s, \out\().4s, #15
    add     \out\().4s, \out\().4s, v29.4s
    smax    \out\().4s, \out\().4s, v31.4s
    smin    \out\().4s, \out\().4s, v30.4s
.endm

.macro GDF_INDEX4 dst_idx, d0, d1, d2
    GDF_BIN v24, \d0
    GDF_BIN v25, \d1
    GDF_BIN \dst_idx, \d2
    mla     v25.4s, v24.4s, v28.4s
    mla     \dst_idx\().4s, v25.4s, v28.4s
.endm

.macro GDF_LUT4_STORE idx_vec, dst_ptr, off
    umov    w9,  \idx_vec\().s[0]
    umov    w10, \idx_vec\().s[1]
    umov    w11, \idx_vec\().s[2]
    umov    w12, \idx_vec\().s[3]
    ldrsb   w9,  [x5, x9]
    ldrsb   w10, [x5, x10]
    ldrsb   w11, [x5, x11]
    ldrsb   w12, [x5, x12]
    strh    w9,  [\dst_ptr, #\off]
    strh    w10, [\dst_ptr, #(\off + 2)]
    strh    w11, [\dst_ptr, #(\off + 4)]
    strh    w12, [\dst_ptr, #(\off + 6)]
.endm

.macro GDF_2ROW_BODY shift_val, lbl
\lbl\()_row:
    mov     x30, #0                 // j_b = 0 .. width_b - 16
\lbl\()_col:
    // Load 4 classes for 8 pixels (x30 = j * 2 bytes = (j >> 1) * 4 bytes)
    ldr     q20, [x24, x30]
    movz    w9,  #0x0100
    movk    w9,  #0x0100, lsl #16
    dup     v14.4s, w9
    movz    w10, #0x0202
    movk    w10, #0x0202, lsl #16
    dup     v21.4s, w10
    mla     v14.4s, v20.4s, v21.4s  // coeff_idx

    movz    w9,  #0x0100
    movk    w9,  #0x0302, lsl #16
    dup     v22.4s, w9
    movz    w10, #0x0404
    movk    w10, #0x0404, lsl #16
    dup     v21.4s, w10
    mla     v22.4s, v20.4s, v21.4s  // bias_idx

    // Load and permute 3 biases into row 0 accumulators v0..v5
    ldp     q23, q24, [x6]
    ldr     q25, [x6, #32]
    tbl     v23.16b, {v23.16b}, v22.16b
    tbl     v24.16b, {v24.16b}, v22.16b
    tbl     v25.16b, {v25.16b}, v22.16b
    zip1    v0.4s, v23.4s, v23.4s
    zip2    v1.4s, v23.4s, v23.4s
    zip1    v2.4s, v24.4s, v24.4s
    zip2    v3.4s, v24.4s, v24.4s
    zip1    v4.4s, v25.4s, v25.4s
    zip2    v5.4s, v25.4s, v25.4s

    // Shared 4 gradient taps (k = 18..21, byte offsets 144..168) computed ONCE
    // for both rows, then copied to row 1 accumulators v6..v11.
    mov     x8, #0                  // g8 = 0, 8, 16, 24
\lbl\()_grad:
    add     x9, x8, #144            // k8 = (18 + g) * 8
    ldr     x10, [x4, x8]           // lap[g]
    ldr     d17, [x26, x9]          // alpha[k*4 .. k*4+3]
    add     x10, x10, x25           // + (i>>1) * lap_stride_b
    ldr     q19, [x10, x30]         // grad[0..7] u16
    tbl     v17.16b, {v17.16b}, v14.16b
.if \shift_val == 2
    ushr    v19.8h, v19.8h, #2
.else
    ushr    v19.8h, v19.8h, #4
.endif
    ldr     d23, [x27, x9]          // weight d=0
    ldr     d24, [x2,  x9]          // weight d=1
    ldr     d25, [x3,  x9]          // weight d=2
    smin    v19.8h, v19.8h, v17.8h
    smax    v19.8h, v19.8h, v16.8h
    smin    v19.8h, v19.8h, v15.8h
    tbl     v23.16b, {v23.16b}, v14.16b
    tbl     v24.16b, {v24.16b}, v14.16b
    tbl     v25.16b, {v25.16b}, v14.16b
    smlal   v0.4s, v19.4h, v23.4h
    smlal2  v1.4s, v19.8h, v23.8h
    smlal   v2.4s, v19.4h, v24.4h
    smlal2  v3.4s, v19.8h, v24.8h
    smlal   v4.4s, v19.4h, v25.4h
    smlal2  v5.4s, v19.8h, v25.8h
    add     x8, x8, #8
    cmp     x8, #32
    b.ne    \lbl\()_grad

    // Seed row 1 accumulators with identical (bias + 4 gradient terms)
    mov     v6.16b,  v0.16b
    mov     v7.16b,  v1.16b
    mov     v8.16b,  v2.16b
    mov     v9.16b,  v3.16b
    mov     v10.16b, v4.16b
    mov     v11.16b, v5.16b

    add     x0, x20, x30            // rec0 + j_b
    add     x1, x21, x30            // rec1 + j_b
    ldr     q12, [x0]               // center0
    ldr     q13, [x1]               // center1

    // 18 symmetric rec taps (k = 0..17, k8 = 0..136) sharing alpha & weights
    mov     x8, #0
\lbl\()_rec:
    ldr     x9, [x28, x8]           // offsets_b[k]
    ldr     d17, [x26, x8]          // alpha[k*4 .. k*4+3]
    add     x10, x0, x9
    sub     x11, x0, x9
    ldr     q20, [x10]              // row0 fwd
    ldr     q21, [x11]              // row0 bwd
    add     x12, x1, x9
    sub     x13, x1, x9
    tbl     v17.16b, {v17.16b}, v14.16b
    sub     v20.8h, v20.8h, v12.8h
    sub     v21.8h, v21.8h, v12.8h
    neg     v18.8h, v17.8h
.if \shift_val == 2
    shl     v20.8h, v20.8h, #2
    shl     v21.8h, v21.8h, #2
.endif
    smin    v20.8h, v20.8h, v17.8h
    smin    v21.8h, v21.8h, v17.8h
    smax    v20.8h, v20.8h, v18.8h
    smax    v21.8h, v21.8h, v18.8h
    add     v19.8h, v20.8h, v21.8h  // input0
    ldr     q20, [x12]              // row1 fwd
    ldr     q21, [x13]              // row1 bwd
    smin    v19.8h, v19.8h, v15.8h
    smax    v19.8h, v19.8h, v16.8h
    sub     v20.8h, v20.8h, v13.8h
    sub     v21.8h, v21.8h, v13.8h
.if \shift_val == 2
    shl     v20.8h, v20.8h, #2
    shl     v21.8h, v21.8h, #2
.endif
    ldr     d23, [x27, x8]          // weight d=0
    ldr     d24, [x2,  x8]          // weight d=1
    ldr     d25, [x3,  x8]          // weight d=2
    smin    v20.8h, v20.8h, v17.8h
    smin    v21.8h, v21.8h, v17.8h
    smax    v20.8h, v20.8h, v18.8h
    smax    v21.8h, v21.8h, v18.8h
    add     v22.8h, v20.8h, v21.8h  // input1
    tbl     v23.16b, {v23.16b}, v14.16b
    tbl     v24.16b, {v24.16b}, v14.16b
    tbl     v25.16b, {v25.16b}, v14.16b
    smin    v22.8h, v22.8h, v15.8h
    smax    v22.8h, v22.8h, v16.8h
    smlal   v0.4s,  v19.4h, v23.4h
    smlal2  v1.4s,  v19.8h, v23.8h
    smlal   v6.4s,  v22.4h, v23.4h
    smlal2  v7.4s,  v22.8h, v23.8h
    smlal   v2.4s,  v19.4h, v24.4h
    smlal2  v3.4s,  v19.8h, v24.8h
    smlal   v8.4s,  v22.4h, v24.4h
    smlal2  v9.4s,  v22.8h, v24.8h
    smlal   v4.4s,  v19.4h, v25.4h
    smlal2  v5.4s,  v19.8h, v25.8h
    smlal   v10.4s, v22.4h, v25.4h
    smlal2  v11.4s, v22.8h, v25.8h
    add     x8, x8, #8
    cmp     x8, #144
    b.ne    \lbl\()_rec

    // LUT lookup and store for row 0 (8 pixels)
    add     x13, x22, x30           // err0 + j_b
    GDF_INDEX4 v23, v0, v2, v4
    GDF_LUT4_STORE v23, x13, 0
    GDF_INDEX4 v23, v1, v3, v5
    GDF_LUT4_STORE v23, x13, 8

    // LUT lookup and store for row 1 (8 pixels)
    add     x14, x23, x30           // err1 + j_b
    GDF_INDEX4 v23, v6, v8, v10
    GDF_LUT4_STORE v23, x14, 0
    GDF_INDEX4 v23, v7, v9, v11
    GDF_LUT4_STORE v23, x14, 8

    add     x30, x30, #16
    cmp     x30, x7
    b.lt    \lbl\()_col

    // Advance pointers by 2 rows (1 cls/lap row)
    ldr     x9,  [x19, #8]          // rec_stride_b
    ldr     x10, [x19, #56]         // err_stride_b
    ldr     x11, [x19, #40]         // cls_stride_b
    ldr     x12, [x19, #24]         // lap_stride_b
    add     x20, x20, x9, lsl #1
    add     x21, x21, x9, lsl #1
    add     x22, x22, x10, lsl #1
    add     x23, x23, x10, lsl #1
    add     x24, x24, x11
    add     x25, x25, x12
    subs    x29, x29, #1
    b.ne    \lbl\()_row
.endm

    .p2align 5
    .global svt_gdf_inference_unit_2row_asm
    .hidden svt_gdf_inference_unit_2row_asm
    .type svt_gdf_inference_unit_2row_asm, %function
svt_gdf_inference_unit_2row_asm:
    stp     x29, x30, [sp, #-160]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, x28, [sp, #80]
    stp     d8,  d9,  [sp, #96]
    stp     d10, d11, [sp, #112]
    stp     d12, d13, [sp, #128]
    stp     d14, d15, [sp, #144]

    mov     x19, x0                 // cfg
    ldr     x20, [x19, #0]          // rec0
    ldr     x9,  [x19, #8]          // rec_stride_b
    add     x21, x20, x9            // rec1 = rec0 + rec_stride_b
    ldr     x4,  [x19, #16]         // lap array ptr
    ldr     x24, [x19, #32]         // cls
    ldr     x22, [x19, #48]         // err0
    ldr     x10, [x19, #56]         // err_stride_b
    add     x23, x22, x10           // err1 = err0 + err_stride_b
    mov     x25, #0                 // lap_row_off = 0
    ldr     x26, [x19, #64]         // alpha
    ldr     x27, [x19, #72]         // weight (d=0)
    add     x2,  x27, #176          // weight (d=1)
    add     x3,  x27, #352          // weight (d=2)
    ldr     x6,  [x19, #80]         // bias
    ldr     x5,  [x19, #88]         // lut
    ldr     x28, [x19, #96]         // offsets_b
    ldr     w9,  [x19, #104]        // height_2x (even >= 2)
    lsr     w9,  w9, #1
    mov     x29, x9                 // pairs_left
    ldr     w7,  [x19, #108]        // width_b (multiple of 16)

    // Constant vectors
    mov     w9,  #511
    dup     v15.8h, w9              // limit - 1
    mov     w9,  #-512
    dup     v16.8h, w9              // -limit
    ldr     w9,  [x19, #112]        // bins (10 or 16)
    dup     v28.4s, w9
    lsr     w10, w9, #1             // mid = bins / 2
    dup     v29.4s, w10
    sub     w11, w9, #1             // bins - 1
    dup     v30.4s, w11
    movi    v31.4s, #0

    ldr     w9,  [x19, #116]        // pxl_shift (0 or 2)
    cbz     w9,  .Lgdf_shift0
    GDF_2ROW_BODY 2, .Lgdf_s2
    b       .Lgdf_inf_done

    .p2align 4
.Lgdf_shift0:
    GDF_2ROW_BODY 0, .Lgdf_s0

.Lgdf_inf_done:
    ldp     d14, d15, [sp, #144]
    ldp     d12, d13, [sp, #128]
    ldp     d10, d11, [sp, #112]
    ldp     d8,  d9,  [sp, #96]
    ldp     x27, x28, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #160
    ret
    .size svt_gdf_inference_unit_2row_asm, .-svt_gdf_inference_unit_2row_asm

    .section .note.GNU-stack,"",%progbits
