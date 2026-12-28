/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE.md and PATENTS in the project root.
 */
    .arch armv8.2-a+dotprod
    .text
    .p2align 4
.Lpairs:
    .byte 0,1,2,3,4,5,6,7, 1,2,3,4,5,6,7,8
    .byte 2,3,4,5,6,7,8,9, 3,4,5,6,7,8,9,10
    .byte 4,5,6,7,8,9,10,11, 5,6,7,8,9,10,11,12
    .byte 6,7,8,9,10,11,12,13, 7,8,9,10,11,12,13,14

// Horizontal pass of an interior 8x8 warp. x0 input, w1 stride, x2 tmp,
// w3 phase at the first tap row, w4 alpha, w5 beta, x6 filter table,
// x7 regular dot-product permutes. Eight columns and fifteen rows.
// Every filter sums to 128 and its taps fit in signed bytes. Converting
// pixels to signed samples requires 128*128 in addition to the 16384
// horizontal bias. Keep 32-bit sums until the rounded shift by three.
    .p2align 5
    .global svt_warp_horiz_8x15_dotprod
    .hidden svt_warp_horiz_8x15_dotprod
    .type svt_warp_horiz_8x15_dotprod, %function
svt_warp_horiz_8x15_dotprod:
    sxtw    x1, w1
    mov     w8, #15
    movi    v6.16b, #128
    cbnz    w4, .Lvary
    ldp     q0, q1, [x7]
    ldr     q2, [x7, #32]
    // One filter per row. The middle permutation serves both halves.
.Lsame:
    asr     w9, w3, #10
    ld1     {v3.16b}, [x0], x1
    lsl     w9, w9, #4
    add     w3, w3, w5
    ldr     q4, [x6, w9, uxtw]
    movi    v16.4s, #128, lsl #8
    movi    v17.4s, #128, lsl #8
    eor     v3.16b, v3.16b, v6.16b
    xtn     v4.8b, v4.8h
    tbl     v18.16b, {v3.16b}, v0.16b
    tbl     v19.16b, {v3.16b}, v1.16b
    tbl     v20.16b, {v3.16b}, v2.16b
    subs    w8, w8, #1
    sdot    v16.4s, v18.16b, v4.4b[0]
    sdot    v17.4s, v19.16b, v4.4b[0]
    sdot    v16.4s, v19.16b, v4.4b[1]
    sdot    v17.4s, v20.16b, v4.4b[1]
    sqrshrun  v16.4h, v16.4s, #3
    sqrshrun2 v16.8h, v17.4s, #3
    str     q16, [x2], #16
    b.ne    .Lsame
    ret
.Lvary:
    adr     x7, .Lpairs
    ldp     q0, q1, [x7]
    ldp     q2, q3, [x7, #32]
    // Four independent phase chains. Each group of four bytes gets
    // half the bias before ADDP combines the two halves of each dot.
    add     w9, w3, w4
    add     w10, w3, w4, lsl #1
    add     w11, w9, w4, lsl #1
    lsl     w4, w4, #2
.Lrow:
    ld1     {v4.16b}, [x0], x1
    ubfx    w12, w3, #10, #9
    ubfx    w13, w9, #10, #9
    ubfx    w14, w10, #10, #9
    ubfx    w15, w11, #10, #9
    ldr     q16, [x6, x12, lsl #4]
    ldr     q17, [x6, x13, lsl #4]
    ldr     q18, [x6, x14, lsl #4]
    ldr     q19, [x6, x15, lsl #4]
    add     w12, w3, w4
    add     w13, w9, w4
    add     w14, w10, w4
    add     w15, w11, w4
    eor     v4.16b, v4.16b, v6.16b
    ubfx    w12, w12, #10, #9
    ubfx    w13, w13, #10, #9
    ubfx    w14, w14, #10, #9
    ubfx    w15, w15, #10, #9
    ldr     q20, [x6, x12, lsl #4]
    ldr     q21, [x6, x13, lsl #4]
    ldr     q22, [x6, x14, lsl #4]
    ldr     q23, [x6, x15, lsl #4]
    tbl     v24.16b, {v4.16b}, v0.16b
    tbl     v25.16b, {v4.16b}, v1.16b
    tbl     v26.16b, {v4.16b}, v2.16b
    tbl     v27.16b, {v4.16b}, v3.16b
    movi    v28.4s, #64, lsl #8
    movi    v29.4s, #64, lsl #8
    movi    v30.4s, #64, lsl #8
    movi    v31.4s, #64, lsl #8
    uzp1    v16.16b, v16.16b, v17.16b
    uzp1    v18.16b, v18.16b, v19.16b
    uzp1    v20.16b, v20.16b, v21.16b
    uzp1    v22.16b, v22.16b, v23.16b
    add     w3, w3, w5
    add     w9, w9, w5
    sdot    v28.4s, v24.16b, v16.16b
    sdot    v29.4s, v25.16b, v18.16b
    sdot    v30.4s, v26.16b, v20.16b
    sdot    v31.4s, v27.16b, v22.16b
    add     w10, w10, w5
    add     w11, w11, w5
    subs    w8, w8, #1
    addp    v28.4s, v28.4s, v29.4s
    addp    v30.4s, v30.4s, v31.4s
    sqrshrun  v28.4h, v28.4s, #3
    sqrshrun2 v28.8h, v30.4s, #3
    str     q28, [x2], #16
    b.ne    .Lrow
    ret
    .size svt_warp_horiz_8x15_dotprod, .-svt_warp_horiz_8x15_dotprod

    .section .note.GNU-stack,"",%progbits
