/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */

    .arch armv8.2-a+dotprod
    .text

// x0 = first input tap, x1 = input stride, x2 = dst, x3 = dst stride,
// x4 = coefficients, w5 = width (multiple of 8), w6 = height.
// x7 = svt_kDotProdPermuteTbl. The existing dot-product input padding
// allows a 16-byte load per eight output pixels (15 bytes consumed).
    .p2align 5
    .global svt_convolve8_horiz_dotprod_asm
    .hidden svt_convolve8_horiz_dotprod_asm
    .type svt_convolve8_horiz_dotprod_asm, %function
svt_convolve8_horiz_dotprod_asm:
    ldr     q0, [x4]
    ldp     q1, q2, [x7]
    ldr     q3, [x7, #32]
    movi    v4.16b, #128
    shrn    v0.8b, v0.8h, #1
    cmp     w6, #4
    b.lt    .Ltail
.Lrows:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w5
.Lcols:
    mov     x11, x8
    mov     x12, x9
    ld1     {v16.16b}, [x11], x1
    ld1     {v17.16b}, [x11], x1
    ld1     {v18.16b}, [x11], x1
    ld1     {v19.16b}, [x11], x1
    // Shift the sample range by -128 for SDOT. The filter sums to 64
    // after halving, so start each lane at 128 * 64.
    movi    v24.4s, #32, lsl #8
    movi    v25.4s, #32, lsl #8
    movi    v26.4s, #32, lsl #8
    movi    v27.4s, #32, lsl #8
    .irp n,16,17,18,19
        eor v\n\().16b, v\n\().16b, v4.16b
    .endr
    tbl     v20.16b, {v16.16b}, v1.16b
    tbl     v21.16b, {v17.16b}, v1.16b
    tbl     v22.16b, {v18.16b}, v1.16b
    tbl     v23.16b, {v19.16b}, v1.16b
    movi    v28.4s, #32, lsl #8
    movi    v29.4s, #32, lsl #8
    movi    v30.4s, #32, lsl #8
    movi    v31.4s, #32, lsl #8
    sdot    v24.4s, v20.16b, v0.4b[0]
    sdot    v25.4s, v21.16b, v0.4b[0]
    sdot    v26.4s, v22.16b, v0.4b[0]
    sdot    v27.4s, v23.16b, v0.4b[0]
    tbl     v20.16b, {v16.16b}, v2.16b
    tbl     v21.16b, {v17.16b}, v2.16b
    tbl     v22.16b, {v18.16b}, v2.16b
    tbl     v23.16b, {v19.16b}, v2.16b
    add     x8, x8, #8
    add     x9, x9, #8
    subs    w10, w10, #8
    sdot    v24.4s, v20.16b, v0.4b[1]
    sdot    v25.4s, v21.16b, v0.4b[1]
    sdot    v26.4s, v22.16b, v0.4b[1]
    sdot    v27.4s, v23.16b, v0.4b[1]
    tbl     v16.16b, {v16.16b}, v3.16b
    tbl     v17.16b, {v17.16b}, v3.16b
    tbl     v18.16b, {v18.16b}, v3.16b
    tbl     v19.16b, {v19.16b}, v3.16b
    sdot    v28.4s, v20.16b, v0.4b[0]
    sdot    v29.4s, v21.16b, v0.4b[0]
    sdot    v30.4s, v22.16b, v0.4b[0]
    sdot    v31.4s, v23.16b, v0.4b[0]
    sdot    v28.4s, v16.16b, v0.4b[1]
    sdot    v29.4s, v17.16b, v0.4b[1]
    sdot    v30.4s, v18.16b, v0.4b[1]
    sdot    v31.4s, v19.16b, v0.4b[1]
    // UZP1 narrows both 32-bit vectors into one 16-bit vector.
    uzp1    v24.8h, v24.8h, v28.8h
    uzp1    v25.8h, v25.8h, v29.8h
    uzp1    v26.8h, v26.8h, v30.8h
    uzp1    v27.8h, v27.8h, v31.8h
    .irp n,24,25,26,27
        sqrshrun v\n\().8b, v\n\().8h, #6
    .endr
    .irp n,24,25,26,27
        st1 {v\n\().8b}, [x12], x3
    .endr
    b.ne    .Lcols
    add     x0, x0, x1, lsl #2
    add     x2, x2, x3, lsl #2
    sub     w6, w6, #4
    cmp     w6, #4
    b.ge    .Lrows
    cbz     w6, .Lhdone
    // Two-pass prediction can request height + 7 rows.
.Ltail:
    mov     x8, #0
.Ltailcol:
    ldr     q16, [x0, x8]
    movi    v24.4s, #32, lsl #8
    movi    v25.4s, #32, lsl #8
    eor     v16.16b, v16.16b, v4.16b
    tbl     v17.16b, {v16.16b}, v1.16b
    tbl     v18.16b, {v16.16b}, v2.16b
    tbl     v19.16b, {v16.16b}, v3.16b
    sdot    v24.4s, v17.16b, v0.4b[0]
    sdot    v25.4s, v18.16b, v0.4b[0]
    sdot    v24.4s, v18.16b, v0.4b[1]
    sdot    v25.4s, v19.16b, v0.4b[1]
    uzp1    v24.8h, v24.8h, v25.8h
    sqrshrun v24.8b, v24.8h, #6
    str     d24, [x2, x8]
    add     x8, x8, #8
    cmp     w8, w5
    b.lt    .Ltailcol
    add     x0, x0, x1
    add     x2, x2, x3
    subs    w6, w6, #1
    b.ne    .Ltail
.Lhdone:
    ret
    .size svt_convolve8_horiz_dotprod_asm, .-svt_convolve8_horiz_dotprod_asm

// Vertical regular filter. The outer taps of the eight-entry coefficient
// table are zero. Skip those rows and keep the other five overlapping rows
// in registers. Halved, even taps give the same low 16 bits as SDOT+XTN.
// Input starts at tap 1. Height is a positive multiple of four.
    .p2align 5
    .global svt_convolve6_vert_asm
    .hidden svt_convolve6_vert_asm
    .type svt_convolve6_vert_asm, %function
svt_convolve6_vert_asm:
    ldr     q0, [x4]
    sshr    v0.8h, v0.8h, #1
.Lvcol:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w6
    .irp n,16,17,18,19,20
        ld1 {v\n\().8b}, [x8], x1
    .endr
    .irp n,16,17,18,19,20
        uxtl v\n\().8h, v\n\().8b
    .endr
.Lvrow:
    .irp n,21,22,23,24
        ld1 {v\n\().8b}, [x8], x1
    .endr
    mul     v1.8h, v16.8h, v0.h[1]
    mul     v2.8h, v17.8h, v0.h[1]
    mul     v3.8h, v18.8h, v0.h[1]
    mul     v4.8h, v19.8h, v0.h[1]
    .irp n,21,22,23,24
        uxtl v\n\().8h, v\n\().8b
    .endr
.macro tap i,a,b,c,d
    mla     v1.8h, \a\().8h, v0.h[\i]
    mla     v2.8h, \b\().8h, v0.h[\i]
    mla     v3.8h, \c\().8h, v0.h[\i]
    mla     v4.8h, \d\().8h, v0.h[\i]
.endm
    tap     2,v17,v18,v19,v20
    tap     3,v18,v19,v20,v21
    tap     4,v19,v20,v21,v22
    tap     5,v20,v21,v22,v23
    tap     6,v21,v22,v23,v24
    mov     v16.16b, v20.16b
    mov     v17.16b, v21.16b
    mov     v18.16b, v22.16b
    mov     v19.16b, v23.16b
    mov     v20.16b, v24.16b
    subs    w10, w10, #4
    .irp n,1,2,3,4
        sqrshrun v\n\().8b, v\n\().8h, #6
    .endr
    .irp n,1,2,3,4
        st1 {v\n\().8b}, [x9], x3
    .endr
    b.ne    .Lvrow
    add     x0, x0, #8
    add     x2, x2, #8
    subs    w5, w5, #8
    b.ne    .Lvcol
    ret
    .size svt_convolve6_vert_asm, .-svt_convolve6_vert_asm

    .section .note.GNU-stack,"",%progbits
