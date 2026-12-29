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
// uint32_t avm_highbd_8_mse16x16_neon(
//     const uint16_t* src, int src_stride,
//     const uint16_t* ref, int ref_stride, uint32_t* sse)
//
// Exact uint16_t 16x16 sum of squared differences, returning and storing *sse.
// Uses unsigned uabd + umlal/umlal2 (exact mod 2^32 for all uint16_t inputs).
// Leaf function.
// ============================================================================
    .p2align 5
    .global avm_highbd_8_mse16x16_neon
    .hidden avm_highbd_8_mse16x16_neon
    .type avm_highbd_8_mse16x16_neon, %function
avm_highbd_8_mse16x16_neon:
    sxtw    x1, w1
    lsl     x1, x1, #1              // src_stride * 2
    sxtw    x3, w3
    lsl     x3, x3, #1              // ref_stride * 2

    movi    v0.4s, #0
    movi    v1.4s, #0
    movi    v2.4s, #0
    movi    v3.4s, #0
    mov     w5, #8                  // 8 x 2 rows = 16 rows
.Lmse16_loop:
    ldp     q4,  q5,  [x0]
    add     x0, x0, x1
    ldp     q6,  q7,  [x2]
    add     x2, x2, x3
    uabd    v4.8h, v4.8h, v6.8h
    uabd    v5.8h, v5.8h, v7.8h
    umlal   v0.4s, v4.4h, v4.4h
    umlal2  v1.4s, v4.8h, v4.8h
    umlal   v2.4s, v5.4h, v5.4h
    umlal2  v3.4s, v5.8h, v5.8h

    ldp     q4,  q5,  [x0]
    add     x0, x0, x1
    ldp     q6,  q7,  [x2]
    add     x2, x2, x3
    uabd    v4.8h, v4.8h, v6.8h
    uabd    v5.8h, v5.8h, v7.8h
    umlal   v0.4s, v4.4h, v4.4h
    umlal2  v1.4s, v4.8h, v4.8h
    umlal   v2.4s, v5.4h, v5.4h
    umlal2  v3.4s, v5.8h, v5.8h

    subs    w5, w5, #1
    b.ne    .Lmse16_loop

    add     v0.4s, v0.4s, v1.4s
    add     v2.4s, v2.4s, v3.4s
    add     v0.4s, v0.4s, v2.4s
    addv    s0, v0.4s
    fmov    w0, s0
    str     w0, [x4]
    ret
    .size avm_highbd_8_mse16x16_neon, .-avm_highbd_8_mse16x16_neon

    .section .note.GNU-stack,"",%progbits
