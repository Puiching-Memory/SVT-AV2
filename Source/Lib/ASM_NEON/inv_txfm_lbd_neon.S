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
// void svt_itx_prep_input_asm(
//     const int32_t* input, int16_t* dst, int count, int sqrt2)
//
// Clamps int32_t input[0..count-1] to [-32768, 32767] (bd+8 = 16 bits),
// applying round_shift((int64_t)x * 2896, 12) first when sqrt2 != 0.
// count is a multiple of 16 (4x4 = 16 .. 32x32 = 1024). Leaf function.
// ============================================================================
    .p2align 5
    .global svt_itx_prep_input_asm
    .hidden svt_itx_prep_input_asm
    .type svt_itx_prep_input_asm, %function
svt_itx_prep_input_asm:
    cbnz    w3, .Lprep_sqrt2
.Lprep_plain:
    ldp     q0, q1, [x0], #32
    ldp     q2, q3, [x0], #32
    sqxtn   v0.4h, v0.4s
    sqxtn2  v0.8h, v1.4s
    sqxtn   v2.4h, v2.4s
    sqxtn2  v2.8h, v3.4s
    stp     q0, q2, [x1], #32
    subs    w2, w2, #16
    b.gt    .Lprep_plain
    ret

.Lprep_sqrt2:
    mov     w4, #2896               // NewInvSqrt2
    dup     v16.4s, w4
.Lprep_s2_loop:
    ldp     q0, q1, [x0], #32
    smull   v2.2d, v0.2s, v16.2s
    smull2  v3.2d, v0.4s, v16.4s
    smull   v4.2d, v1.2s, v16.2s
    smull2  v5.2d, v1.4s, v16.4s
    srshr   v2.2d, v2.2d, #12
    srshr   v3.2d, v3.2d, #12
    srshr   v4.2d, v4.2d, #12
    srshr   v5.2d, v5.2d, #12
    sqxtn   v2.2s, v2.2d
    sqxtn2  v2.4s, v3.2d
    sqxtn   v4.2s, v4.2d
    sqxtn2  v4.4s, v5.2d
    sqxtn   v2.4h, v2.4s
    sqxtn2  v2.8h, v4.4s
    str     q2, [x1], #16
    subs    w2, w2, #8
    b.gt    .Lprep_s2_loop
    ret
    .size svt_itx_prep_input_asm, .-svt_itx_prep_input_asm


// ============================================================================
// void svt_itx_transpose_s16_asm(
//     const int16_t* src, int16_t* dst, int rows, int cols)
//
// Transposes an int16_t matrix [rows][cols] into [cols][rows] using 4x4 NEON
// trn1/trn2 micro-kernels. rows and cols are in {4, 8, 16, 32}. Leaf function.
// ============================================================================
    .p2align 5
    .global svt_itx_transpose_s16_asm
    .hidden svt_itx_transpose_s16_asm
    .type svt_itx_transpose_s16_asm, %function
svt_itx_transpose_s16_asm:
    lsl     x4, x3, #1              // src_stride_b = cols * 2
    lsl     x5, x2, #1              // dst_stride_b = rows * 2
    mov     w6, #0                  // r = 0
.Ltr_r_loop:
    mov     w7, #0                  // c = 0
    add     x8, x1, x6, lsl #1      // dst_col0 = dst + r * 2
.Ltr_c_loop:
    add     x9, x0, x7, lsl #1      // src_p0 = src_row + c * 2
    ldr     d0, [x9]
    add     x9, x9, x4
    ldr     d1, [x9]
    add     x9, x9, x4
    ldr     d2, [x9]
    add     x9, x9, x4
    ldr     d3, [x9]

    trn1    v4.4h, v0.4h, v1.4h
    trn2    v5.4h, v0.4h, v1.4h
    trn1    v6.4h, v2.4h, v3.4h
    trn2    v7.4h, v2.4h, v3.4h

    trn1    v0.2s, v4.2s, v6.2s
    trn2    v2.2s, v4.2s, v6.2s
    trn1    v1.2s, v5.2s, v7.2s
    trn2    v3.2s, v5.2s, v7.2s

    mov     x10, x8
    str     d0, [x10]
    add     x10, x10, x5
    str     d1, [x10]
    add     x10, x10, x5
    str     d2, [x10]
    add     x10, x10, x5
    str     d3, [x10]

    add     x8, x8, x5, lsl #2      // dst_col0 += 4 * dst_stride_b
    add     w7, w7, #4
    cmp     w7, w3
    b.lt    .Ltr_c_loop

    add     x0, x0, x4, lsl #2      // src += 4 * src_stride_b
    add     w6, w6, #4
    cmp     w6, w2
    b.lt    .Ltr_r_loop
    ret
    .size svt_itx_transpose_s16_asm, .-svt_itx_transpose_s16_asm


// ============================================================================
// Macro: round-shift (srshl with -shift), clamp [coef_min, coef_max], store 4x s16
//   vreg: int32x4_t input (clobbered)
//   v28.4s = -shift, v29.4s = coef_min, v30.4s = coef_max
// ============================================================================
.macro ROUND_CLAMP_STORE4 vreg, dst_reg, off_reg
    srshl   \vreg\().4s, \vreg\().4s, v28.4s
    smax    \vreg\().4s, \vreg\().4s, v29.4s
    smin    \vreg\().4s, \vreg\().4s, v30.4s
    xtn     \vreg\().4h, \vreg\().4s
    str     d\()\vreg\(), [\dst_reg, \off_reg]
.endm

// ============================================================================
// void svt_itx1d_idtx_asm(
//     const int16_t* src, int16_t* dst, int size, int line,
//     int shift, int coef_min, int coef_max, int scale)
//
// Applies 1D IDTX across `size * line` elements (all contiguous!). Leaf fn.
// ============================================================================
    .p2align 5
    .global svt_itx1d_idtx_asm
    .hidden svt_itx1d_idtx_asm
    .type svt_itx1d_idtx_asm, %function
svt_itx1d_idtx_asm:
    mul     w2, w2, w3              // total = size * line (multiple of 16)
    neg     w4, w4
    dup     v28.4s, w4              // -shift
    dup     v29.4s, w5              // coef_min
    dup     v30.4s, w6              // coef_max
    dup     v31.8h, w7              // scale (128, 181, 256, 362)
.Lidtx_loop:
    ldr     q0, [x0], #16
    smull   v1.4s, v0.4h, v31.4h
    smull2  v2.4s, v0.8h, v31.8h
    srshl   v1.4s, v1.4s, v28.4s
    srshl   v2.4s, v2.4s, v28.4s
    smax    v1.4s, v1.4s, v29.4s
    smax    v2.4s, v2.4s, v29.4s
    smin    v1.4s, v1.4s, v30.4s
    smin    v2.4s, v2.4s, v30.4s
    xtn     v1.4h, v1.4s
    xtn2    v1.8h, v2.4s
    str     q1, [x1], #16
    subs    w2, w2, #8
    b.gt    .Lidtx_loop
    ret
    .size svt_itx1d_idtx_asm, .-svt_itx1d_idtx_asm


// ============================================================================
// void svt_itx1d_dct2_4_asm(
//     const int16_t* src, int16_t* dst, int line,
//     int shift, int coef_min, int coef_max)
//
// Transposed layout: src[k * line + j], dst[out_k * line + j], line in {4,8,16,32}.
// Processes 4 lines per iteration (full 128-bit int32x4_t). Leaf function.
// ============================================================================
    .p2align 5
    .global svt_itx1d_dct2_4_asm
    .hidden svt_itx1d_dct2_4_asm
    .type svt_itx1d_dct2_4_asm, %function
svt_itx1d_dct2_4_asm:
    lsl     x6, x2, #1              // stride_b = line * 2
    add     x7, x6, x6              // 2 * stride_b
    add     x8, x7, x6              // 3 * stride_b
    neg     w3, w3
    dup     v28.4s, w3
    dup     v29.4s, w4
    dup     v30.4s, w5
    mov     w9, #64
    dup     v24.4h, w9
    mov     w9, #83
    dup     v25.4h, w9
    mov     w9, #35
    dup     v26.4h, w9

.Ldct4_loop:
    ldr     d0, [x0]                // src[0]
    ldr     d1, [x0, x6]            // src[1]
    ldr     d2, [x0, x7]            // src[2]
    ldr     d3, [x0, x8]            // src[3]

    // a0 = 64*s0 + 64*s2, a1 = 64*s0 - 64*s2
    smull   v16.4s, v0.4h, v24.4h
    smull   v17.4s, v2.4h, v24.4h
    add     v4.4s, v16.4s, v17.4s   // a0
    sub     v5.4s, v16.4s, v17.4s   // a1

    // b0 = 83*s1 + 35*s3, b1 = 35*s1 - 83*s3
    smull   v6.4s, v1.4h, v25.4h
    smlal   v6.4s, v3.4h, v26.4h    // b0
    smull   v7.4s, v1.4h, v26.4h
    smlsl   v7.4s, v3.4h, v25.4h    // b1

    add     v16.4s, v4.4s, v6.4s    // out0 = a0 + b0
    add     v17.4s, v5.4s, v7.4s    // out1 = a1 + b1
    sub     v18.4s, v5.4s, v7.4s    // out2 = a1 - b1
    sub     v19.4s, v4.4s, v6.4s    // out3 = a0 - b0

    srshl   v16.4s, v16.4s, v28.4s
    srshl   v17.4s, v17.4s, v28.4s
    srshl   v18.4s, v18.4s, v28.4s
    srshl   v19.4s, v19.4s, v28.4s
    smax    v16.4s, v16.4s, v29.4s
    smax    v17.4s, v17.4s, v29.4s
    smax    v18.4s, v18.4s, v29.4s
    smax    v19.4s, v19.4s, v29.4s
    smin    v16.4s, v16.4s, v30.4s
    smin    v17.4s, v17.4s, v30.4s
    smin    v18.4s, v18.4s, v30.4s
    smin    v19.4s, v19.4s, v30.4s
    xtn     v16.4h, v16.4s
    xtn     v17.4h, v17.4s
    xtn     v18.4h, v18.4s
    xtn     v19.4h, v19.4s
    str     d16, [x1]
    str     d17, [x1, x6]
    str     d18, [x1, x7]
    str     d19, [x1, x8]

    add     x0, x0, #8
    add     x1, x1, #8
    subs    w2, w2, #4
    b.gt    .Ldct4_loop
    ret
    .size svt_itx1d_dct2_4_asm, .-svt_itx1d_dct2_4_asm


// ============================================================================
// void svt_itx1d_dct2_8_asm(
//     const int16_t* src, int16_t* dst, int line,
//     int shift, int coef_min, int coef_max)
//
// Exact butterfly of inv_txfm_dct2_size8_c, 4 lines per iteration. Leaf fn.
// ============================================================================
    .p2align 5
    .global svt_itx1d_dct2_8_asm
    .hidden svt_itx1d_dct2_8_asm
    .type svt_itx1d_dct2_8_asm, %function
svt_itx1d_dct2_8_asm:
    lsl     x6, x2, #1              // stride_b = line * 2
    neg     w3, w3
    dup     v28.4s, w3
    dup     v29.4s, w4
    dup     v30.4s, w5

    // Load constant vector v0 = {64, 83, 35, 89, 75, 50, 18, 0}
    adrp    x7, .Ldct8_consts
    add     x7, x7, :lo12:.Ldct8_consts
    ldr     q0, [x7]

.Ldct8_loop:
    mov     x8, x0
    ldr     d1, [x8]; add x8, x8, x6    // s0
    ldr     d2, [x8]; add x8, x8, x6    // s1
    ldr     d3, [x8]; add x8, x8, x6    // s2
    ldr     d4, [x8]; add x8, x8, x6    // s3
    ldr     d5, [x8]; add x8, x8, x6    // s4
    ldr     d6, [x8]; add x8, x8, x6    // s5
    ldr     d7, [x8]; add x8, x8, x6    // s6
    ldr     d16, [x8]                   // s7

    // c0 = 64*(s0 + s4), c1 = 64*(s0 - s4)
    smull   v23.4s, v1.4h, v0.h[0]
    smull   v24.4s, v5.4h, v0.h[0]
    add     v25.4s, v23.4s, v24.4s      // c0
    sub     v26.4s, v23.4s, v24.4s      // c1

    // d0 = 83*s2 + 35*s6, d1 = 35*s2 - 83*s6
    smull   v21.4s, v3.4h, v0.h[1]
    smlal   v21.4s, v7.4h, v0.h[2]      // d0
    smull   v22.4s, v3.4h, v0.h[2]
    smlsl   v22.4s, v7.4h, v0.h[1]      // d1

    // a0..a3 in v17..v20
    add     v17.4s, v25.4s, v21.4s      // a0 = c0 + d0
    add     v18.4s, v26.4s, v22.4s      // a1 = c1 + d1
    sub     v19.4s, v26.4s, v22.4s      // a2 = c1 - d1
    sub     v20.4s, v25.4s, v21.4s      // a3 = c0 - d0

    // b0..b3 in v21..v24 from s1(v2), s3(v4), s5(v6), s7(v16)
    // v0 = {64[0], 83[1], 35[2], 89[3], 75[4], 50[5], 18[6], 0[7]}
    // b0 =  89*s1 + 75*s3 + 50*s5 + 18*s7
    smull   v21.4s, v2.4h, v0.h[3]
    smlal   v21.4s, v4.4h, v0.h[4]
    smlal   v21.4s, v6.4h, v0.h[5]
    smlal   v21.4s, v16.4h, v0.h[6]
    // b1 =  75*s1 - 18*s3 - 89*s5 - 50*s7
    smull   v22.4s, v2.4h, v0.h[4]
    smlsl   v22.4s, v4.4h, v0.h[6]
    smlsl   v22.4s, v6.4h, v0.h[3]
    smlsl   v22.4s, v16.4h, v0.h[5]
    // b2 =  50*s1 - 89*s3 + 18*s5 + 75*s7
    smull   v23.4s, v2.4h, v0.h[5]
    smlsl   v23.4s, v4.4h, v0.h[3]
    smlal   v23.4s, v6.4h, v0.h[6]
    smlal   v23.4s, v16.4h, v0.h[4]
    // b3 =  18*s1 - 50*s3 + 75*s5 - 89*s7
    smull   v24.4s, v2.4h, v0.h[6]
    smlsl   v24.4s, v4.4h, v0.h[5]
    smlal   v24.4s, v6.4h, v0.h[4]
    smlsl   v24.4s, v16.4h, v0.h[3]

    // Outputs: out[0..3] = a[0..3] + b[0..3], out[4..7] = a[3..0] - b[3..0]
    add     v1.4s, v17.4s, v21.4s       // out0
    add     v2.4s, v18.4s, v22.4s       // out1
    add     v3.4s, v19.4s, v23.4s       // out2
    add     v4.4s, v20.4s, v24.4s       // out3
    sub     v5.4s, v20.4s, v24.4s       // out4 = a3 - b3
    sub     v6.4s, v19.4s, v23.4s       // out5 = a2 - b2
    sub     v7.4s, v18.4s, v22.4s       // out6 = a1 - b1
    sub     v16.4s, v17.4s, v21.4s      // out7 = a0 - b0

    srshl   v1.4s, v1.4s, v28.4s
    srshl   v2.4s, v2.4s, v28.4s
    srshl   v3.4s, v3.4s, v28.4s
    srshl   v4.4s, v4.4s, v28.4s
    srshl   v5.4s, v5.4s, v28.4s
    srshl   v6.4s, v6.4s, v28.4s
    srshl   v7.4s, v7.4s, v28.4s
    srshl   v16.4s, v16.4s, v28.4s

    smax    v1.4s, v1.4s, v29.4s
    smax    v2.4s, v2.4s, v29.4s
    smax    v3.4s, v3.4s, v29.4s
    smax    v4.4s, v4.4s, v29.4s
    smax    v5.4s, v5.4s, v29.4s
    smax    v6.4s, v6.4s, v29.4s
    smax    v7.4s, v7.4s, v29.4s
    smax    v16.4s, v16.4s, v29.4s

    smin    v1.4s, v1.4s, v30.4s
    smin    v2.4s, v2.4s, v30.4s
    smin    v3.4s, v3.4s, v30.4s
    smin    v4.4s, v4.4s, v30.4s
    smin    v5.4s, v5.4s, v30.4s
    smin    v6.4s, v6.4s, v30.4s
    smin    v7.4s, v7.4s, v30.4s
    smin    v16.4s, v16.4s, v30.4s

    xtn     v1.4h, v1.4s
    xtn     v2.4h, v2.4s
    xtn     v3.4h, v3.4s
    xtn     v4.4h, v4.4s
    xtn     v5.4h, v5.4s
    xtn     v6.4h, v6.4s
    xtn     v7.4h, v7.4s
    xtn     v16.4h, v16.4s

    mov     x8, x1
    str     d1, [x8]; add x8, x8, x6
    str     d2, [x8]; add x8, x8, x6
    str     d3, [x8]; add x8, x8, x6
    str     d4, [x8]; add x8, x8, x6
    str     d5, [x8]; add x8, x8, x6
    str     d6, [x8]; add x8, x8, x6
    str     d7, [x8]; add x8, x8, x6
    str     d16, [x8]

    add     x0, x0, #8
    add     x1, x1, #8
    subs    w2, w2, #4
    b.gt    .Ldct8_loop
    ret
    .size svt_itx1d_dct2_8_asm, .-svt_itx1d_dct2_8_asm


// ============================================================================
// void svt_itx1d_mat_asm(
//     const int16_t* src, int16_t* dst, const int16_t* mat,
//     int n, int line, int shift, int coef_min, int coef_max)
//
// Generic 1D matrix transform for ADST / FDST / DDTX / FDDT of size n in {4, 8, 16}.
// mat is laid out as mat[k * n + out_j] (n x n int16_t).
// Processes 4 output rows x 4 lines simultaneously (16-way MACs per 4 input loads).
// Leaf function using only caller-saved registers.
// ============================================================================
    .p2align 5
    .global svt_itx1d_mat_asm
    .hidden svt_itx1d_mat_asm
    .type svt_itx1d_mat_asm, %function
svt_itx1d_mat_asm:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    lsl     x19, x4, #1             // stride_b = line * 2
    lsl     x20, x3, #1             // mat_row_b = n * 2
    neg     w5, w5
    dup     v28.4s, w5              // -shift
    dup     v29.4s, w6              // coef_min
    dup     v30.4s, w7              // coef_max

    mov     w21, w4                 // rem_lines = line
.Lmat_line_loop:
    mov     w22, #0                 // out_j = 0 (step 4)
    mov     x8, x1                  // dst_out = dst
.Lmat_out4_loop:
    movi    v16.4s, #0              // out[j+0]
    movi    v17.4s, #0              // out[j+1]
    movi    v18.4s, #0              // out[j+2]
    movi    v19.4s, #0              // out[j+3]

    mov     x9, x0                  // src_k = src
    add     x10, x2, x22, lsl #1    // mat_k = mat + out_j * 2
    mov     w11, w3                 // k = n
.Lmat_k_loop:
    ldr     d0, [x9]                // src[k][0..3]
    add     x9, x9, x19
    ldr     d1, [x10]               // mat[k][j+0..j+3]
    add     x10, x10, x20
    smlal   v16.4s, v0.4h, v1.h[0]
    smlal   v17.4s, v0.4h, v1.h[1]
    smlal   v18.4s, v0.4h, v1.h[2]
    smlal   v19.4s, v0.4h, v1.h[3]
    subs    w11, w11, #1
    b.ne    .Lmat_k_loop

    srshl   v16.4s, v16.4s, v28.4s
    srshl   v17.4s, v17.4s, v28.4s
    srshl   v18.4s, v18.4s, v28.4s
    srshl   v19.4s, v19.4s, v28.4s
    smax    v16.4s, v16.4s, v29.4s
    smax    v17.4s, v17.4s, v29.4s
    smax    v18.4s, v18.4s, v29.4s
    smax    v19.4s, v19.4s, v29.4s
    smin    v16.4s, v16.4s, v30.4s
    smin    v17.4s, v17.4s, v30.4s
    smin    v18.4s, v18.4s, v30.4s
    smin    v19.4s, v19.4s, v30.4s
    xtn     v16.4h, v16.4s
    xtn     v17.4h, v17.4s
    xtn     v18.4h, v18.4s
    xtn     v19.4h, v19.4s

    str     d16, [x8]; add x8, x8, x19
    str     d17, [x8]; add x8, x8, x19
    str     d18, [x8]; add x8, x8, x19
    str     d19, [x8]; add x8, x8, x19

    add     w22, w22, #4
    cmp     w22, w3
    b.lt    .Lmat_out4_loop

    add     x0, x0, #8
    add     x1, x1, #8
    subs    w21, w21, #4
    b.gt    .Lmat_line_loop

    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret
    .size svt_itx1d_mat_asm, .-svt_itx1d_mat_asm


// ============================================================================
// void svt_itx1d_dct2_16_asm(
//     const int16_t* src, int16_t* dst, const int16_t* odd8x8,
//     const int16_t* ev4x4, int line, int shift, int coef_min, int coef_max)
//
// Exact butterfly of inv_txfm_dct2_size16_c, 4 lines per iteration.
// odd8x8[m*8 + k] = tx_kernel_dct2_size16[INV][2*m+1][k] (m=0..7, k=0..7)
// ev4x4[m*4 + k]  = tx_kernel_dct2_size16[INV][4*m+2][k] (m=0..3, k=0..3)
// All 16 intermediate accumulators (a[0..7], b[0..7]) stay in NEON registers!
// ============================================================================
    .p2align 5
    .global svt_itx1d_dct2_16_asm
    .hidden svt_itx1d_dct2_16_asm
    .type svt_itx1d_dct2_16_asm, %function
svt_itx1d_dct2_16_asm:
    stp     x29, x30, [sp, #-48]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]

    lsl     x19, x4, #1             // stride_b = line * 2
    lsl     x20, x19, #1            // 2 * stride_b
    lsl     x21, x19, #2            // 4 * stride_b
    neg     w5, w5
    dup     v28.4s, w5              // -shift
    dup     v29.4s, w6              // coef_min
    dup     v30.4s, w7              // coef_max
    adrp    x22, .Ldct8_consts
    add     x22, x22, :lo12:.Ldct8_consts
    ldr     q7, [x22]               // {64[0], 83[1], 35[2], ...}

.Ldct16_loop:
    // ---- Stage 1: Compute e[0..1], f[0..1] -> c[0..3] (in v0..v3) ----
    // src[0], src[4], src[8], src[12]
    ldr     d16, [x0]               // s0
    add     x8, x0, x21
    ldr     d17, [x8]               // s4
    add     x8, x8, x21
    ldr     d18, [x8]               // s8
    add     x8, x8, x21
    ldr     d19, [x8]               // s12

    smull   v20.4s, v16.4h, v7.h[0] // 64*s0
    smull   v21.4s, v18.4h, v7.h[0] // 64*s8
    add     v22.4s, v20.4s, v21.4s  // e0
    sub     v23.4s, v20.4s, v21.4s  // e1

    smull   v20.4s, v17.4h, v7.h[1]
    smlal   v20.4s, v19.4h, v7.h[2] // f0 = 83*s4 + 35*s12
    smull   v21.4s, v17.4h, v7.h[2]
    smlsl   v21.4s, v19.4h, v7.h[1] // f1 = 35*s4 - 83*s12

    add     v0.4s, v22.4s, v20.4s   // c0 = e0 + f0
    add     v1.4s, v23.4s, v21.4s   // c1 = e1 + f1
    sub     v2.4s, v23.4s, v21.4s   // c2 = e1 - f1
    sub     v3.4s, v22.4s, v20.4s   // c3 = e0 - f0

    // ---- Stage 2: d[0..3] (in v24..v27) from s2, s6, s10, s14 via ev4x4 ----
    // Note: indexed .h[i] requires v0..v15 -> load ev4x4 row into d5 (v5).
    add     x8, x0, x20             // src + 2*stride
    mov     x9, x3                  // ev4x4
    ldr     d4, [x8]; add x8, x8, x21   // s2
    ldr     d5, [x9], #8
    smull   v24.4s, v4.4h, v5.h[0]
    smull   v25.4s, v4.4h, v5.h[1]
    smull   v26.4s, v4.4h, v5.h[2]
    smull   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]; add x8, x8, x21   // s6
    ldr     d5, [x9], #8
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]; add x8, x8, x21   // s10
    ldr     d5, [x9], #8
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]                    // s14
    ldr     d5, [x9]
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    // a[0..7] -> v16..v23 (a[0..3]=c+d, a[4..7]=c[3..0]-d[3..0])
    add     v16.4s, v0.4s, v24.4s   // a0
    add     v17.4s, v1.4s, v25.4s   // a1
    add     v18.4s, v2.4s, v26.4s   // a2
    add     v19.4s, v3.4s, v27.4s   // a3
    sub     v20.4s, v3.4s, v27.4s   // a4
    sub     v21.4s, v2.4s, v26.4s   // a5
    sub     v22.4s, v1.4s, v25.4s   // a6
    sub     v23.4s, v0.4s, v24.4s   // a7

    // ---- Stage 3: b[0..7] -> v0..v3, v24..v27 from odd inputs s1,s3,...,s15 via odd8x8 ----

    add     x8, x0, x19             // src + 1*stride
    mov     x9, x2                  // odd8x8
    ldr     d4, [x8]; add x8, x8, x20   // s1
    ldr     q5, [x9], #16           // odd8x8[0][0..7] (v5 is in v0..v15 -> indexed .h[0..7] LEGAL!)
    smull   v0.4s,  v4.4h, v5.h[0]
    smull   v1.4s,  v4.4h, v5.h[1]
    smull   v2.4s,  v4.4h, v5.h[2]
    smull   v3.4s,  v4.4h, v5.h[3]
    smull   v24.4s, v4.4h, v5.h[4]
    smull   v25.4s, v4.4h, v5.h[5]
    smull   v26.4s, v4.4h, v5.h[6]
    smull   v27.4s, v4.4h, v5.h[7]

    mov     w10, #7                 // remaining 7 odd inputs (s3,s5,s7,s9,s11,s13,s15)
.Ldct16_odd_loop:
    ldr     d4, [x8]; add x8, x8, x20
    ldr     q5, [x9], #16
    smlal   v0.4s,  v4.4h, v5.h[0]
    smlal   v1.4s,  v4.4h, v5.h[1]
    smlal   v2.4s,  v4.4h, v5.h[2]
    smlal   v3.4s,  v4.4h, v5.h[3]
    smlal   v24.4s, v4.4h, v5.h[4]
    smlal   v25.4s, v4.4h, v5.h[5]
    smlal   v26.4s, v4.4h, v5.h[6]
    smlal   v27.4s, v4.4h, v5.h[7]
    subs    w10, w10, #1
    b.ne    .Ldct16_odd_loop

    // ---- Stage 4: Final butterfly & store 16 outputs ----
    // out[0..7] = a[0..7] + b[0..7], out[8..15] = a[7..0] - b[7..0]
    mov     x8, x1                  // dst + 0
    add     x9, x1, x19, lsl #4     // dst + 16*stride
    sub     x9, x9, x19             // dst + 15*stride (counts down!)

    // Pair (0, 15), (1, 14), (2, 13), (3, 12)
    add     v4.4s, v16.4s, v0.4s;   sub v5.4s, v16.4s, v0.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v17.4s, v1.4s;   sub v5.4s, v17.4s, v1.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v18.4s, v2.4s;   sub v5.4s, v18.4s, v2.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v19.4s, v3.4s;   sub v5.4s, v19.4s, v3.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    // Pair (4, 11), (5, 10), (6, 9), (7, 8)
    add     v4.4s, v20.4s, v24.4s;  sub v5.4s, v20.4s, v24.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v21.4s, v25.4s;  sub v5.4s, v21.4s, v25.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v22.4s, v26.4s;  sub v5.4s, v22.4s, v26.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v23.4s, v27.4s;  sub v5.4s, v23.4s, v27.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]
    str     d5, [x9]

    add     x0, x0, #8
    add     x1, x1, #8
    subs    w4, w4, #4
    b.gt    .Ldct16_loop

    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #48
    ret
    .size svt_itx1d_dct2_16_asm, .-svt_itx1d_dct2_16_asm


// ============================================================================
// void svt_itx1d_dct2_32_asm(
//     const int16_t* src, int16_t* dst, const int16_t* odd16x16,
//     const int16_t* ev8x8, const int16_t* ev4x4,
//     int line, int shift, int coef_min, int coef_max)
//
// Note: 9th arg coef_max is at [sp, #0] on entry.
// Exact 5-level butterfly of inv_txfm_dct2_size32_c, 4 lines per iteration.
// Stores a[0..15] (256 bytes) on stack, then computes b[0..7] and b[8..15]
// in two 8-output passes over the 16 odd inputs (zero register pressure!).
// ============================================================================
    .p2align 5
    .global svt_itx1d_dct2_32_asm
    .hidden svt_itx1d_dct2_32_asm
    .type svt_itx1d_dct2_32_asm, %function
svt_itx1d_dct2_32_asm:
    ldr     w12, [sp]               // coef_max (9th arg)
    stp     x29, x30, [sp, #-320]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    // [sp, #64 .. #319] = 256 bytes for int32x4_t a[16]

    lsl     x19, x5, #1             // stride_b = line * 2
    lsl     x20, x19, #1            // 2 * stride_b
    lsl     x21, x19, #2            // 4 * stride_b
    lsl     x22, x19, #3            // 8 * stride_b
    neg     w6, w6
    dup     v28.4s, w6              // -shift
    dup     v29.4s, w7              // coef_min
    dup     v30.4s, w12             // coef_max
    adrp    x23, .Ldct8_consts
    add     x23, x23, :lo12:.Ldct8_consts
    ldr     q7, [x23]               // {64[0], 83[1], 35[2], ...}
    add     x24, sp, #64            // &a[0]

.Ldct32_loop:
    // ---- Stage 1: g[0..1], h[0..1] -> e[0..3] (in v0..v3) from s0,s8,s16,s24 ----
    ldr     d16, [x0]               // s0
    add     x8, x0, x22
    ldr     d17, [x8]               // s8
    add     x8, x8, x22
    ldr     d18, [x8]               // s16
    add     x8, x8, x22
    ldr     d19, [x8]               // s24

    smull   v20.4s, v16.4h, v7.h[0] // 64*s0
    smull   v21.4s, v18.4h, v7.h[0] // 64*s16
    add     v22.4s, v20.4s, v21.4s  // g0
    sub     v23.4s, v20.4s, v21.4s  // g1

    smull   v20.4s, v17.4h, v7.h[1]
    smlal   v20.4s, v19.4h, v7.h[2] // h0 = 83*s8 + 35*s24
    smull   v21.4s, v17.4h, v7.h[2]
    smlsl   v21.4s, v19.4h, v7.h[1] // h1 = 35*s8 - 83*s24

    add     v0.4s, v22.4s, v20.4s   // e0
    add     v1.4s, v23.4s, v21.4s   // e1
    sub     v2.4s, v23.4s, v21.4s   // e2
    sub     v3.4s, v22.4s, v20.4s   // e3

    // ---- Stage 2: f[0..3] (in v24..v27) from s4,s12,s20,s28 via ev4x4 (x4) ----
    add     x8, x0, x21             // src + 4*stride
    mov     x9, x4
    ldr     d4, [x8]; add x8, x8, x22   // s4
    ldr     d5, [x9], #8
    smull   v24.4s, v4.4h, v5.h[0]
    smull   v25.4s, v4.4h, v5.h[1]
    smull   v26.4s, v4.4h, v5.h[2]
    smull   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]; add x8, x8, x22   // s12
    ldr     d5, [x9], #8
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]; add x8, x8, x22   // s20
    ldr     d5, [x9], #8
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    ldr     d4, [x8]                    // s28
    ldr     d5, [x9]
    smlal   v24.4s, v4.4h, v5.h[0]
    smlal   v25.4s, v4.4h, v5.h[1]
    smlal   v26.4s, v4.4h, v5.h[2]
    smlal   v27.4s, v4.4h, v5.h[3]

    // c[0..7] -> v16..v23
    add     v16.4s, v0.4s, v24.4s   // c0
    add     v17.4s, v1.4s, v25.4s   // c1
    add     v18.4s, v2.4s, v26.4s   // c2
    add     v19.4s, v3.4s, v27.4s   // c3
    sub     v20.4s, v3.4s, v27.4s   // c4
    sub     v21.4s, v2.4s, v26.4s   // c5
    sub     v22.4s, v1.4s, v25.4s   // c6
    sub     v23.4s, v0.4s, v24.4s   // c7

    // ---- Stage 3: d[0..7] (in v0..v3, v24..v27) from s2,s6,...,s30 via ev8x8 (x3) ----
    add     x8, x0, x20             // src + 2*stride
    mov     x9, x3
    ldr     d4, [x8]; add x8, x8, x21   // s2
    ldr     q5, [x9], #16
    smull   v0.4s,  v4.4h, v5.h[0]
    smull   v1.4s,  v4.4h, v5.h[1]
    smull   v2.4s,  v4.4h, v5.h[2]
    smull   v3.4s,  v4.4h, v5.h[3]
    smull   v24.4s, v4.4h, v5.h[4]
    smull   v25.4s, v4.4h, v5.h[5]
    smull   v26.4s, v4.4h, v5.h[6]
    smull   v27.4s, v4.4h, v5.h[7]

    mov     w10, #7
.Ldct32_d_loop:
    ldr     d4, [x8]; add x8, x8, x21
    ldr     q5, [x9], #16
    smlal   v0.4s,  v4.4h, v5.h[0]
    smlal   v1.4s,  v4.4h, v5.h[1]
    smlal   v2.4s,  v4.4h, v5.h[2]
    smlal   v3.4s,  v4.4h, v5.h[3]
    smlal   v24.4s, v4.4h, v5.h[4]
    smlal   v25.4s, v4.4h, v5.h[5]
    smlal   v26.4s, v4.4h, v5.h[6]
    smlal   v27.4s, v4.4h, v5.h[7]
    subs    w10, w10, #1
    b.ne    .Ldct32_d_loop

    // Form a[0..15] and spill to [x24]: a[k]=c[k]+d[k], a[8+k]=c[7-k]-d[7-k]
    add     v4.4s, v16.4s, v0.4s;   add v5.4s, v17.4s, v1.4s
    stp     q4, q5, [x24, #0]       // a0, a1
    add     v4.4s, v18.4s, v2.4s;   add v5.4s, v19.4s, v3.4s
    stp     q4, q5, [x24, #32]      // a2, a3
    add     v4.4s, v20.4s, v24.4s;  add v5.4s, v21.4s, v25.4s
    stp     q4, q5, [x24, #64]      // a4, a5
    add     v4.4s, v22.4s, v26.4s;  add v5.4s, v23.4s, v27.4s
    stp     q4, q5, [x24, #96]      // a6, a7
    sub     v4.4s, v23.4s, v27.4s;  sub v5.4s, v22.4s, v26.4s
    stp     q4, q5, [x24, #128]     // a8, a9
    sub     v4.4s, v21.4s, v25.4s;  sub v5.4s, v20.4s, v24.4s
    stp     q4, q5, [x24, #160]     // a10, a11
    sub     v4.4s, v19.4s, v3.4s;   sub v5.4s, v18.4s, v2.4s
    stp     q4, q5, [x24, #192]     // a12, a13
    sub     v4.4s, v17.4s, v1.4s;   sub v5.4s, v16.4s, v0.4s
    stp     q4, q5, [x24, #224]     // a14, a15

    // ---- Stage 4: Compute b[0..15] in TWO 8-output halves -> store all 32 outputs ----
    // odd16x16 layout: for each m=0..15, 16 int16_t entries (32 bytes):
    //   [0..7] = cols 0..7 (first pass), [8..15] = cols 8..15 (second pass).
    // Half 0: b[0..7] -> out[0..7] and out[31..24]
    add     x8, x0, x19             // src + 1*stride
    mov     x9, x2                  // odd16x16 + 0
    ldr     d4, [x8]; add x8, x8, x20
    ldr     q5, [x9], #32
    smull   v0.4s,  v4.4h, v5.h[0]
    smull   v1.4s,  v4.4h, v5.h[1]
    smull   v2.4s,  v4.4h, v5.h[2]
    smull   v3.4s,  v4.4h, v5.h[3]
    smull   v24.4s, v4.4h, v5.h[4]
    smull   v25.4s, v4.4h, v5.h[5]
    smull   v26.4s, v4.4h, v5.h[6]
    smull   v27.4s, v4.4h, v5.h[7]

    mov     w10, #15
.Ldct32_b0_loop:
    ldr     d4, [x8]; add x8, x8, x20
    ldr     q5, [x9], #32
    smlal   v0.4s,  v4.4h, v5.h[0]
    smlal   v1.4s,  v4.4h, v5.h[1]
    smlal   v2.4s,  v4.4h, v5.h[2]
    smlal   v3.4s,  v4.4h, v5.h[3]
    smlal   v24.4s, v4.4h, v5.h[4]
    smlal   v25.4s, v4.4h, v5.h[5]
    smlal   v26.4s, v4.4h, v5.h[6]
    smlal   v27.4s, v4.4h, v5.h[7]
    subs    w10, w10, #1
    b.ne    .Ldct32_b0_loop

    mov     x8, x1                  // dst + 0
    add     x9, x1, x19, lsl #5     // dst + 32*stride
    sub     x9, x9, x19             // dst + 31*stride

    ldp     q16, q17, [x24, #0]
    ldp     q18, q19, [x24, #32]
    ldp     q20, q21, [x24, #64]
    ldp     q22, q23, [x24, #96]

    // Emit pairs (0,31) .. (7,24)
    add     v4.4s, v16.4s, v0.4s;   sub v5.4s, v16.4s, v0.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v17.4s, v1.4s;   sub v5.4s, v17.4s, v1.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v18.4s, v2.4s;   sub v5.4s, v18.4s, v2.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v19.4s, v3.4s;   sub v5.4s, v19.4s, v3.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v20.4s, v24.4s;  sub v5.4s, v20.4s, v24.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v21.4s, v25.4s;  sub v5.4s, v21.4s, v25.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v22.4s, v26.4s;  sub v5.4s, v22.4s, v26.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    add     v4.4s, v23.4s, v27.4s;  sub v5.4s, v23.4s, v27.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x8]; add x8, x8, x19
    str     d5, [x9]; sub x9, x9, x19

    // Save x8 (dst+8*stride), x9 (dst+23*stride) across second odd pass
    mov     x11, x8
    mov     x12, x9

    // Half 1: b[8..15] -> out[8..15] and out[23..16]
    add     x8, x0, x19             // src + 1*stride
    add     x9, x2, #16             // odd16x16 + 8*2 (cols 8..15)
    ldr     d4, [x8]; add x8, x8, x20
    ldr     q5, [x9], #32
    smull   v0.4s,  v4.4h, v5.h[0]
    smull   v1.4s,  v4.4h, v5.h[1]
    smull   v2.4s,  v4.4h, v5.h[2]
    smull   v3.4s,  v4.4h, v5.h[3]
    smull   v24.4s, v4.4h, v5.h[4]
    smull   v25.4s, v4.4h, v5.h[5]
    smull   v26.4s, v4.4h, v5.h[6]
    smull   v27.4s, v4.4h, v5.h[7]

    mov     w10, #15
.Ldct32_b1_loop:
    ldr     d4, [x8]; add x8, x8, x20
    ldr     q5, [x9], #32
    smlal   v0.4s,  v4.4h, v5.h[0]
    smlal   v1.4s,  v4.4h, v5.h[1]
    smlal   v2.4s,  v4.4h, v5.h[2]
    smlal   v3.4s,  v4.4h, v5.h[3]
    smlal   v24.4s, v4.4h, v5.h[4]
    smlal   v25.4s, v4.4h, v5.h[5]
    smlal   v26.4s, v4.4h, v5.h[6]
    smlal   v27.4s, v4.4h, v5.h[7]
    subs    w10, w10, #1
    b.ne    .Ldct32_b1_loop

    ldp     q16, q17, [x24, #128]
    ldp     q18, q19, [x24, #160]
    ldp     q20, q21, [x24, #192]
    ldp     q22, q23, [x24, #224]

    // Emit pairs (8,23) .. (15,16)
    add     v4.4s, v16.4s, v0.4s;   sub v5.4s, v16.4s, v0.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v17.4s, v1.4s;   sub v5.4s, v17.4s, v1.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v18.4s, v2.4s;   sub v5.4s, v18.4s, v2.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v19.4s, v3.4s;   sub v5.4s, v19.4s, v3.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v20.4s, v24.4s;  sub v5.4s, v20.4s, v24.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v21.4s, v25.4s;  sub v5.4s, v21.4s, v25.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v22.4s, v26.4s;  sub v5.4s, v22.4s, v26.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]; add x11, x11, x19
    str     d5, [x12]; sub x12, x12, x19

    add     v4.4s, v23.4s, v27.4s;  sub v5.4s, v23.4s, v27.4s
    srshl   v4.4s, v4.4s, v28.4s;   srshl v5.4s, v5.4s, v28.4s
    smax    v4.4s, v4.4s, v29.4s;   smax  v5.4s, v5.4s, v29.4s
    smin    v4.4s, v4.4s, v30.4s;   smin  v5.4s, v5.4s, v30.4s
    xtn     v4.4h, v4.4s;           xtn   v5.4h, v5.4s
    str     d4, [x11]
    str     d5, [x12]

    add     x0, x0, #8
    add     x1, x1, #8
    subs    w5, w5, #4
    b.gt    .Ldct32_loop

    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #320
    ret
    .size svt_itx1d_dct2_32_asm, .-svt_itx1d_dct2_32_asm


// ============================================================================
// void svt_itx_add_lbd_asm(
//     const int16_t* res, uint8_t* dest, int stride,
//     int width, int height, int dbl_x, int dbl_y)
//
// Adds int16_t residual[height][width] to 8-bit dest and clips to [0, 255].
// Supports pixel doubling (dbl_x when txw==64, dbl_y when txh==64). Leaf fn.
// ============================================================================
    .p2align 5
    .global svt_itx_add_lbd_asm
    .hidden svt_itx_add_lbd_asm
    .type svt_itx_add_lbd_asm, %function
svt_itx_add_lbd_asm:
    sxtw    x2, w2                  // stride
    cbnz    w5, .Ladd_dblx
    cbnz    w6, .Ladd_dbly

    // Normal: !dbl_x && !dbl_y
    cmp     w3, #4
    b.eq    .Ladd_w4
.Ladd_w8_row:
    mov     x7, x1
    mov     w8, w3
.Ladd_w8_col:
    ldr     q0, [x0], #16
    ldr     d1, [x7]
    uaddw   v0.8h, v0.8h, v1.8b
    sqxtun  v0.8b, v0.8h
    str     d0, [x7], #8
    subs    w8, w8, #8
    b.gt    .Ladd_w8_col
    add     x1, x1, x2
    subs    w4, w4, #1
    b.gt    .Ladd_w8_row
    ret

.Ladd_w4:
    ldr     d0, [x0], #8
    ldr     s1, [x1]
    uaddw   v0.8h, v0.8h, v1.8b
    sqxtun  v0.8b, v0.8h
    str     s0, [x1]
    add     x1, x1, x2
    subs    w4, w4, #1
    b.gt    .Ladd_w4
    ret

    // !dbl_x && dbl_y (width in {4,8,16,32}, height == 32 -> 64 rows)
.Ladd_dbly:
    cmp     w3, #4
    b.eq    .Ladd_dbly_w4
.Ladd_dbly_w8_row:
    mov     x7, x1
    add     x9, x1, x2
    mov     w8, w3
.Ladd_dbly_w8_col:
    ldr     q0, [x0], #16
    ldr     d1, [x7]
    ldr     d2, [x9]
    uaddw   v3.8h, v0.8h, v1.8b
    uaddw   v4.8h, v0.8h, v2.8b
    sqxtun  v3.8b, v3.8h
    sqxtun  v4.8b, v4.8h
    str     d3, [x7], #8
    str     d4, [x9], #8
    subs    w8, w8, #8
    b.gt    .Ladd_dbly_w8_col
    add     x1, x1, x2, lsl #1
    subs    w4, w4, #1
    b.gt    .Ladd_dbly_w8_row
    ret

.Ladd_dbly_w4:
    ldr     d0, [x0], #8
    ldr     s1, [x1]
    ldr     s2, [x1, x2]
    uaddw   v3.8h, v0.8h, v1.8b
    uaddw   v4.8h, v0.8h, v2.8b
    sqxtun  v3.8b, v3.8h
    sqxtun  v4.8b, v4.8h
    str     s3, [x1]
    str     s4, [x1, x2]
    add     x1, x1, x2, lsl #1
    subs    w4, w4, #1
    b.gt    .Ladd_dbly_w4
    ret

    // dbl_x (width == 32 -> 64 cols), with optional dbl_y
.Ladd_dblx:
    cbnz    w6, .Ladd_dblxy
.Ladd_dblx_row:
    mov     x7, x1
    mov     w8, #4                  // 32 / 8 = 4 groups -> 64 output pixels
.Ladd_dblx_col:
    ldr     q0, [x0], #16
    zip1    v1.8h, v0.8h, v0.8h     // double pixels 0..3 -> 8 int16s
    zip2    v2.8h, v0.8h, v0.8h     // double pixels 4..7 -> 8 int16s
    ldr     q3, [x7]
    uaddw   v1.8h, v1.8h, v3.8b
    uaddw2  v2.8h, v2.8h, v3.16b
    sqxtun  v1.8b, v1.8h
    sqxtun2 v1.16b, v2.8h
    str     q1, [x7], #16
    subs    w8, w8, #1
    b.ne    .Ladd_dblx_col
    add     x1, x1, x2
    subs    w4, w4, #1
    b.gt    .Ladd_dblx_row
    ret

.Ladd_dblxy:
    mov     x7, x1
    add     x9, x1, x2
    mov     w8, #4
.Ladd_dblxy_col:
    ldr     q0, [x0], #16
    zip1    v1.8h, v0.8h, v0.8h
    zip2    v2.8h, v0.8h, v0.8h
    ldr     q3, [x7]
    ldr     q4, [x9]
    uaddw   v5.8h, v1.8h, v3.8b
    uaddw2  v6.8h, v2.8h, v3.16b
    sqxtun  v5.8b, v5.8h
    sqxtun2 v5.16b, v6.8h
    str     q5, [x7], #16
    uaddw   v5.8h, v1.8h, v4.8b
    uaddw2  v6.8h, v2.8h, v4.16b
    sqxtun  v5.8b, v5.8h
    sqxtun2 v5.16b, v6.8h
    str     q5, [x9], #16
    subs    w8, w8, #1
    b.ne    .Ladd_dblxy_col
    add     x1, x1, x2, lsl #1
    subs    w4, w4, #1
    b.gt    .Ladd_dblxy
    ret
    .size svt_itx_add_lbd_asm, .-svt_itx_add_lbd_asm


// ============================================================================
// void svt_cctx_rotate_asm(
//     int32_t* c1, int32_t* c2, int ncoeffs,
//     int32_t cos_t, int32_t sin_t, int32_t min_val, int32_t max_val)
//
// In-place 2x2 cross-chroma rotation with exact 64-bit ROUND_POWER_OF_TWO_SIGNED_64(..., 8)
// and clamp [min_val, max_val]. ncoeffs is a multiple of 4 (16..1024). Leaf fn.
//   out_c1 = clamp(round_signed((int64)cos_t*c1 + (int64)sin_t*c2, 8), min_val, max_val)
//   out_c2 = clamp(round_signed(-(int64)sin_t*c1 + (int64)cos_t*c2, 8), min_val, max_val)
// ============================================================================
    .p2align 5
    .global svt_cctx_rotate_asm
    .hidden svt_cctx_rotate_asm
    .type svt_cctx_rotate_asm, %function
svt_cctx_rotate_asm:
    dup     v24.4s, w3              // cos_t
    dup     v25.4s, w4              // sin_t
    dup     v26.4s, w5              // min_val
    dup     v27.4s, w6              // max_val
    mov     x7, #128
    dup     v28.2d, x7              // 1 << (CCTX_PREC_BITS - 1) = 128

.Lcctx_loop:
    ldr     q0, [x0]                // c1[0..3]
    ldr     q1, [x1]                // c2[0..3]

    // tmp0 = cos_t * c1 + sin_t * c2 (int64x2 x 2)
    smull   v2.2d,  v0.2s, v24.2s
    smlal   v2.2d,  v1.2s, v25.2s
    smull2  v3.2d,  v0.4s, v24.4s
    smlal2  v3.2d,  v1.4s, v25.4s

    // tmp1 = cos_t * c2 - sin_t * c1 (int64x2 x 2)
    smull   v4.2d,  v1.2s, v24.2s
    smlsl   v4.2d,  v0.2s, v25.2s
    smull2  v5.2d,  v1.4s, v24.4s
    smlsl2  v5.2d,  v0.4s, v25.4s

    // ROUND_POWER_OF_TWO_SIGNED_64(x, 8) = (x + 128 + (x < 0 ? -1 : 0)) >> 8
    cmlt    v16.2d, v2.2d, #0
    cmlt    v17.2d, v3.2d, #0
    cmlt    v18.2d, v4.2d, #0
    cmlt    v19.2d, v5.2d, #0
    add     v2.2d,  v2.2d, v28.2d
    add     v3.2d,  v3.2d, v28.2d
    add     v4.2d,  v4.2d, v28.2d
    add     v5.2d,  v5.2d, v28.2d
    add     v2.2d,  v2.2d, v16.2d
    add     v3.2d,  v3.2d, v17.2d
    add     v4.2d,  v4.2d, v18.2d
    add     v5.2d,  v5.2d, v19.2d
    sshr    v2.2d,  v2.2d, #8
    sshr    v3.2d,  v3.2d, #8
    sshr    v4.2d,  v4.2d, #8
    sshr    v5.2d,  v5.2d, #8

    xtn     v2.2s,  v2.2d
    xtn2    v2.4s,  v3.2d
    xtn     v4.2s,  v4.2d
    xtn2    v4.4s,  v5.2d

    smax    v2.4s,  v2.4s, v26.4s
    smax    v4.4s,  v4.4s, v26.4s
    smin    v2.4s,  v2.4s, v27.4s
    smin    v4.4s,  v4.4s, v27.4s

    str     q2, [x0], #16
    str     q4, [x1], #16
    subs    w2, w2, #4
    b.gt    .Lcctx_loop
    ret
    .size svt_cctx_rotate_asm, .-svt_cctx_rotate_asm

    .section .rodata
    .p2align 4
.Ldct8_consts:
    .hword  64, 83, 35, 89, 75, 50, 18, 0

    .section .note.GNU-stack,"",%progbits
