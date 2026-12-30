/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */

    .arch armv8.2-a+dotprod
    .text

// A 16-byte source row and eight sliding windows of exactly 16 reference
// bytes. Keep eight independent dot-product chains per half block. LDUR
// permits unaligned byte offsets without reading beyond reference byte 22.
.macro sad_row a, b, c, d, e, f, g, h
    ldr     q0, [x13]
    ldr     q1, [x14]
    ldur    q2, [x14, #1]
    ldur    q3, [x14, #2]
    ldur    q4, [x14, #3]
    add     x13, x13, x1
    uabd    v1.16b, v0.16b, v1.16b
    uabd    v2.16b, v0.16b, v2.16b
    ldur    q5, [x14, #4]
    ldur    q6, [x14, #5]
    uabd    v3.16b, v0.16b, v3.16b
    uabd    v4.16b, v0.16b, v4.16b
    udot    \a\().4s, v1.16b, v7.16b
    udot    \b\().4s, v2.16b, v7.16b
    ldur    q1, [x14, #6]
    ldur    q2, [x14, #7]
    uabd    v5.16b, v0.16b, v5.16b
    uabd    v6.16b, v0.16b, v6.16b
    udot    \c\().4s, v3.16b, v7.16b
    udot    \d\().4s, v4.16b, v7.16b
    add     x14, x14, x3
    uabd    v1.16b, v0.16b, v1.16b
    uabd    v2.16b, v0.16b, v2.16b
    udot    \e\().4s, v5.16b, v7.16b
    udot    \f\().4s, v6.16b, v7.16b
    udot    \g\().4s, v1.16b, v7.16b
    udot    \h\().4s, v2.16b, v7.16b
.endm

    .p2align 4
.Lorder:
    .byte 0,1,4,5,2,3,6,7,8,9,12,13,10,11,14,15
.Lindices:
    .word 0,1,2,3
    .word 4,5,6,7

// Same ABI as svt_ext_all_sad_calculation_8x8_16x16_neon.
// x0..3 source and reference with strides, w4 packed MV, x5..7 best
// SAD8, SAD16, MV8. Stack args are MV16, costs16, unused costs8, sub_sad.
    .p2align 5
    .global svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod
    .hidden svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod
    .type svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod, %function
svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod:
    ldp     x8, x9, [sp]
    ldrb    w10, [sp, #24]
    mov     w11, #8
    lsl     w1, w1, w10
    lsl     w3, w3, w10
    lsr     w11, w11, w10
    mov     w12, #0
    adr     x16, .Lorder
    movi    v7.16b, #1
.Lblock:
    mov     x13, x0
    mov     x14, x2
    mov     w15, w11
    .irp reg,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        movi v\reg\().4s, #0
    .endr
.Ltop:
    sad_row v16,v17,v18,v19,v20,v21,v22,v23
    subs    w15, w15, #1
    b.ne    .Ltop
    mov     w15, w11
.Lbottom:
    sad_row v24,v25,v26,v27,v28,v29,v30,v31
    subs    w15, w15, #1
    b.ne    .Lbottom

    // One lane per 8x8 quadrant. Double the even-line sums for sub_sad.
    ldrb    w17, [x16, x12]
    addp    v16.4s, v16.4s, v24.4s
    addp    v17.4s, v17.4s, v25.4s
    addp    v18.4s, v18.4s, v26.4s
    addp    v19.4s, v19.4s, v27.4s
    addp    v20.4s, v20.4s, v28.4s
    addp    v21.4s, v21.4s, v29.4s
    addp    v22.4s, v22.4s, v30.4s
    addp    v23.4s, v23.4s, v31.4s
    cbz     w10, .Lfull
    .irp reg,16,17,18,19,20,21,22,23
        shl v\reg\().4s, v\reg\().4s, #1
    .endr
.Lfull:
    addp    v24.4s, v16.4s, v17.4s
    addp    v25.4s, v18.4s, v19.4s
    addp    v26.4s, v20.4s, v21.4s
    addp    v27.4s, v22.4s, v23.4s
    add     x15, x9, x17, lsl #5
    addp    v24.4s, v24.4s, v25.4s
    addp    v26.4s, v26.4s, v27.4s
    ldp     q28, q29, [x16, #16]
    ldr     w14, [x6, x17, lsl #2]
    stp     q24, q26, [x15]

    // Reduce (SAD << 3) | offset. The lower index wins ties. A maximum
    // SAD of 65280 leaves ample room for the three index bits.
    sli     v28.4s, v24.4s, #3
    sli     v29.4s, v26.4s, #3
    umin    v28.4s, v28.4s, v29.4s
    uminv   s28, v28.4s
    .irp n,0,1,2,3,4,5,6,7
        movi v\n\().4s, #\n
    .endr
    fmov    w15, s28
    lsr     w13, w15, #3
    cmp     w13, w14
    b.hs    .Lkeep16
    and     w15, w15, #7
    add     w15, w4, w15
    mov     w14, w4
    bfxil   w14, w15, #0, #16
    str     w13, [x6, x17, lsl #2]
    str     w14, [x8, x17, lsl #2]
.Lkeep16:
    sli     v0.4s, v16.4s, #3
    sli     v1.4s, v17.4s, #3
    sli     v2.4s, v18.4s, #3
    sli     v3.4s, v19.4s, #3
    sli     v4.4s, v20.4s, #3
    sli     v5.4s, v21.4s, #3
    sli     v6.4s, v22.4s, #3
    sli     v7.4s, v23.4s, #3
    lsl     x17, x17, #4
    umin    v0.4s, v0.4s, v1.4s
    umin    v2.4s, v2.4s, v3.4s
    umin    v4.4s, v4.4s, v5.4s
    umin    v6.4s, v6.4s, v7.4s
    ldr     q16, [x5, x17]
    ldr     q17, [x7, x17]
    umin    v0.4s, v0.4s, v2.4s
    umin    v4.4s, v4.4s, v6.4s
    dup     v18.4s, w4
    movi    v1.4s, #7
    umin    v0.4s, v0.4s, v4.4s
    movi    v7.16b, #1
    and     v1.16b, v1.16b, v0.16b
    ushr    v0.4s, v0.4s, #3
    // Halfword add prevents an X wrap from altering Y.
    add     v1.8h, v1.8h, v18.8h
    cmhi    v2.4s, v16.4s, v0.4s
    umin    v16.4s, v16.4s, v0.4s
    bit     v17.16b, v1.16b, v2.16b
    str     q16, [x5, x17]
    str     q17, [x7, x17]

    add     w12, w12, #1
    add     x0, x0, #16
    add     x2, x2, #16
    tst     w12, #3
    b.ne    .Lblock
    sub     x0, x0, #64
    sub     x2, x2, #64
    lsl     w15, w11, #1
    madd    x0, x1, x15, x0
    madd    x2, x3, x15, x2
    cmp     w12, #16
    b.ne    .Lblock
    ret
    .size svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod, .-svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod

// ============================================================================
// 8-way sliding DotProd SAD core macro for a 16-byte chunk (v0=src, v1=ref0, v2=ref1)
// Accumulates into v16..v23 using v7={1}. Clobbers v3..v6.
// ============================================================================
.macro SAD16_8WAY
    uabd    v3.16b, v0.16b, v1.16b
    ext     v4.16b, v1.16b, v2.16b, #1
    ext     v5.16b, v1.16b, v2.16b, #2
    ext     v6.16b, v1.16b, v2.16b, #3
    udot    v16.4s, v3.16b, v7.16b
    uabd    v4.16b, v0.16b, v4.16b
    uabd    v5.16b, v0.16b, v5.16b
    uabd    v6.16b, v0.16b, v6.16b
    udot    v17.4s, v4.16b, v7.16b
    ext     v3.16b, v1.16b, v2.16b, #4
    udot    v18.4s, v5.16b, v7.16b
    ext     v4.16b, v1.16b, v2.16b, #5
    udot    v19.4s, v6.16b, v7.16b
    ext     v5.16b, v1.16b, v2.16b, #6
    ext     v6.16b, v1.16b, v2.16b, #7
    uabd    v3.16b, v0.16b, v3.16b
    uabd    v4.16b, v0.16b, v4.16b
    uabd    v5.16b, v0.16b, v5.16b
    uabd    v6.16b, v0.16b, v6.16b
    udot    v20.4s, v3.16b, v7.16b
    udot    v21.4s, v4.16b, v7.16b
    udot    v22.4s, v5.16b, v7.16b
    udot    v23.4s, v6.16b, v7.16b
.endm

// void svt_sad16xhx8d_dotprod_asm(
//     const uint8_t* src, uint32_t src_stride, const uint8_t* ref,
//     uint32_t ref_stride, uint32_t h, uint32_t out[8])
// Computes 8 adjacent horizontal SADs in a single pass (halving src & ref loads).
    .p2align 5
    .global svt_sad16xhx8d_dotprod_asm
    .hidden svt_sad16xhx8d_dotprod_asm
    .type svt_sad16xhx8d_dotprod_asm, %function
svt_sad16xhx8d_dotprod_asm:
    movi    v7.16b, #1
    .irp reg,16,17,18,19,20,21,22,23
        movi v\reg\().4s, #0
    .endr
    .p2align 4
.Lsad16x8_row:
    ldr     q0, [x0]
    ldr     q1, [x2]
    ldr     q2, [x2, #16]
    add     x0, x0, w1, uxtw
    add     x2, x2, w3, uxtw
    SAD16_8WAY
    subs    w4, w4, #1
    b.ne    .Lsad16x8_row

    addp    v0.4s, v16.4s, v17.4s
    addp    v1.4s, v18.4s, v19.4s
    addp    v2.4s, v20.4s, v21.4s
    addp    v3.4s, v22.4s, v23.4s
    addp    v0.4s, v0.4s, v1.4s
    addp    v2.4s, v2.4s, v3.4s
    stp     q0, q2, [x5]
    ret
    .size svt_sad16xhx8d_dotprod_asm, .-svt_sad16xhx8d_dotprod_asm

// void svt_sadwxhx8d_dotprod_asm(
//     const uint8_t* src, uint32_t src_stride, const uint8_t* ref,
//     uint32_t ref_stride, uint32_t w, uint32_t h, uint32_t out[8])
// w is a positive multiple of 16 (32, 48, 64). Halves src & ref memory traffic.
    .p2align 5
    .global svt_sadwxhx8d_dotprod_asm
    .hidden svt_sadwxhx8d_dotprod_asm
    .type svt_sadwxhx8d_dotprod_asm, %function
svt_sadwxhx8d_dotprod_asm:
    movi    v7.16b, #1
    .irp reg,16,17,18,19,20,21,22,23
        movi v\reg\().4s, #0
    .endr
    .p2align 4
.Lsadwx8_row:
    mov     x7, x0
    mov     x8, x2
    mov     w9, w4
    ldr     q1, [x8]
.Lsadwx8_col:
    ldr     q0, [x7], #16
    ldr     q2, [x8, #16]
    add     x8, x8, #16
    SAD16_8WAY
    mov     v1.16b, v2.16b
    subs    w9, w9, #16
    b.ne    .Lsadwx8_col
    add     x0, x0, w1, uxtw
    add     x2, x2, w3, uxtw
    subs    w5, w5, #1
    b.ne    .Lsadwx8_row

    addp    v0.4s, v16.4s, v17.4s
    addp    v1.4s, v18.4s, v19.4s
    addp    v2.4s, v20.4s, v21.4s
    addp    v3.4s, v22.4s, v23.4s
    addp    v0.4s, v0.4s, v1.4s
    addp    v2.4s, v2.4s, v3.4s
    stp     q0, q2, [x6]
    ret
    .size svt_sadwxhx8d_dotprod_asm, .-svt_sadwxhx8d_dotprod_asm

// void svt_sad8xhx8d_neon_asm(
//     const uint8_t* src, uint32_t src_stride, const uint8_t* ref,
//     uint32_t ref_stride, uint32_t h, uint32_t out[8])
// Single-pass 8-way SAD for w == 8 (h <= 256, zero 16-bit overflow).
    .p2align 5
    .global svt_sad8xhx8d_neon_asm
    .hidden svt_sad8xhx8d_neon_asm
    .type svt_sad8xhx8d_neon_asm, %function
svt_sad8xhx8d_neon_asm:
    .irp reg,16,17,18,19,20,21,22,23
        movi v\reg\().8h, #0
    .endr
    .p2align 4
.Lsad8x8_row:
    ldr     d0, [x0]
    ldr     q1, [x2]
    add     x0, x0, w1, uxtw
    add     x2, x2, w3, uxtw
    ext     v2.16b, v1.16b, v1.16b, #1
    ext     v3.16b, v1.16b, v1.16b, #2
    ext     v4.16b, v1.16b, v1.16b, #3
    uabal   v16.8h, v0.8b, v1.8b
    uabal   v17.8h, v0.8b, v2.8b
    uabal   v18.8h, v0.8b, v3.8b
    uabal   v19.8h, v0.8b, v4.8b
    ext     v2.16b, v1.16b, v1.16b, #4
    ext     v3.16b, v1.16b, v1.16b, #5
    ext     v4.16b, v1.16b, v1.16b, #6
    ext     v5.16b, v1.16b, v1.16b, #7
    uabal   v20.8h, v0.8b, v2.8b
    uabal   v21.8h, v0.8b, v3.8b
    uabal   v22.8h, v0.8b, v4.8b
    uabal   v23.8h, v0.8b, v5.8b
    subs    w4, w4, #1
    b.ne    .Lsad8x8_row

    .irp reg,16,17,18,19,20,21,22,23
        uaddlp v\reg\().4s, v\reg\().8h
    .endr
    addp    v0.4s, v16.4s, v17.4s
    addp    v1.4s, v18.4s, v19.4s
    addp    v2.4s, v20.4s, v21.4s
    addp    v3.4s, v22.4s, v23.4s
    addp    v0.4s, v0.4s, v1.4s
    addp    v2.4s, v2.4s, v3.4s
    stp     q0, q2, [x5]
    ret
    .size svt_sad8xhx8d_neon_asm, .-svt_sad8xhx8d_neon_asm

    .section .note.GNU-stack,"",%progbits
