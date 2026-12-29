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

    .arch armv8.2-a+dotprod
    .text

// ============================================================================
// Common 8-tap horizontal SDOT row filter (produces 8 x int16 in dst_reg).
// Expects:
//   v0.8b   = halved 8-tap x_filter (int8)
//   v2..v4  = svt_kDotProdPermuteTbl[0..2]
//   v5.16b  = 0x80 (range shift)
//   v6.4s   = correction (8194 for SR, 16386 for JNT)
// Clobbers: v22..v27
// ============================================================================
.macro CONV8_H dst_reg, src_ptr, stride_reg
    ldr     q22, [\src_ptr]
    add     \src_ptr, \src_ptr, \stride_reg
    eor     v22.16b, v22.16b, v5.16b
    tbl     v23.16b, {v22.16b}, v2.16b
    tbl     v24.16b, {v22.16b}, v3.16b
    tbl     v25.16b, {v22.16b}, v4.16b
    mov     v26.16b, v6.16b
    mov     v27.16b, v6.16b
    sdot    v26.4s, v23.16b, v0.4b[0]
    sdot    v27.4s, v24.16b, v0.4b[0]
    sdot    v26.4s, v24.16b, v0.4b[1]
    sdot    v27.4s, v25.16b, v0.4b[1]
    shrn    \dst_reg\().4h, v26.4s, #2
    shrn2   \dst_reg\().8h, v27.4s, #2
.endm

// Rotate 5-row sliding window (v20, v21, v16, v17, v18) -> (v16, v17, v18, v19, v20)
.macro ROTATE_WIN5
    mov     v22.16b, v16.16b
    mov     v23.16b, v17.16b
    mov     v24.16b, v18.16b
    mov     v16.16b, v20.16b
    mov     v17.16b, v21.16b
    mov     v18.16b, v22.16b
    mov     v19.16b, v23.16b
    mov     v20.16b, v24.16b
.endm

// Single-reference 6-tap vertical filter -> uint8x8_t store
.macro CONV6_V_SR s0, s1, s2, s3, s4, s5, dst_ptr, stride_reg
    smull   v26.4s, \s0\().4h, v1.h[1]
    smull2  v27.4s, \s0\().8h, v1.h[1]
    smlal   v26.4s, \s1\().4h, v1.h[2]
    smlal2  v27.4s, \s1\().8h, v1.h[2]
    smlal   v26.4s, \s2\().4h, v1.h[3]
    smlal2  v27.4s, \s2\().8h, v1.h[3]
    smlal   v26.4s, \s3\().4h, v1.h[4]
    smlal2  v27.4s, \s3\().8h, v1.h[4]
    smlal   v26.4s, \s4\().4h, v1.h[5]
    smlal2  v27.4s, \s4\().8h, v1.h[5]
    smlal   v26.4s, \s5\().4h, v1.h[6]
    smlal2  v27.4s, \s5\().8h, v1.h[6]
    sqrshrn  v26.4h, v26.4s, #11
    sqrshrn2 v26.8h, v27.4s, #11
    sqxtun   v26.8b, v26.8h
    str      d26, [\dst_ptr]
    add      \dst_ptr, \dst_ptr, \stride_reg
.endm

// Compound 6-tap vertical core -> uint16x8_t in v26 (v29 = 1 << 19)
.macro CONV6_V_JNT_CORE s0, s1, s2, s3, s4, s5
    mov      v26.16b, v29.16b
    mov      v27.16b, v29.16b
    smlal    v26.4s, \s0\().4h, v1.h[1]
    smlal2   v27.4s, \s0\().8h, v1.h[1]
    smlal    v26.4s, \s1\().4h, v1.h[2]
    smlal2   v27.4s, \s1\().8h, v1.h[2]
    smlal    v26.4s, \s2\().4h, v1.h[3]
    smlal2   v27.4s, \s2\().8h, v1.h[3]
    smlal    v26.4s, \s3\().4h, v1.h[4]
    smlal2   v27.4s, \s3\().8h, v1.h[4]
    smlal    v26.4s, \s4\().4h, v1.h[5]
    smlal2   v27.4s, \s4\().8h, v1.h[5]
    smlal    v26.4s, \s5\().4h, v1.h[6]
    smlal2   v27.4s, \s5\().8h, v1.h[6]
    sqrshrun  v26.4h, v26.4s, #7
    sqrshrun2 v26.8h, v27.4s, #7
.endm

// Mode 0: store uint16x8_t to conv_dst
.macro JNT_EMIT_STORE s0, s1, s2, s3, s4, s5
    CONV6_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5
    str     q26, [x10]
    add     x10, x10, x3
.endm

// Mode 1: basic avg with conv_dst -> uint8x8_t to dst8
.macro JNT_EMIT_AVG s0, s1, s2, s3, s4, s5
    CONV6_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5
    ldr      q27, [x10]
    add      x10, x10, x3
    uhadd    v26.8h, v27.8h, v26.8h
    sub      v26.8h, v26.8h, v28.8h
    sqrshrun v26.8b, v26.8h, #4
    str      d26, [x11]
    add      x11, x11, x5
.endm

// Mode 2: dist_wtd avg with conv_dst -> uint8x8_t to dst8
.macro JNT_EMIT_DIST s0, s1, s2, s3, s4, s5
    CONV6_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5
    ldr      q25, [x10]
    add      x10, x10, x3
    smull    v24.4s, v25.4h, v7.h[0]
    smlal    v24.4s, v26.4h, v7.h[1]
    smull2   v27.4s, v25.8h, v7.h[0]
    smlal2   v27.4s, v26.8h, v7.h[1]
    shrn     v26.4h, v24.4s, #4
    shrn2    v26.8h, v27.4s, #4
    sub      v26.8h, v26.8h, v28.8h
    sqrshrun v26.8b, v26.8h, #4
    str      d26, [x11]
    add      x11, x11, x5
.endm


// ============================================================================
// void svt_convolve_2d_sr_6tap_dotprod_asm(
//     const uint8_t* src, int src_stride, uint8_t* dst, int dst_stride,
//     int w, int h, const int16_t* x_filter, const int16_t* y_filter,
//     const uint8_t* perm_tbl)
//
// Zero-spill fused 8-tap-H x 6-tap-V single-reference 2D convolve.
// w >= 8, w % 8 == 0, h >= 4, h % 4 == 0. Leaf function, zero stack usage.
// ============================================================================
    .p2align 5
    .global svt_convolve_2d_sr_6tap_dotprod_asm
    .hidden svt_convolve_2d_sr_6tap_dotprod_asm
    .type svt_convolve_2d_sr_6tap_dotprod_asm, %function
svt_convolve_2d_sr_6tap_dotprod_asm:
    ldr     x8, [sp]                // perm_tbl
    sxtw    x1, w1                  // src_stride
    sxtw    x3, w3                  // dst_stride

    ldr     q0, [x6]                // x_filter (int16x8)
    shrn    v0.8b, v0.8h, #1        // halved int8x8
    ldr     q1, [x7]                // y_filter (int16x8, taps 1..6 active)
    ldp     q2, q3, [x8, #0]
    ldr     q4, [x8, #32]
    movi    v5.16b, #0x80
    mov     w9, #8194               // ((128 << 7) + 4) / 2
    dup     v6.4s, w9

.Lsr6_col_loop:
    mov     x8, x0                  // s = src
    mov     x9, x2                  // d = dst
    mov     w10, w5                 // rem_h = h

    // Precompute 5 initial horizontal rows into v16..v20
    CONV8_H v16, x8, x1
    CONV8_H v17, x8, x1
    CONV8_H v18, x8, x1
    CONV8_H v19, x8, x1
    CONV8_H v20, x8, x1

    .p2align 4
.Lsr6_row_loop:
    CONV8_H    v21, x8, x1
    CONV6_V_SR v16, v17, v18, v19, v20, v21, x9, x3

    CONV8_H    v16, x8, x1
    CONV6_V_SR v17, v18, v19, v20, v21, v16, x9, x3

    CONV8_H    v17, x8, x1
    CONV6_V_SR v18, v19, v20, v21, v16, v17, x9, x3

    CONV8_H    v18, x8, x1
    CONV6_V_SR v19, v20, v21, v16, v17, v18, x9, x3

    subs    w10, w10, #4
    b.eq    .Lsr6_next_col
    ROTATE_WIN5
    b       .Lsr6_row_loop

.Lsr6_next_col:
    add     x0, x0, #8
    add     x2, x2, #8
    subs    w4, w4, #8
    b.ne    .Lsr6_col_loop
    ret
    .size svt_convolve_2d_sr_6tap_dotprod_asm, .-svt_convolve_2d_sr_6tap_dotprod_asm


// ============================================================================
// void svt_jnt_convolve_2d_6tap_dotprod_asm(
//     const uint8_t* src, int src_stride, uint16_t* conv_dst, int conv_stride,
//     uint8_t* dst8, int dst8_stride, int w, int h,
//     const int16_t* x_filter, const int16_t* y_filter, const uint8_t* perm_tbl,
//     int mode, int fwd_bck_packed)
//
// Zero-spill, zero-im_block fused 8-tap-H x 6-tap-V compound 2D convolve.
// mode: 0 = store uint16 to conv_dst, 1 = basic avg -> dst8, 2 = dist_wtd avg -> dst8.
// w >= 8, w % 8 == 0, h >= 4, h % 4 == 0. Leaf function, zero stack frame.
// ============================================================================
    .p2align 5
    .global svt_jnt_convolve_2d_6tap_dotprod_asm
    .hidden svt_jnt_convolve_2d_6tap_dotprod_asm
    .type svt_jnt_convolve_2d_6tap_dotprod_asm, %function
svt_jnt_convolve_2d_6tap_dotprod_asm:
    ldr     x8,  [sp, #0]           // x_filter
    ldr     x9,  [sp, #8]           // y_filter
    ldr     x12, [sp, #16]          // perm_tbl
    ldr     w13, [sp, #24]          // mode (0, 1, 2)
    ldr     w14, [sp, #32]          // fwd_bck_packed

    sxtw    x1, w1                  // src_stride
    sxtw    x3, w3
    lsl     x3, x3, #1              // conv_stride * sizeof(uint16_t)
    sxtw    x5, w5                  // dst8_stride

    ldr     q0, [x8]
    shrn    v0.8b, v0.8h, #1        // halved x_filter (int8x8)
    ldr     q1, [x9]                // y_filter (int16x8, taps 1..6 active)
    ldp     q2, q3, [x12, #0]
    ldr     q4, [x12, #32]
    movi    v5.16b, #0x80
    mov     w15, #16386             // ((128 << 7) + (1 << 14) + 4) / 2
    dup     v6.4s, w15
    fmov    s7, w14                 // v7.h[0] = fwd_offset, v7.h[1] = bck_offset
    mov     w15, #6144              // round_offset = (1 << 12) + (1 << 11)
    dup     v28.8h, w15
    mov     w15, #1
    lsl     w15, w15, #19           // offset_const = 1 << 19
    dup     v29.4s, w15

    cmp     w13, #1
    b.eq    .Ljnt6_avg_col
    b.gt    .Ljnt6_dist_col

// ---- Mode 0: Store uint16 compound buffer ----
.Ljnt6_store_col:
    mov     x8, x0
    mov     x10, x2
    mov     w12, w7
    CONV8_H v16, x8, x1
    CONV8_H v17, x8, x1
    CONV8_H v18, x8, x1
    CONV8_H v19, x8, x1
    CONV8_H v20, x8, x1
    .p2align 4
.Ljnt6_store_row:
    CONV8_H        v21, x8, x1
    JNT_EMIT_STORE v16, v17, v18, v19, v20, v21
    CONV8_H        v16, x8, x1
    JNT_EMIT_STORE v17, v18, v19, v20, v21, v16
    CONV8_H        v17, x8, x1
    JNT_EMIT_STORE v18, v19, v20, v21, v16, v17
    CONV8_H        v18, x8, x1
    JNT_EMIT_STORE v19, v20, v21, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt6_store_next
    ROTATE_WIN5
    b       .Ljnt6_store_row
.Ljnt6_store_next:
    add     x0, x0, #8
    add     x2, x2, #16
    subs    w6, w6, #8
    b.ne    .Ljnt6_store_col
    ret

// ---- Mode 1: Basic average with conv_dst -> dst8 ----
.Ljnt6_avg_col:
    mov     x8, x0
    mov     x10, x2
    mov     x11, x4
    mov     w12, w7
    CONV8_H v16, x8, x1
    CONV8_H v17, x8, x1
    CONV8_H v18, x8, x1
    CONV8_H v19, x8, x1
    CONV8_H v20, x8, x1
    .p2align 4
.Ljnt6_avg_row:
    CONV8_H      v21, x8, x1
    JNT_EMIT_AVG v16, v17, v18, v19, v20, v21
    CONV8_H      v16, x8, x1
    JNT_EMIT_AVG v17, v18, v19, v20, v21, v16
    CONV8_H      v17, x8, x1
    JNT_EMIT_AVG v18, v19, v20, v21, v16, v17
    CONV8_H      v18, x8, x1
    JNT_EMIT_AVG v19, v20, v21, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt6_avg_next
    ROTATE_WIN5
    b       .Ljnt6_avg_row
.Ljnt6_avg_next:
    add     x0, x0, #8
    add     x2, x2, #16
    add     x4, x4, #8
    subs    w6, w6, #8
    b.ne    .Ljnt6_avg_col
    ret

// ---- Mode 2: Distance-weighted average with conv_dst -> dst8 ----
.Ljnt6_dist_col:
    mov     x8, x0
    mov     x10, x2
    mov     x11, x4
    mov     w12, w7
    CONV8_H v16, x8, x1
    CONV8_H v17, x8, x1
    CONV8_H v18, x8, x1
    CONV8_H v19, x8, x1
    CONV8_H v20, x8, x1
    .p2align 4
.Ljnt6_dist_row:
    CONV8_H       v21, x8, x1
    JNT_EMIT_DIST v16, v17, v18, v19, v20, v21
    CONV8_H       v16, x8, x1
    JNT_EMIT_DIST v17, v18, v19, v20, v21, v16
    CONV8_H       v17, x8, x1
    JNT_EMIT_DIST v18, v19, v20, v21, v16, v17
    CONV8_H       v18, x8, x1
    JNT_EMIT_DIST v19, v20, v21, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt6_dist_next
    ROTATE_WIN5
    b       .Ljnt6_dist_row
.Ljnt6_dist_next:
    add     x0, x0, #8
    add     x2, x2, #16
    add     x4, x4, #8
    subs    w6, w6, #8
    b.ne    .Ljnt6_dist_col
    ret
    .size svt_jnt_convolve_2d_6tap_dotprod_asm, .-svt_jnt_convolve_2d_6tap_dotprod_asm


// ============================================================================
// 8-tap fused 2D macros using 8-slot ring buffer v16..v23 and scratch v24..v27, v30..v31.
// Zero rotations across every 8 rows, zero stack frame, zero im_block!
// ============================================================================
.macro CONV8_H8 dst_reg, src_ptr, stride_reg
    ldr     q24, [\src_ptr]
    add     \src_ptr, \src_ptr, \stride_reg
    eor     v24.16b, v24.16b, v5.16b
    tbl     v25.16b, {v24.16b}, v2.16b
    tbl     v26.16b, {v24.16b}, v3.16b
    tbl     v27.16b, {v24.16b}, v4.16b
    mov     v30.16b, v6.16b
    mov     v31.16b, v6.16b
    sdot    v30.4s, v25.16b, v0.4b[0]
    sdot    v31.4s, v26.16b, v0.4b[0]
    sdot    v30.4s, v26.16b, v0.4b[1]
    sdot    v31.4s, v27.16b, v0.4b[1]
    shrn    \dst_reg\().4h, v30.4s, #2
    shrn2   \dst_reg\().8h, v31.4s, #2
.endm

.macro CONV8_V_SR s0, s1, s2, s3, s4, s5, s6, s7, dst_ptr, stride_reg
    smull    v30.4s, \s0\().4h, v1.h[0]
    smull2   v31.4s, \s0\().8h, v1.h[0]
    smlal    v30.4s, \s1\().4h, v1.h[1]
    smlal2   v31.4s, \s1\().8h, v1.h[1]
    smlal    v30.4s, \s2\().4h, v1.h[2]
    smlal2   v31.4s, \s2\().8h, v1.h[2]
    smlal    v30.4s, \s3\().4h, v1.h[3]
    smlal2   v31.4s, \s3\().8h, v1.h[3]
    smlal    v30.4s, \s4\().4h, v1.h[4]
    smlal2   v31.4s, \s4\().8h, v1.h[4]
    smlal    v30.4s, \s5\().4h, v1.h[5]
    smlal2   v31.4s, \s5\().8h, v1.h[5]
    smlal    v30.4s, \s6\().4h, v1.h[6]
    smlal2   v31.4s, \s6\().8h, v1.h[6]
    smlal    v30.4s, \s7\().4h, v1.h[7]
    smlal2   v31.4s, \s7\().8h, v1.h[7]
    sqrshrn  v30.4h, v30.4s, #11
    sqrshrn2 v30.8h, v31.4s, #11
    sqxtun   v30.8b, v30.8h
    str      d30, [\dst_ptr]
    add      \dst_ptr, \dst_ptr, \stride_reg
.endm

.macro CONV8_V_JNT_CORE s0, s1, s2, s3, s4, s5, s6, s7
    mov       v30.16b, v29.16b
    mov       v31.16b, v29.16b
    smlal     v30.4s, \s0\().4h, v1.h[0]
    smlal2    v31.4s, \s0\().8h, v1.h[0]
    smlal     v30.4s, \s1\().4h, v1.h[1]
    smlal2    v31.4s, \s1\().8h, v1.h[1]
    smlal     v30.4s, \s2\().4h, v1.h[2]
    smlal2    v31.4s, \s2\().8h, v1.h[2]
    smlal     v30.4s, \s3\().4h, v1.h[3]
    smlal2    v31.4s, \s3\().8h, v1.h[3]
    smlal     v30.4s, \s4\().4h, v1.h[4]
    smlal2    v31.4s, \s4\().8h, v1.h[4]
    smlal     v30.4s, \s5\().4h, v1.h[5]
    smlal2    v31.4s, \s5\().8h, v1.h[5]
    smlal     v30.4s, \s6\().4h, v1.h[6]
    smlal2    v31.4s, \s6\().8h, v1.h[6]
    smlal     v30.4s, \s7\().4h, v1.h[7]
    smlal2    v31.4s, \s7\().8h, v1.h[7]
    sqrshrun  v30.4h, v30.4s, #7
    sqrshrun2 v30.8h, v31.4s, #7
.endm

.macro JNT8_EMIT_STORE s0, s1, s2, s3, s4, s5, s6, s7
    CONV8_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5, \s6, \s7
    str     q30, [x10]
    add     x10, x10, x3
.endm

.macro JNT8_EMIT_AVG s0, s1, s2, s3, s4, s5, s6, s7
    CONV8_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5, \s6, \s7
    ldr      q31, [x10]
    add      x10, x10, x3
    uhadd    v30.8h, v31.8h, v30.8h
    sub      v30.8h, v30.8h, v28.8h
    sqrshrun v30.8b, v30.8h, #4
    str      d30, [x11]
    add      x11, x11, x5
.endm

.macro JNT8_EMIT_DIST s0, s1, s2, s3, s4, s5, s6, s7
    CONV8_V_JNT_CORE \s0, \s1, \s2, \s3, \s4, \s5, \s6, \s7
    ldr      q25, [x10]
    add      x10, x10, x3
    smull    v24.4s, v25.4h, v7.h[0]
    smlal    v24.4s, v30.4h, v7.h[1]
    smull2   v31.4s, v25.8h, v7.h[0]
    smlal2   v31.4s, v30.8h, v7.h[1]
    shrn     v30.4h, v24.4s, #4
    shrn2    v30.8h, v31.4s, #4
    sub      v30.8h, v30.8h, v28.8h
    sqrshrun v30.8b, v30.8h, #4
    str      d30, [x11]
    add      x11, x11, x5
.endm


// ============================================================================
// void svt_convolve_2d_sr_8tap_dotprod_asm(
//     const uint8_t* src, int src_stride, uint8_t* dst, int dst_stride,
//     int w, int h, const int16_t* x_filter, const int16_t* y_filter,
//     const uint8_t* perm_tbl)
// ============================================================================
    .p2align 5
    .global svt_convolve_2d_sr_8tap_dotprod_asm
    .hidden svt_convolve_2d_sr_8tap_dotprod_asm
    .type svt_convolve_2d_sr_8tap_dotprod_asm, %function
svt_convolve_2d_sr_8tap_dotprod_asm:
    ldr     x8, [sp]
    sxtw    x1, w1
    sxtw    x3, w3

    ldr     q0, [x6]
    shrn    v0.8b, v0.8h, #1
    ldr     q1, [x7]
    ldp     q2, q3, [x8, #0]
    ldr     q4, [x8, #32]
    movi    v5.16b, #0x80
    mov     w9, #8194
    dup     v6.4s, w9

.Lsr8_col_loop:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w5

    CONV8_H8 v16, x8, x1
    CONV8_H8 v17, x8, x1
    CONV8_H8 v18, x8, x1
    CONV8_H8 v19, x8, x1
    CONV8_H8 v20, x8, x1
    CONV8_H8 v21, x8, x1
    CONV8_H8 v22, x8, x1

    .p2align 4
.Lsr8_row_loop:
    CONV8_H8   v23, x8, x1
    CONV8_V_SR v16, v17, v18, v19, v20, v21, v22, v23, x9, x3
    CONV8_H8   v16, x8, x1
    CONV8_V_SR v17, v18, v19, v20, v21, v22, v23, v16, x9, x3
    CONV8_H8   v17, x8, x1
    CONV8_V_SR v18, v19, v20, v21, v22, v23, v16, v17, x9, x3
    CONV8_H8   v18, x8, x1
    CONV8_V_SR v19, v20, v21, v22, v23, v16, v17, v18, x9, x3
    subs    w10, w10, #4
    b.eq    .Lsr8_next_col

    CONV8_H8   v19, x8, x1
    CONV8_V_SR v20, v21, v22, v23, v16, v17, v18, v19, x9, x3
    CONV8_H8   v20, x8, x1
    CONV8_V_SR v21, v22, v23, v16, v17, v18, v19, v20, x9, x3
    CONV8_H8   v21, x8, x1
    CONV8_V_SR v22, v23, v16, v17, v18, v19, v20, v21, x9, x3
    CONV8_H8   v22, x8, x1
    CONV8_V_SR v23, v16, v17, v18, v19, v20, v21, v22, x9, x3
    subs    w10, w10, #4
    b.ne    .Lsr8_row_loop

.Lsr8_next_col:
    add     x0, x0, #8
    add     x2, x2, #8
    subs    w4, w4, #8
    b.ne    .Lsr8_col_loop
    ret
    .size svt_convolve_2d_sr_8tap_dotprod_asm, .-svt_convolve_2d_sr_8tap_dotprod_asm


// ============================================================================
// void svt_jnt_convolve_2d_8tap_dotprod_asm(
//     const uint8_t* src, int src_stride, uint16_t* conv_dst, int conv_stride,
//     uint8_t* dst8, int dst8_stride, int w, int h,
//     const int16_t* x_filter, const int16_t* y_filter, const uint8_t* perm_tbl,
//     int mode, uint32_t fwd_bck_packed)
// ============================================================================
    .p2align 5
    .global svt_jnt_convolve_2d_8tap_dotprod_asm
    .hidden svt_jnt_convolve_2d_8tap_dotprod_asm
    .type svt_jnt_convolve_2d_8tap_dotprod_asm, %function
svt_jnt_convolve_2d_8tap_dotprod_asm:
    ldr     x8,  [sp, #0]
    ldr     x9,  [sp, #8]
    ldr     x12, [sp, #16]
    ldr     w13, [sp, #24]
    ldr     w14, [sp, #32]

    sxtw    x1, w1
    sxtw    x3, w3
    lsl     x3, x3, #1
    sxtw    x5, w5

    ldr     q0, [x8]
    shrn    v0.8b, v0.8h, #1
    ldr     q1, [x9]
    ldp     q2, q3, [x12, #0]
    ldr     q4, [x12, #32]
    movi    v5.16b, #0x80
    mov     w15, #16386
    dup     v6.4s, w15
    fmov    s7, w14
    mov     w15, #6144
    dup     v28.8h, w15
    mov     w15, #1
    lsl     w15, w15, #19
    dup     v29.4s, w15

    cmp     w13, #1
    b.eq    .Ljnt8_avg_col
    b.gt    .Ljnt8_dist_col

.Ljnt8_store_col:
    mov     x8, x0
    mov     x10, x2
    mov     w12, w7
    CONV8_H8 v16, x8, x1
    CONV8_H8 v17, x8, x1
    CONV8_H8 v18, x8, x1
    CONV8_H8 v19, x8, x1
    CONV8_H8 v20, x8, x1
    CONV8_H8 v21, x8, x1
    CONV8_H8 v22, x8, x1
    .p2align 4
.Ljnt8_store_row:
    CONV8_H8        v23, x8, x1
    JNT8_EMIT_STORE v16, v17, v18, v19, v20, v21, v22, v23
    CONV8_H8        v16, x8, x1
    JNT8_EMIT_STORE v17, v18, v19, v20, v21, v22, v23, v16
    CONV8_H8        v17, x8, x1
    JNT8_EMIT_STORE v18, v19, v20, v21, v22, v23, v16, v17
    CONV8_H8        v18, x8, x1
    JNT8_EMIT_STORE v19, v20, v21, v22, v23, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt8_store_next
    CONV8_H8        v19, x8, x1
    JNT8_EMIT_STORE v20, v21, v22, v23, v16, v17, v18, v19
    CONV8_H8        v20, x8, x1
    JNT8_EMIT_STORE v21, v22, v23, v16, v17, v18, v19, v20
    CONV8_H8        v21, x8, x1
    JNT8_EMIT_STORE v22, v23, v16, v17, v18, v19, v20, v21
    CONV8_H8        v22, x8, x1
    JNT8_EMIT_STORE v23, v16, v17, v18, v19, v20, v21, v22
    subs    w12, w12, #4
    b.ne    .Ljnt8_store_row
.Ljnt8_store_next:
    add     x0, x0, #8
    add     x2, x2, #16
    subs    w6, w6, #8
    b.ne    .Ljnt8_store_col
    ret

.Ljnt8_avg_col:
    mov     x8, x0
    mov     x10, x2
    mov     x11, x4
    mov     w12, w7
    CONV8_H8 v16, x8, x1
    CONV8_H8 v17, x8, x1
    CONV8_H8 v18, x8, x1
    CONV8_H8 v19, x8, x1
    CONV8_H8 v20, x8, x1
    CONV8_H8 v21, x8, x1
    CONV8_H8 v22, x8, x1
    .p2align 4
.Ljnt8_avg_row:
    CONV8_H8      v23, x8, x1
    JNT8_EMIT_AVG v16, v17, v18, v19, v20, v21, v22, v23
    CONV8_H8      v16, x8, x1
    JNT8_EMIT_AVG v17, v18, v19, v20, v21, v22, v23, v16
    CONV8_H8      v17, x8, x1
    JNT8_EMIT_AVG v18, v19, v20, v21, v22, v23, v16, v17
    CONV8_H8      v18, x8, x1
    JNT8_EMIT_AVG v19, v20, v21, v22, v23, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt8_avg_next
    CONV8_H8      v19, x8, x1
    JNT8_EMIT_AVG v20, v21, v22, v23, v16, v17, v18, v19
    CONV8_H8      v20, x8, x1
    JNT8_EMIT_AVG v21, v22, v23, v16, v17, v18, v19, v20
    CONV8_H8      v21, x8, x1
    JNT8_EMIT_AVG v22, v23, v16, v17, v18, v19, v20, v21
    CONV8_H8      v22, x8, x1
    JNT8_EMIT_AVG v23, v16, v17, v18, v19, v20, v21, v22
    subs    w12, w12, #4
    b.ne    .Ljnt8_avg_row
.Ljnt8_avg_next:
    add     x0, x0, #8
    add     x2, x2, #16
    add     x4, x4, #8
    subs    w6, w6, #8
    b.ne    .Ljnt8_avg_col
    ret

.Ljnt8_dist_col:
    mov     x8, x0
    mov     x10, x2
    mov     x11, x4
    mov     w12, w7
    CONV8_H8 v16, x8, x1
    CONV8_H8 v17, x8, x1
    CONV8_H8 v18, x8, x1
    CONV8_H8 v19, x8, x1
    CONV8_H8 v20, x8, x1
    CONV8_H8 v21, x8, x1
    CONV8_H8 v22, x8, x1
    .p2align 4
.Ljnt8_dist_row:
    CONV8_H8       v23, x8, x1
    JNT8_EMIT_DIST v16, v17, v18, v19, v20, v21, v22, v23
    CONV8_H8       v16, x8, x1
    JNT8_EMIT_DIST v17, v18, v19, v20, v21, v22, v23, v16
    CONV8_H8       v17, x8, x1
    JNT8_EMIT_DIST v18, v19, v20, v21, v22, v23, v16, v17
    CONV8_H8       v18, x8, x1
    JNT8_EMIT_DIST v19, v20, v21, v22, v23, v16, v17, v18
    subs    w12, w12, #4
    b.eq    .Ljnt8_dist_next
    CONV8_H8       v19, x8, x1
    JNT8_EMIT_DIST v20, v21, v22, v23, v16, v17, v18, v19
    CONV8_H8       v20, x8, x1
    JNT8_EMIT_DIST v21, v22, v23, v16, v17, v18, v19, v20
    CONV8_H8       v21, x8, x1
    JNT8_EMIT_DIST v22, v23, v16, v17, v18, v19, v20, v21
    CONV8_H8       v22, x8, x1
    JNT8_EMIT_DIST v23, v16, v17, v18, v19, v20, v21, v22
    subs    w12, w12, #4
    b.ne    .Ljnt8_dist_row
.Ljnt8_dist_next:
    add     x0, x0, #8
    add     x2, x2, #16
    add     x4, x4, #8
    subs    w6, w6, #8
    b.ne    .Ljnt8_dist_col
    ret
    .size svt_jnt_convolve_2d_8tap_dotprod_asm, .-svt_jnt_convolve_2d_8tap_dotprod_asm

    .section .note.GNU-stack,"",%progbits
