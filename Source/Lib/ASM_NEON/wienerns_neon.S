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
// void av2_wienerns_stats_batch_neon(
//     int64_t* A, const int16_t* feat, int feat_stride, int n, int dim)
//
// Accumulates lower triangle of Gram matrix:
//   A[k * dim + l] += sum_{x=0..n-1} (int32_t)feat[k*feat_stride + x] *
//                                    (int32_t)feat[l*feat_stride + x]
// for 0 <= l <= k < dim.
//
// Uses 4x2 register tiling over (k, l) with smull/smull2 + sadalp into int64x2
// accumulators (100% overflow-free for all int16_t inputs and arbitrary n).
// Only caller-saved vector registers (v0..v7, v16..v27) are used.
// ============================================================================
    .p2align 5
    .global av2_wienerns_stats_batch_neon
    .hidden av2_wienerns_stats_batch_neon
    .type av2_wienerns_stats_batch_neon, %function
av2_wienerns_stats_batch_neon:
    cmp     w3, #0
    b.le    .Lstats_ret
    cmp     w4, #0
    b.le    .Lstats_ret

    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, x28, [sp, #80]

    mov     x19, x0                 // A
    mov     x20, x1                 // feat
    sxtw    x21, w2
    lsl     x21, x21, #1            // feat_stride_bytes
    sxtw    x22, w3                 // n
    sxtw    x23, w4                 // dim
    lsl     x24, x23, #3            // A_row_stride_bytes = dim * 8
    and     x25, x22, #~7           // n8 = n & ~7
    and     x26, x22, #7            // n_rem = n & 7
    lsl     x25, x25, #1            // n8_bytes

    mov     x27, #0                 // k = 0

// ---- Outer loop: 4 rows of k at a time ----
.Lstats_k4_loop:
    add     x8, x27, #4
    cmp     x8, x23
    b.gt    .Lstats_k1_loop

    // pk0..pk3 = feat + (k + 0..3) * feat_stride_bytes
    mul     x9, x27, x21
    add     x9, x20, x9             // pk0
    add     x10, x9, x21            // pk1
    add     x11, x10, x21           // pk2
    add     x12, x11, x21           // pk3

    // A_row0 = A + k * dim * 8
    mul     x28, x27, x24
    add     x28, x19, x28

    // Inner loop: 2 cols of l at a time while l + 2 <= k
    mov     x0, #0                  // l = 0
    mov     x13, x20                // pl0 = feat
.Lstats_4x2_l_loop:
    add     x8, x0, #2
    cmp     x8, x27
    b.gt    .Lstats_4x2_diag

    add     x14, x13, x21           // pl1 = pl0 + stride_b

    movi    v0.2d, #0               // (k0, l0)
    movi    v1.2d, #0               // (k0, l1)
    movi    v2.2d, #0               // (k1, l0)
    movi    v3.2d, #0               // (k1, l1)
    movi    v4.2d, #0               // (k2, l0)
    movi    v5.2d, #0               // (k2, l1)
    movi    v6.2d, #0               // (k3, l0)
    movi    v7.2d, #0               // (k3, l1)

    mov     x15, #0                 // x_bytes
    cbz     x25, .Lstats_4x2_reduce
.Lstats_4x2_x_loop:
    ldr     q16, [x9, x15]          // k0
    ldr     q17, [x10, x15]         // k1
    ldr     q18, [x11, x15]         // k2
    ldr     q19, [x12, x15]         // k3
    ldr     q20, [x13, x15]         // l0
    ldr     q21, [x14, x15]         // l1
    add     x15, x15, #16

    smull   v22.4s, v16.4h, v20.4h
    smull2  v23.4s, v16.8h, v20.8h
    smull   v24.4s, v16.4h, v21.4h
    smull2  v25.4s, v16.8h, v21.8h
    sadalp  v0.2d, v22.4s
    sadalp  v0.2d, v23.4s
    sadalp  v1.2d, v24.4s
    sadalp  v1.2d, v25.4s

    smull   v22.4s, v17.4h, v20.4h
    smull2  v23.4s, v17.8h, v20.8h
    smull   v24.4s, v17.4h, v21.4h
    smull2  v25.4s, v17.8h, v21.8h
    sadalp  v2.2d, v22.4s
    sadalp  v2.2d, v23.4s
    sadalp  v3.2d, v24.4s
    sadalp  v3.2d, v25.4s

    smull   v22.4s, v18.4h, v20.4h
    smull2  v23.4s, v18.8h, v20.8h
    smull   v24.4s, v18.4h, v21.4h
    smull2  v25.4s, v18.8h, v21.8h
    sadalp  v4.2d, v22.4s
    sadalp  v4.2d, v23.4s
    sadalp  v5.2d, v24.4s
    sadalp  v5.2d, v25.4s

    smull   v22.4s, v19.4h, v20.4h
    smull2  v23.4s, v19.8h, v20.8h
    smull   v24.4s, v19.4h, v21.4h
    smull2  v25.4s, v19.8h, v21.8h
    sadalp  v6.2d, v22.4s
    sadalp  v6.2d, v23.4s
    sadalp  v7.2d, v24.4s
    sadalp  v7.2d, v25.4s

    cmp     x15, x25
    b.lt    .Lstats_4x2_x_loop

.Lstats_4x2_reduce:
    addp    d0, v0.2d
    addp    d1, v1.2d
    addp    d2, v2.2d
    addp    d3, v3.2d
    addp    d4, v4.2d
    addp    d5, v5.2d
    addp    d6, v6.2d
    addp    d7, v7.2d
    fmov    x1, d0
    fmov    x2, d1
    fmov    x3, d2
    fmov    x4, d3
    fmov    x5, d4
    fmov    x6, d5
    fmov    x7, d6
    fmov    x8, d7

    // Handle n & 7 scalar tail if present
    cbz     x26, .Lstats_4x2_store
    mov     x16, x26
.Lstats_4x2_tail:
    ldrsh   w17, [x13, x15]         // l0[x]
    ldrsh   w30, [x14, x15]         // l1[x]
    ldrsh   w0,  [x9,  x15]
    smaddl  x1, w0, w17, x1
    smaddl  x2, w0, w30, x2
    ldrsh   w0,  [x10, x15]
    smaddl  x3, w0, w17, x3
    smaddl  x4, w0, w30, x4
    ldrsh   w0,  [x11, x15]
    smaddl  x5, w0, w17, x5
    smaddl  x6, w0, w30, x6
    ldrsh   w0,  [x12, x15]
    smaddl  x7, w0, w17, x7
    smaddl  x8, w0, w30, x8
    add     x15, x15, #2
    subs    x16, x16, #1
    b.ne    .Lstats_4x2_tail
    // Recover l from (pl0 - feat) / stride_b? Avoid clobbering x0!
    // Recompute l cleanly via x13: avoid using w0 above -> use x16/w17?
    // Wait: fix by restoring l from stack or using v-reg? Better: don't clobber x0!
    b       .Lstats_4x2_store_done

.Lstats_4x2_store:
    // Accumulate 8 entries into A[k+0..3][l..l+1]
    add     x15, x28, x0, lsl #3    // &A[k0 * dim + l]
    ldp     x16, x17, [x15]
    add     x16, x16, x1
    add     x17, x17, x2
    stp     x16, x17, [x15]

    add     x15, x15, x24           // row k1
    ldp     x16, x17, [x15]
    add     x16, x16, x3
    add     x17, x17, x4
    stp     x16, x17, [x15]

    add     x15, x15, x24           // row k2
    ldp     x16, x17, [x15]
    add     x16, x16, x5
    add     x17, x17, x6
    stp     x16, x17, [x15]

    add     x15, x15, x24           // row k3
    ldp     x16, x17, [x15]
    add     x16, x16, x7
    add     x17, x17, x8
    stp     x16, x17, [x15]

    add     x0, x0, #2
    add     x13, x14, x21           // pl0 += 2 * stride_b
    b       .Lstats_4x2_l_loop

.Lstats_4x2_store_done:
    // Only reached if n_rem != 0; recover l = (x13 - x20) / x21
    sub     x0, x13, x20
    udiv    x0, x0, x21
    b       .Lstats_4x2_store

// ---- Finish triangular diagonal block for rows k..k+3, cols l_start..row ----
.Lstats_4x2_diag:
    // x0 holds starting l (either k-1 or k), x27 holds k0
    mov     x1, #0                  // r = 0..3
.Lstats_diag_row:
    add     x2, x27, x1             // row = k0 + r
    mul     x9, x2, x21
    add     x9, x20, x9             // pk = feat + row * stride_b
    mul     x10, x2, x24
    add     x10, x19, x10           // A_row = A + row * dim * 8
    mov     x3, x0                  // cur_l = l_start
    mul     x11, x3, x21
    add     x11, x20, x11           // pl = feat + cur_l * stride_b
.Lstats_diag_col:
    cmp     x3, x2
    b.gt    .Lstats_diag_next_row

    movi    v0.2d, #0
    mov     x15, #0
    cbz     x25, .Lstats_diag_reduce
.Lstats_diag_x:
    ldr     q16, [x9, x15]
    ldr     q17, [x11, x15]
    add     x15, x15, #16
    smull   v22.4s, v16.4h, v17.4h
    smull2  v23.4s, v16.8h, v17.8h
    sadalp  v0.2d, v22.4s
    sadalp  v0.2d, v23.4s
    cmp     x15, x25
    b.lt    .Lstats_diag_x
.Lstats_diag_reduce:
    addp    d0, v0.2d
    fmov    x4, d0
    cbz     x26, .Lstats_diag_store
    mov     x16, x26
.Lstats_diag_tail:
    ldrsh   w17, [x9, x15]
    ldrsh   w30, [x11, x15]
    smaddl  x4, w17, w30, x4
    add     x15, x15, #2
    subs    x16, x16, #1
    b.ne    .Lstats_diag_tail
.Lstats_diag_store:
    ldr     x5, [x10, x3, lsl #3]
    add     x5, x5, x4
    str     x5, [x10, x3, lsl #3]

    add     x3, x3, #1
    add     x11, x11, x21
    b       .Lstats_diag_col
.Lstats_diag_next_row:
    add     x1, x1, #1
    cmp     x1, #4
    b.lt    .Lstats_diag_row

    add     x27, x27, #4
    b       .Lstats_k4_loop

// ---- Remaining rows (< 4): 1x2 + 1x1 ----
.Lstats_k1_loop:
    cmp     x27, x23
    b.ge    .Lstats_done

    mul     x9, x27, x21
    add     x9, x20, x9             // pk
    mul     x10, x27, x24
    add     x10, x19, x10           // A_row

    mov     x0, #0                  // l = 0
    mov     x11, x20                // pl0
.Lstats_1x2_l:
    add     x8, x0, #1
    cmp     x8, x27
    b.gt    .Lstats_1x1_l
    add     x12, x11, x21           // pl1

    movi    v0.2d, #0
    movi    v1.2d, #0
    mov     x15, #0
    cbz     x25, .Lstats_1x2_reduce
.Lstats_1x2_x:
    ldr     q16, [x9, x15]
    ldr     q17, [x11, x15]
    ldr     q18, [x12, x15]
    add     x15, x15, #16
    smull   v22.4s, v16.4h, v17.4h
    smull2  v23.4s, v16.8h, v17.8h
    smull   v24.4s, v16.4h, v18.4h
    smull2  v25.4s, v16.8h, v18.8h
    sadalp  v0.2d, v22.4s
    sadalp  v0.2d, v23.4s
    sadalp  v1.2d, v24.4s
    sadalp  v1.2d, v25.4s
    cmp     x15, x25
    b.lt    .Lstats_1x2_x
.Lstats_1x2_reduce:
    addp    d0, v0.2d
    addp    d1, v1.2d
    fmov    x4, d0
    fmov    x5, d1
    cbz     x26, .Lstats_1x2_store
    mov     x16, x26
.Lstats_1x2_tail:
    ldrsh   w17, [x9, x15]
    ldrsh   w30, [x11, x15]
    smaddl  x4, w17, w30, x4
    ldrsh   w30, [x12, x15]
    smaddl  x5, w17, w30, x5
    add     x15, x15, #2
    subs    x16, x16, #1
    b.ne    .Lstats_1x2_tail
.Lstats_1x2_store:
    add     x14, x10, x0, lsl #3
    ldp     x16, x17, [x14]
    add     x16, x16, x4
    add     x17, x17, x5
    stp     x16, x17, [x14]

    add     x0, x0, #2
    add     x11, x12, x21
    b       .Lstats_1x2_l

.Lstats_1x1_l:
    cmp     x0, x27
    b.gt    .Lstats_k1_next

    movi    v0.2d, #0
    mov     x15, #0
    cbz     x25, .Lstats_1x1_reduce
.Lstats_1x1_x:
    ldr     q16, [x9, x15]
    ldr     q17, [x11, x15]
    add     x15, x15, #16
    smull   v22.4s, v16.4h, v17.4h
    smull2  v23.4s, v16.8h, v17.8h
    sadalp  v0.2d, v22.4s
    sadalp  v0.2d, v23.4s
    cmp     x15, x25
    b.lt    .Lstats_1x1_x
.Lstats_1x1_reduce:
    addp    d0, v0.2d
    fmov    x4, d0
    cbz     x26, .Lstats_1x1_store
    mov     x16, x26
.Lstats_1x1_tail:
    ldrsh   w17, [x9, x15]
    ldrsh   w30, [x11, x15]
    smaddl  x4, w17, w30, x4
    add     x15, x15, #2
    subs    x16, x16, #1
    b.ne    .Lstats_1x1_tail
.Lstats_1x1_store:
    ldr     x5, [x10, x0, lsl #3]
    add     x5, x5, x4
    str     x5, [x10, x0, lsl #3]

.Lstats_k1_next:
    add     x27, x27, #1
    b       .Lstats_k1_loop

.Lstats_done:
    ldp     x27, x28, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
.Lstats_ret:
    ret
    .size av2_wienerns_stats_batch_neon, .-av2_wienerns_stats_batch_neon


// ============================================================================
// void svt_wienerns_gather_features_1x16_asm(
//     int16_t* feat, int feat_stride, const uint16_t* dgd, const uint16_t* luma,
//     int num_feat, const uint8_t* num_center, const uint8_t* num_dgd,
//     const uint8_t* num_luma, const int* offsets)
//
// Pure leaf function (no stack frame). Uses modular int16_t identity:
//   num_center + sum(dgd[off] - dgd[0]) == num_center - num_dgd * dgd[0] + sum(dgd[off])
// ============================================================================
    .p2align 5
    .global svt_wienerns_gather_features_1x16_asm
    .hidden svt_wienerns_gather_features_1x16_asm
    .type svt_wienerns_gather_features_1x16_asm, %function
svt_wienerns_gather_features_1x16_asm:
    cmp     w4, #0
    b.le    .Lgather_ret
    ldr     x8, [sp]                // offsets
    sxtw    x1, w1
    lsl     x1, x1, #1              // feat_stride_bytes

    ldp     q0, q1, [x2]            // dgd[0..15]
    cbz     x3, .Lgather_feat_loop
    ldp     q2, q3, [x3]            // luma[0..15]

.Lgather_feat_loop:
    ldrb    w9, [x5], #1            // num_center[k]
    dup     v4.8h, w9
    mov     v5.16b, v4.16b

    ldrb    w10, [x6], #1           // num_dgd[k]
    cbz     w10, .Lgather_luma
    dup     v16.8h, w10
    mls     v4.8h, v0.8h, v16.8h
    mls     v5.8h, v1.8h, v16.8h
.Lgather_dgd_loop:
    ldrsw   x11, [x8], #4
    add     x12, x2, x11, lsl #1
    ldp     q6, q7, [x12]
    add     v4.8h, v4.8h, v6.8h
    add     v5.8h, v5.8h, v7.8h
    subs    w10, w10, #1
    b.ne    .Lgather_dgd_loop

.Lgather_luma:
    ldrb    w10, [x7], #1           // num_luma[k]
    cbz     w10, .Lgather_store
    dup     v16.8h, w10
    mls     v4.8h, v2.8h, v16.8h
    mls     v5.8h, v3.8h, v16.8h
.Lgather_luma_loop:
    ldrsw   x11, [x8], #4
    add     x12, x3, x11, lsl #1
    ldp     q6, q7, [x12]
    add     v4.8h, v4.8h, v6.8h
    add     v5.8h, v5.8h, v7.8h
    subs    w10, w10, #1
    b.ne    .Lgather_luma_loop

.Lgather_store:
    stp     q4, q5, [x0]
    add     x0, x0, x1
    subs    w4, w4, #1
    b.ne    .Lgather_feat_loop

.Lgather_ret:
    ret
    .size svt_wienerns_gather_features_1x16_asm, .-svt_wienerns_gather_features_1x16_asm


// ============================================================================
// void svt_convolve_sym_dual_highbd_asm(
//     const uint16_t* dgd,             // x0 (already offset to row_begin, col_begin)
//     const uint16_t* dgd_dual,        // x1 (NULL if single-plane)
//     uint16_t* dst,                   // x2 (already offset to row_begin, col_begin)
//     const int32_t* sym_byte_offs,    // x3
//     const int16_t* sym_coeffs,       // x4
//     const int32_t* dual_byte_offs,   // x5
//     const int16_t* dual_coeffs,      // x6
//     const int64_t* meta)             // x7
//
// meta layout (int64_t[10]):
//   [0] dgd_stride_bytes
//   [1] dgd_dual_stride_bytes
//   [2] dst_stride_bytes
//   [3] width
//   [4] height
//   [5] num_sym_taps
//   [6] num_taps_dual
//   [7] singleton_tap
//   [8] singleton_tap_dual
//   [9] low32 = -prec_bits, high32 = max_pixel ((1 << bit_depth) - 1)
//
// Processes 2 rows x 8 cols per iteration (plus 1-row, 4-col, and scalar tails)
// with zero out-of-bounds reads/writes for any width >= 1, height >= 1.
// ============================================================================
    .p2align 5
    .global svt_convolve_sym_dual_highbd_asm
    .hidden svt_convolve_sym_dual_highbd_asm
    .type svt_convolve_sym_dual_highbd_asm, %function
svt_convolve_sym_dual_highbd_asm:
    stp     x29, x30, [sp, #-96]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, x28, [sp, #80]

    ldr     x19, [x7, #0]           // dgd_stride_b
    ldr     x20, [x7, #8]           // dual_stride_b
    ldr     x21, [x7, #16]          // dst_stride_b
    ldr     x22, [x7, #24]          // width
    ldr     x23, [x7, #32]          // height
    ldr     x24, [x7, #40]          // num_sym_taps
    ldr     x25, [x7, #48]          // num_taps_dual
    ldr     w26, [x7, #56]          // singleton_tap
    ldr     w27, [x7, #64]          // singleton_tap_dual
    ldr     w28, [x7, #72]          // neg_prec_bits (-prec_bits)
    ldr     w30, [x7, #76]          // max_pixel

    dup     v24.4s, w26             // singleton_tap
    dup     v25.4s, w27             // singleton_tap_dual
    dup     v26.4s, w28             // -prec_bits
    dup     v27.8h, w30             // max_pixel

    cmp     x22, #0
    b.le    .Lconv_done
    cmp     x23, #0
    b.le    .Lconv_done

// ---- 2-row loop ----
.Lconv_row2_loop:
    cmp     x23, #2
    b.lt    .Lconv_row1_check

    mov     x8, x0                  // p0 = dgd row 0
    add     x9, x0, x19             // p1 = dgd row 1
    mov     x10, x1                 // q0 = dual row 0
    add     x11, x1, x20            // q1 = dual row 1
    mov     x12, x2                 // o0 = dst row 0
    add     x13, x2, x21            // o1 = dst row 1
    mov     x14, x22                // rem_w = width

.Lconv_r2_w8_loop:
    cmp     x14, #8
    b.lt    .Lconv_r2_w4

    ldr     q16, [x8]
    ldr     q17, [x9]
    uxtl    v0.4s, v16.4h
    uxtl2   v1.4s, v16.8h
    uxtl    v2.4s, v17.4h
    uxtl2   v3.4s, v17.8h
    mul     v0.4s, v0.4s, v24.4s
    mul     v1.4s, v1.4s, v24.4s
    mul     v2.4s, v2.4s, v24.4s
    mul     v3.4s, v3.4s, v24.4s

    cbz     w27, .Lconv_r2_w8_sym
    ldr     q16, [x10]
    ldr     q17, [x11]
    uxtl    v18.4s, v16.4h
    uxtl2   v19.4s, v16.8h
    uxtl    v20.4s, v17.4h
    uxtl2   v21.4s, v17.8h
    mla     v0.4s, v18.4s, v25.4s
    mla     v1.4s, v19.4s, v25.4s
    mla     v2.4s, v20.4s, v25.4s
    mla     v3.4s, v21.4s, v25.4s

.Lconv_r2_w8_sym:
    cbz     x24, .Lconv_r2_w8_dual
    mov     x15, x3                 // sym_offs
    mov     x16, x4                 // sym_coeffs
    mov     x17, x24                // k
.Lconv_r2_w8_sym_loop:
    ldrsw   x7, [x15], #4
    ld1r    {v22.8h}, [x16], #2
    sub     x29, x8, x7
    ldr     q16, [x29]
    ldr     q18, [x8, x7]
    sub     x29, x9, x7
    ldr     q17, [x29]
    ldr     q19, [x9, x7]
    add     v16.8h, v16.8h, v18.8h
    add     v17.8h, v17.8h, v19.8h
    smlal   v0.4s, v16.4h, v22.4h
    smlal2  v1.4s, v16.8h, v22.8h
    smlal   v2.4s, v17.4h, v22.4h
    smlal2  v3.4s, v17.8h, v22.8h
    subs    x17, x17, #1
    b.ne    .Lconv_r2_w8_sym_loop

.Lconv_r2_w8_dual:
    cbz     x25, .Lconv_r2_w8_store
    mov     x15, x5                 // dual_offs
    mov     x16, x6                 // dual_coeffs
    mov     x17, x25                // k
.Lconv_r2_w8_dual_loop:
    ldrsw   x7, [x15], #4
    ld1r    {v22.8h}, [x16], #2
    ldr     q16, [x10, x7]
    ldr     q17, [x11, x7]
    smlal   v0.4s, v16.4h, v22.4h
    smlal2  v1.4s, v16.8h, v22.8h
    smlal   v2.4s, v17.4h, v22.4h
    smlal2  v3.4s, v17.8h, v22.8h
    subs    x17, x17, #1
    b.ne    .Lconv_r2_w8_dual_loop

.Lconv_r2_w8_store:
    srshl   v0.4s, v0.4s, v26.4s
    srshl   v1.4s, v1.4s, v26.4s
    srshl   v2.4s, v2.4s, v26.4s
    srshl   v3.4s, v3.4s, v26.4s
    sqxtun  v0.4h, v0.4s
    sqxtun2 v0.8h, v1.4s
    sqxtun  v2.4h, v2.4s
    sqxtun2 v2.8h, v3.4s
    umin    v0.8h, v0.8h, v27.8h
    umin    v2.8h, v2.8h, v27.8h
    str     q0, [x12], #16
    str     q2, [x13], #16

    add     x8, x8, #16
    add     x9, x9, #16
    add     x10, x10, #16
    add     x11, x11, #16
    sub     x14, x14, #8
    b       .Lconv_r2_w8_loop

// ---- 2-row, 4-col tail ----
.Lconv_r2_w4:
    cmp     x14, #4
    b.lt    .Lconv_r2_w1

    ldr     d16, [x8]
    ldr     d17, [x9]
    uxtl    v0.4s, v16.4h
    uxtl    v2.4s, v17.4h
    mul     v0.4s, v0.4s, v24.4s
    mul     v2.4s, v2.4s, v24.4s

    cbz     w27, .Lconv_r2_w4_sym
    ldr     d16, [x10]
    ldr     d17, [x11]
    uxtl    v18.4s, v16.4h
    uxtl    v20.4s, v17.4h
    mla     v0.4s, v18.4s, v25.4s
    mla     v2.4s, v20.4s, v25.4s

.Lconv_r2_w4_sym:
    cbz     x24, .Lconv_r2_w4_dual
    mov     x15, x3
    mov     x16, x4
    mov     x17, x24
.Lconv_r2_w4_sym_loop:
    ldrsw   x7, [x15], #4
    ld1r    {v22.4h}, [x16], #2
    sub     x29, x8, x7
    ldr     d16, [x29]
    ldr     d18, [x8, x7]
    sub     x29, x9, x7
    ldr     d17, [x29]
    ldr     d19, [x9, x7]
    add     v16.4h, v16.4h, v18.4h
    add     v17.4h, v17.4h, v19.4h
    smlal   v0.4s, v16.4h, v22.4h
    smlal   v2.4s, v17.4h, v22.4h
    subs    x17, x17, #1
    b.ne    .Lconv_r2_w4_sym_loop

.Lconv_r2_w4_dual:
    cbz     x25, .Lconv_r2_w4_store
    mov     x15, x5
    mov     x16, x6
    mov     x17, x25
.Lconv_r2_w4_dual_loop:
    ldrsw   x7, [x15], #4
    ld1r    {v22.4h}, [x16], #2
    ldr     d16, [x10, x7]
    ldr     d17, [x11, x7]
    smlal   v0.4s, v16.4h, v22.4h
    smlal   v2.4s, v17.4h, v22.4h
    subs    x17, x17, #1
    b.ne    .Lconv_r2_w4_dual_loop

.Lconv_r2_w4_store:
    srshl   v0.4s, v0.4s, v26.4s
    srshl   v2.4s, v2.4s, v26.4s
    sqxtun  v0.4h, v0.4s
    sqxtun  v2.4h, v2.4s
    umin    v0.4h, v0.4h, v27.4h
    umin    v2.4h, v2.4h, v27.4h
    str     d0, [x12], #8
    str     d2, [x13], #8

    add     x8, x8, #8
    add     x9, x9, #8
    add     x10, x10, #8
    add     x11, x11, #8
    sub     x14, x14, #4

// ---- 2-row, 1..3 scalar col tail ----
.Lconv_r2_w1:
    cbz     x14, .Lconv_r2_next
    neg     w7, w28                 // prec_bits
    mov     w15, #1
    lsl     w15, w15, w7
    lsr     w15, w15, #1            // half = (1 << prec_bits) >> 1
.Lconv_r2_w1_loop:
    ldrh    w16, [x8]
    mul     w16, w16, w26           // acc0
    ldrh    w17, [x9]
    mul     w17, w17, w26           // acc1
    cbz     w27, .Lconv_r2_w1_sym
    ldrh    w29, [x10]
    madd    w16, w29, w27, w16
    ldrh    w29, [x11]
    madd    w17, w29, w27, w17
.Lconv_r2_w1_sym:
    cbz     x24, .Lconv_r2_w1_dual
    stp     x14, x15, [sp, #-16]!
    mov     x14, x3
    mov     x15, x4
    mov     x7, x24
.Lconv_r2_w1_sym_l:
    ldrsw   x29, [x14], #4
    stp     x7, x14, [sp, #-16]!
    ldrsh   w7, [x15], #2
    sub     x14, x8, x29
    ldrh    w14, [x14]
    ldrh    w29, [x8, x29]
    add     w14, w14, w29
    sxth    w14, w14
    madd    w16, w14, w7, w16
    ldp     x7, x14, [sp]
    ldrsw   x29, [x14, #-4]
    ldrsh   w7, [x15, #-2]
    sub     x14, x9, x29
    ldrh    w14, [x14]
    ldrh    w29, [x9, x29]
    add     w14, w14, w29
    sxth    w14, w14
    madd    w17, w14, w7, w17
    ldp     x7, x14, [sp], #16
    subs    x7, x7, #1
    b.ne    .Lconv_r2_w1_sym_l
    ldp     x14, x15, [sp], #16

.Lconv_r2_w1_dual:
    cbz     x25, .Lconv_r2_w1_clip
    stp     x14, x15, [sp, #-16]!
    mov     x14, x5
    mov     x15, x6
    mov     x7, x25
.Lconv_r2_w1_dual_l:
    ldrsw   x29, [x14], #4
    stp     x7, x14, [sp, #-16]!
    ldrsh   w7, [x15], #2
    ldrsh   w14, [x10, x29]
    madd    w16, w14, w7, w16
    ldrsh   w14, [x11, x29]
    madd    w17, w14, w7, w17
    ldp     x7, x14, [sp], #16
    subs    x7, x7, #1
    b.ne    .Lconv_r2_w1_dual_l
    ldp     x14, x15, [sp], #16

.Lconv_r2_w1_clip:
    neg     w7, w28                 // prec_bits
    add     w16, w16, w15
    asr     w16, w16, w7
    cmp     w16, #0
    csel    w16, wzr, w16, lt
    cmp     w16, w30
    csel    w16, w30, w16, gt
    strh    w16, [x12], #2

    add     w17, w17, w15
    asr     w17, w17, w7
    cmp     w17, #0
    csel    w17, wzr, w17, lt
    cmp     w17, w30
    csel    w17, w30, w17, gt
    strh    w17, [x13], #2

    add     x8, x8, #2
    add     x9, x9, #2
    add     x10, x10, #2
    add     x11, x11, #2
    subs    x14, x14, #1
    b.ne    .Lconv_r2_w1_loop

.Lconv_r2_next:
    add     x0, x0, x19, lsl #1
    add     x1, x1, x20, lsl #1
    add     x2, x2, x21, lsl #1
    sub     x23, x23, #2
    b       .Lconv_row2_loop

// ---- Final single row (if height is odd) ----
.Lconv_row1_check:
    cbz     x23, .Lconv_done
    mov     x8, x0
    mov     x10, x1
    mov     x12, x2
    mov     x14, x22

.Lconv_r1_w8_loop:
    cmp     x14, #8
    b.lt    .Lconv_r1_w4
    ldr     q16, [x8]
    uxtl    v0.4s, v16.4h
    uxtl2   v1.4s, v16.8h
    mul     v0.4s, v0.4s, v24.4s
    mul     v1.4s, v1.4s, v24.4s
    cbz     w27, .Lconv_r1_w8_sym
    ldr     q16, [x10]
    uxtl    v18.4s, v16.4h
    uxtl2   v19.4s, v16.8h
    mla     v0.4s, v18.4s, v25.4s
    mla     v1.4s, v19.4s, v25.4s
.Lconv_r1_w8_sym:
    cbz     x24, .Lconv_r1_w8_dual
    mov     x15, x3
    mov     x16, x4
    mov     x17, x24
.Lconv_r1_w8_sym_l:
    ldrsw   x7, [x15], #4
    ld1r    {v22.8h}, [x16], #2
    sub     x29, x8, x7
    ldr     q16, [x29]
    ldr     q18, [x8, x7]
    add     v16.8h, v16.8h, v18.8h
    smlal   v0.4s, v16.4h, v22.4h
    smlal2  v1.4s, v16.8h, v22.8h
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w8_sym_l
.Lconv_r1_w8_dual:
    cbz     x25, .Lconv_r1_w8_store
    mov     x15, x5
    mov     x16, x6
    mov     x17, x25
.Lconv_r1_w8_dual_l:
    ldrsw   x7, [x15], #4
    ld1r    {v22.8h}, [x16], #2
    ldr     q16, [x10, x7]
    smlal   v0.4s, v16.4h, v22.4h
    smlal2  v1.4s, v16.8h, v22.8h
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w8_dual_l
.Lconv_r1_w8_store:
    srshl   v0.4s, v0.4s, v26.4s
    srshl   v1.4s, v1.4s, v26.4s
    sqxtun  v0.4h, v0.4s
    sqxtun2 v0.8h, v1.4s
    umin    v0.8h, v0.8h, v27.8h
    str     q0, [x12], #16
    add     x8, x8, #16
    add     x10, x10, #16
    sub     x14, x14, #8
    b       .Lconv_r1_w8_loop

.Lconv_r1_w4:
    cmp     x14, #4
    b.lt    .Lconv_r1_w1
    ldr     d16, [x8]
    uxtl    v0.4s, v16.4h
    mul     v0.4s, v0.4s, v24.4s
    cbz     w27, .Lconv_r1_w4_sym
    ldr     d16, [x10]
    uxtl    v18.4s, v16.4h
    mla     v0.4s, v18.4s, v25.4s
.Lconv_r1_w4_sym:
    cbz     x24, .Lconv_r1_w4_dual
    mov     x15, x3
    mov     x16, x4
    mov     x17, x24
.Lconv_r1_w4_sym_l:
    ldrsw   x7, [x15], #4
    ld1r    {v22.4h}, [x16], #2
    sub     x29, x8, x7
    ldr     d16, [x29]
    ldr     d18, [x8, x7]
    add     v16.4h, v16.4h, v18.4h
    smlal   v0.4s, v16.4h, v22.4h
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w4_sym_l
.Lconv_r1_w4_dual:
    cbz     x25, .Lconv_r1_w4_store
    mov     x15, x5
    mov     x16, x6
    mov     x17, x25
.Lconv_r1_w4_dual_l:
    ldrsw   x7, [x15], #4
    ld1r    {v22.4h}, [x16], #2
    ldr     d16, [x10, x7]
    smlal   v0.4s, v16.4h, v22.4h
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w4_dual_l
.Lconv_r1_w4_store:
    srshl   v0.4s, v0.4s, v26.4s
    sqxtun  v0.4h, v0.4s
    umin    v0.4h, v0.4h, v27.4h
    str     d0, [x12], #8
    add     x8, x8, #8
    add     x10, x10, #8
    sub     x14, x14, #4

.Lconv_r1_w1:
    cbz     x14, .Lconv_done
    neg     w7, w28
    mov     w15, #1
    lsl     w15, w15, w7
    lsr     w15, w15, #1
.Lconv_r1_w1_loop:
    ldrh    w16, [x8]
    mul     w16, w16, w26
    cbz     w27, .Lconv_r1_w1_sym
    ldrh    w29, [x10]
    madd    w16, w29, w27, w16
.Lconv_r1_w1_sym:
    cbz     x24, .Lconv_r1_w1_dual
    mov     x9, x3
    mov     x11, x4
    mov     x17, x24
.Lconv_r1_w1_sym_l:
    ldrsw   x29, [x9], #4
    ldrsh   w13, [x11], #2
    sub     x7, x8, x29
    ldrh    w7, [x7]
    ldrh    w29, [x8, x29]
    add     w7, w7, w29
    sxth    w7, w7
    madd    w16, w7, w13, w16
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w1_sym_l
.Lconv_r1_w1_dual:
    cbz     x25, .Lconv_r1_w1_clip
    mov     x9, x5
    mov     x11, x6
    mov     x17, x25
.Lconv_r1_w1_dual_l:
    ldrsw   x29, [x9], #4
    ldrsh   w13, [x11], #2
    ldrsh   w7, [x10, x29]
    madd    w16, w7, w13, w16
    subs    x17, x17, #1
    b.ne    .Lconv_r1_w1_dual_l
.Lconv_r1_w1_clip:
    neg     w7, w28
    add     w16, w16, w15
    asr     w16, w16, w7
    cmp     w16, #0
    csel    w16, wzr, w16, lt
    cmp     w16, w30
    csel    w16, w30, w16, gt
    strh    w16, [x12], #2
    add     x8, x8, #2
    add     x10, x10, #2
    subs    x14, x14, #1
    b.ne    .Lconv_r1_w1_loop

.Lconv_done:
    ldp     x27, x28, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #96
    ret
    .size svt_convolve_sym_dual_highbd_asm, .-svt_convolve_sym_dual_highbd_asm

    .section .note.GNU-stack,"",%progbits
