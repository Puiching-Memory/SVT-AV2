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

// Constrain macro: 2 rows of 8 s16 pixels in (p0, p1) against center (v24, v25).
// Result written back into (p0, p1). Uses v2, v3, v4, v5 as scratch.
// 100% bit-exact with constrain16x8() in cdef_block_neon.c.
.macro CDEF_CONSTRAIN_2R p0, p1, thr, negdamp
    sabd    v2.8h, \p0\().8h, v24.8h
    sabd    v3.8h, \p1\().8h, v25.8h
    sub     \p0\().8h, \p0\().8h, v24.8h
    sub     \p1\().8h, \p1\().8h, v25.8h
    ushl    v4.8h, v2.8h, \negdamp\().8h
    ushl    v5.8h, v3.8h, \negdamp\().8h
    uqsub   v4.8h, \thr\().8h, v4.8h
    uqsub   v5.8h, \thr\().8h, v5.8h
    umin    v2.8h, v2.8h, v4.8h
    umin    v3.8h, v3.8h, v5.8h
    smin    \p0\().8h, \p0\().8h, v2.8h
    smin    \p1\().8h, \p1\().8h, v3.8h
    neg     v2.8h, v2.8h
    neg     v3.8h, v3.8h
    smax    \p0\().8h, \p0\().8h, v2.8h
    smax    \p1\().8h, \p1\().8h, v3.8h
.endm

// Update clipping bounds (min in v28,v29; max in v26,v27) with (p0, p1).
// Uses v16 (~CDEF_VERY_LARGE) and v2, v3 as scratch.
.macro CDEF_CLIP_UPDATE_2R p0, p1
    smin    v28.8h, v28.8h, \p0\().8h
    smin    v29.8h, v29.8h, \p1\().8h
    and     v2.16b, \p0\().16b, v16.16b
    and     v3.16b, \p1\().16b, v16.16b
    smax    v26.8h, v26.8h, v2.8h
    smax    v27.8h, v27.8h, v3.8h
.endm

// Load 2 rows of 8 s16 at (in + off) and (in + off + bstride) into (v0, v1)
.macro LOAD_8X2 base, off, bstride, dst0, dst1
    add     x15, \base, \off
    ldr     \dst0, [x15]
    ldr     \dst1, [x15, \bstride]
.endm

// Load 2 rows of 8 s16 at (in - off) and (in - off + bstride) into (v0, v1)
.macro LOAD_8X2_NEG base, off, bstride, dst0, dst1
    sub     x15, \base, \off
    ldr     \dst0, [x15]
    ldr     \dst1, [x15, \bstride]
.endm

// Load 4 rows of 4 s16 packed into 2 Q-regs (r01, r23) at (in + off)
.macro LOAD_4X4 base, off, bstride, bstride2, dst01, dst23
    add     x15, \base, \off
    ldr     d0, [x15]
    add     x16, x15, \bstride
    ld1     {v0.d}[1], [x16]
    add     x15, x15, \bstride2
    ldr     d1, [x15]
    add     x16, x15, \bstride
    ld1     {v1.d}[1], [x16]
.endm

.macro LOAD_4X4_NEG base, off, bstride, bstride2, dst01, dst23
    sub     x15, \base, \off
    ldr     d0, [x15]
    add     x16, x15, \bstride
    ld1     {v0.d}[1], [x16]
    add     x15, x15, \bstride2
    ldr     d1, [x15]
    add     x16, x15, \bstride
    ld1     {v1.d}[1], [x16]
.endm

// Process symmetric pair (+off, -off) for 8x2 with clipping and weighted accumulate.
// Mode: 0 = mla by wvec, 1 = add (weight 1), 2 = add shl#1 (weight 2)
.macro CDEF_PAIR_8X2_CLIP off, thr, negdamp, mode, wvec=v21
    LOAD_8X2 x2, \off, x3, q0, q1
    CDEF_CLIP_UPDATE_2R v0, v1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    mov     v6.16b, v0.16b
    mov     v7.16b, v1.16b
    LOAD_8X2_NEG x2, \off, x3, q0, q1
    CDEF_CLIP_UPDATE_2R v0, v1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    add     v6.8h, v6.8h, v0.8h
    add     v7.8h, v7.8h, v1.8h
.if \mode == 0
    mla     v30.8h, v6.8h, \wvec\().8h
    mla     v31.8h, v7.8h, \wvec\().8h
.elseif \mode == 2
    shl     v6.8h, v6.8h, #1
    shl     v7.8h, v7.8h, #1
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.else
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.endif
.endm

.macro CDEF_PAIR_8X2_NOCLIP off, thr, negdamp, mode, wvec=v21
    LOAD_8X2 x2, \off, x3, q0, q1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    mov     v6.16b, v0.16b
    mov     v7.16b, v1.16b
    LOAD_8X2_NEG x2, \off, x3, q0, q1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    add     v6.8h, v6.8h, v0.8h
    add     v7.8h, v7.8h, v1.8h
.if \mode == 0
    mla     v30.8h, v6.8h, \wvec\().8h
    mla     v31.8h, v7.8h, \wvec\().8h
.elseif \mode == 2
    shl     v6.8h, v6.8h, #1
    shl     v7.8h, v7.8h, #1
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.else
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.endif
.endm

.macro CDEF_PAIR_4X4_CLIP off, thr, negdamp, mode, wvec=v21
    LOAD_4X4 x2, \off, x3, x17, q0, q1
    CDEF_CLIP_UPDATE_2R v0, v1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    mov     v6.16b, v0.16b
    mov     v7.16b, v1.16b
    LOAD_4X4_NEG x2, \off, x3, x17, q0, q1
    CDEF_CLIP_UPDATE_2R v0, v1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    add     v6.8h, v6.8h, v0.8h
    add     v7.8h, v7.8h, v1.8h
.if \mode == 0
    mla     v30.8h, v6.8h, \wvec\().8h
    mla     v31.8h, v7.8h, \wvec\().8h
.elseif \mode == 2
    shl     v6.8h, v6.8h, #1
    shl     v7.8h, v7.8h, #1
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.else
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.endif
.endm

.macro CDEF_PAIR_4X4_NOCLIP off, thr, negdamp, mode, wvec=v21
    LOAD_4X4 x2, \off, x3, x17, q0, q1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    mov     v6.16b, v0.16b
    mov     v7.16b, v1.16b
    LOAD_4X4_NEG x2, \off, x3, x17, q0, q1
    CDEF_CONSTRAIN_2R v0, v1, \thr, \negdamp
    add     v6.8h, v6.8h, v0.8h
    add     v7.8h, v7.8h, v1.8h
.if \mode == 0
    mla     v30.8h, v6.8h, \wvec\().8h
    mla     v31.8h, v7.8h, \wvec\().8h
.elseif \mode == 2
    shl     v6.8h, v6.8h, #1
    shl     v7.8h, v7.8h, #1
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.else
    add     v30.8h, v30.8h, v6.8h
    add     v31.8h, v31.8h, v7.8h
.endif
.endm

// ============================================================================
// Common signature for all 4 zero-spill CDEF filter kernels:
// void svt_cdef_filter_{8xh,4xh}_{pri_sec,pri}_asm(
//     uint16_t* dst,            // x0
//     ptrdiff_t dstride_bytes,  // x1
//     const uint16_t* in,       // x2
//     ptrdiff_t bstride_bytes,  // x3
//     int height,               // w4
//     const int32_t* cfg)       // x5
//
// cfg layout (int32_t[12]):
//   [0..5]  byte offsets: pri_d0*2, pri_d1*2, sec_d0*2, sec_d1*2, sec_d2*2, sec_d3*2
//   [6]     pri_strength
//   [7]     -pri_damping
//   [8]     sec_strength
//   [9]     -sec_damping
//   [10]    pri_taps[0]
//   [11]    pri_taps[1]
// ============================================================================

    .p2align 5
    .global svt_cdef_filter_8xh_pri_sec_asm
    .hidden svt_cdef_filter_8xh_pri_sec_asm
    .type svt_cdef_filter_8xh_pri_sec_asm, %function
svt_cdef_filter_8xh_pri_sec_asm:
    // Pure leaf function: zero callee-saved registers, zero stack spills!
    ldrsw   x6,  [x5, #0]           // pri_d0_b
    ldrsw   x7,  [x5, #4]           // pri_d1_b
    ldrsw   x8,  [x5, #8]           // sec_d0_b
    ldrsw   x9,  [x5, #12]          // sec_d1_b
    ldrsw   x10, [x5, #16]          // sec_d2_b
    ldrsw   x11, [x5, #20]          // sec_d3_b

    mov     w12, #0xBFFF            // ~CDEF_VERY_LARGE (~0x4000)
    dup     v16.8h, w12
    ldr     w12, [x5, #24]          // pri_strength
    dup     v17.8h, w12
    ldr     w12, [x5, #28]          // -pri_damping
    dup     v18.8h, w12
    ldr     w12, [x5, #32]          // sec_strength
    dup     v19.8h, w12
    ldr     w12, [x5, #36]          // -sec_damping
    dup     v20.8h, w12
    ldr     w12, [x5, #40]          // pri_taps[0]
    dup     v21.8h, w12
    ldr     w12, [x5, #44]          // pri_taps[1]
    dup     v22.8h, w12
    movi    v23.8h, #8

    lsl     x13, x3, #1             // 2 * bstride_bytes
    lsl     x14, x1, #1             // 2 * dstride_bytes

    .p2align 4
.Lc8_ps_loop:
    ldr     q24, [x2]               // in_r0
    ldr     q25, [x2, x3]           // in_r1
    mov     v26.16b, v24.16b        // max_r0
    mov     v27.16b, v25.16b        // max_r1
    mov     v28.16b, v24.16b        // min_r0
    mov     v29.16b, v25.16b        // min_r1
    movi    v30.8h, #0              // sum_r0
    movi    v31.8h, #0              // sum_r1

    // Primary taps: +/- pri_d0 (taps[0]), +/- pri_d1 (taps[1])
    CDEF_PAIR_8X2_CLIP x6,  v17, v18, 0, v21
    CDEF_PAIR_8X2_CLIP x7,  v17, v18, 0, v22

    // Secondary taps: +/- sec_d0, +/- sec_d2 (weight 2), +/- sec_d1, +/- sec_d3 (weight 1)
    CDEF_PAIR_8X2_CLIP x8,  v19, v20, 2
    CDEF_PAIR_8X2_CLIP x10, v19, v20, 2
    CDEF_PAIR_8X2_CLIP x9,  v19, v20, 1
    CDEF_PAIR_8X2_CLIP x11, v19, v20, 1

    // Round, add in, clip to [min, max]
    cmlt    v0.8h, v30.8h, #0
    cmlt    v1.8h, v31.8h, #0
    add     v30.8h, v30.8h, v23.8h
    add     v31.8h, v31.8h, v23.8h
    add     v30.8h, v30.8h, v0.8h
    add     v31.8h, v31.8h, v1.8h
    sshr    v30.8h, v30.8h, #4
    sshr    v31.8h, v31.8h, #4
    add     v30.8h, v30.8h, v24.8h
    add     v31.8h, v31.8h, v25.8h
    smin    v30.8h, v30.8h, v26.8h
    smin    v31.8h, v31.8h, v27.8h
    smax    v30.8h, v30.8h, v28.8h
    smax    v31.8h, v31.8h, v29.8h

    str     q30, [x0]
    str     q31, [x0, x1]
    add     x2, x2, x13
    add     x0, x0, x14
    subs    w4, w4, #2
    b.ne    .Lc8_ps_loop
    ret
    .size svt_cdef_filter_8xh_pri_sec_asm, .-svt_cdef_filter_8xh_pri_sec_asm


    .p2align 5
    .global svt_cdef_filter_8xh_pri_asm
    .hidden svt_cdef_filter_8xh_pri_asm
    .type svt_cdef_filter_8xh_pri_asm, %function
svt_cdef_filter_8xh_pri_asm:
    ldrsw   x6,  [x5, #0]           // pri_d0_b
    ldrsw   x7,  [x5, #4]           // pri_d1_b
    ldr     w12, [x5, #24]          // pri_strength
    dup     v17.8h, w12
    ldr     w12, [x5, #28]          // -pri_damping
    dup     v18.8h, w12
    ldr     w12, [x5, #40]          // pri_taps[0]
    dup     v21.8h, w12
    ldr     w12, [x5, #44]          // pri_taps[1]
    dup     v22.8h, w12
    movi    v23.8h, #8

    lsl     x13, x3, #1
    lsl     x14, x1, #1

    .p2align 4
.Lc8_p_loop:
    ldr     q24, [x2]
    ldr     q25, [x2, x3]
    movi    v30.8h, #0
    movi    v31.8h, #0

    CDEF_PAIR_8X2_NOCLIP x6, v17, v18, 0, v21
    CDEF_PAIR_8X2_NOCLIP x7, v17, v18, 0, v22

    cmlt    v0.8h, v30.8h, #0
    cmlt    v1.8h, v31.8h, #0
    add     v30.8h, v30.8h, v23.8h
    add     v31.8h, v31.8h, v23.8h
    add     v30.8h, v30.8h, v0.8h
    add     v31.8h, v31.8h, v1.8h
    sshr    v30.8h, v30.8h, #4
    sshr    v31.8h, v31.8h, #4
    add     v30.8h, v30.8h, v24.8h
    add     v31.8h, v31.8h, v25.8h

    str     q30, [x0]
    str     q31, [x0, x1]
    add     x2, x2, x13
    add     x0, x0, x14
    subs    w4, w4, #2
    b.ne    .Lc8_p_loop
    ret
    .size svt_cdef_filter_8xh_pri_asm, .-svt_cdef_filter_8xh_pri_asm


    .p2align 5
    .global svt_cdef_filter_4xh_pri_sec_asm
    .hidden svt_cdef_filter_4xh_pri_sec_asm
    .type svt_cdef_filter_4xh_pri_sec_asm, %function
svt_cdef_filter_4xh_pri_sec_asm:
    ldrsw   x6,  [x5, #0]
    ldrsw   x7,  [x5, #4]
    ldrsw   x8,  [x5, #8]
    ldrsw   x9,  [x5, #12]
    ldrsw   x10, [x5, #16]
    ldrsw   x11, [x5, #20]

    mov     w12, #0xBFFF
    dup     v16.8h, w12
    ldr     w12, [x5, #24]
    dup     v17.8h, w12
    ldr     w12, [x5, #28]
    dup     v18.8h, w12
    ldr     w12, [x5, #32]
    dup     v19.8h, w12
    ldr     w12, [x5, #36]
    dup     v20.8h, w12
    ldr     w12, [x5, #40]
    dup     v21.8h, w12
    ldr     w12, [x5, #44]
    dup     v22.8h, w12
    movi    v23.8h, #8

    lsl     x17, x3, #1             // 2 * bstride_bytes
    lsl     x13, x3, #2             // 4 * bstride_bytes
    lsl     x14, x1, #1             // 2 * dstride_bytes

    .p2align 4
.Lc4_ps_loop:
    ldr     d24, [x2]
    add     x15, x2, x3
    ld1     {v24.d}[1], [x15]
    add     x15, x2, x17
    ldr     d25, [x15]
    add     x16, x15, x3
    ld1     {v25.d}[1], [x16]

    mov     v26.16b, v24.16b
    mov     v27.16b, v25.16b
    mov     v28.16b, v24.16b
    mov     v29.16b, v25.16b
    movi    v30.8h, #0
    movi    v31.8h, #0

    CDEF_PAIR_4X4_CLIP x6,  v17, v18, 0, v21
    CDEF_PAIR_4X4_CLIP x7,  v17, v18, 0, v22
    CDEF_PAIR_4X4_CLIP x8,  v19, v20, 2
    CDEF_PAIR_4X4_CLIP x10, v19, v20, 2
    CDEF_PAIR_4X4_CLIP x9,  v19, v20, 1
    CDEF_PAIR_4X4_CLIP x11, v19, v20, 1

    cmlt    v0.8h, v30.8h, #0
    cmlt    v1.8h, v31.8h, #0
    add     v30.8h, v30.8h, v23.8h
    add     v31.8h, v31.8h, v23.8h
    add     v30.8h, v30.8h, v0.8h
    add     v31.8h, v31.8h, v1.8h
    sshr    v30.8h, v30.8h, #4
    sshr    v31.8h, v31.8h, #4
    add     v30.8h, v30.8h, v24.8h
    add     v31.8h, v31.8h, v25.8h
    smin    v30.8h, v30.8h, v26.8h
    smin    v31.8h, v31.8h, v27.8h
    smax    v30.8h, v30.8h, v28.8h
    smax    v31.8h, v31.8h, v29.8h

    str     d30, [x0]
    add     x15, x0, x1
    st1     {v30.d}[1], [x15]
    add     x0, x0, x14
    str     d31, [x0]
    add     x15, x0, x1
    st1     {v31.d}[1], [x15]
    add     x0, x0, x14
    add     x2, x2, x13
    subs    w4, w4, #4
    b.ne    .Lc4_ps_loop
    ret
    .size svt_cdef_filter_4xh_pri_sec_asm, .-svt_cdef_filter_4xh_pri_sec_asm


    .p2align 5
    .global svt_cdef_filter_4xh_pri_asm
    .hidden svt_cdef_filter_4xh_pri_asm
    .type svt_cdef_filter_4xh_pri_asm, %function
svt_cdef_filter_4xh_pri_asm:
    ldrsw   x6,  [x5, #0]
    ldrsw   x7,  [x5, #4]
    ldr     w12, [x5, #24]
    dup     v17.8h, w12
    ldr     w12, [x5, #28]
    dup     v18.8h, w12
    ldr     w12, [x5, #40]
    dup     v21.8h, w12
    ldr     w12, [x5, #44]
    dup     v22.8h, w12
    movi    v23.8h, #8

    lsl     x17, x3, #1
    lsl     x13, x3, #2
    lsl     x14, x1, #1

    .p2align 4
.Lc4_p_loop:
    ldr     d24, [x2]
    add     x15, x2, x3
    ld1     {v24.d}[1], [x15]
    add     x15, x2, x17
    ldr     d25, [x15]
    add     x16, x15, x3
    ld1     {v25.d}[1], [x16]

    movi    v30.8h, #0
    movi    v31.8h, #0

    CDEF_PAIR_4X4_NOCLIP x6, v17, v18, 0, v21
    CDEF_PAIR_4X4_NOCLIP x7, v17, v18, 0, v22

    cmlt    v0.8h, v30.8h, #0
    cmlt    v1.8h, v31.8h, #0
    add     v30.8h, v30.8h, v23.8h
    add     v31.8h, v31.8h, v23.8h
    add     v30.8h, v30.8h, v0.8h
    add     v31.8h, v31.8h, v1.8h
    sshr    v30.8h, v30.8h, #4
    sshr    v31.8h, v31.8h, #4
    add     v30.8h, v30.8h, v24.8h
    add     v31.8h, v31.8h, v25.8h

    str     d30, [x0]
    add     x15, x0, x1
    st1     {v30.d}[1], [x15]
    add     x0, x0, x14
    str     d31, [x0]
    add     x15, x0, x1
    st1     {v31.d}[1], [x15]
    add     x0, x0, x14
    add     x2, x2, x13
    subs    w4, w4, #4
    b.ne    .Lc4_p_loop
    ret
    .size svt_cdef_filter_4xh_pri_asm, .-svt_cdef_filter_4xh_pri_asm

    .section .note.GNU-stack,"",%progbits
