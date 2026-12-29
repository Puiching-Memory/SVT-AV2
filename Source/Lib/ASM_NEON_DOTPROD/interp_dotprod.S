/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */

    .arch armv8.2-a+dotprod
    .text

// x0 = first input tap, x1 = input stride, x2 = dst, x3 = dst stride,
// x4 = coefficients, w5 = width (4 or multiple of 8), w6 = height (> 0).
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
    dup     v5.4s, v0.s[1]
    dup     v0.4s, v0.s[0]
    cmp     w5, #4
    b.eq    .Lh8_w4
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
    sdot    v24.4s, v20.16b, v0.16b
    sdot    v25.4s, v21.16b, v0.16b
    sdot    v26.4s, v22.16b, v0.16b
    sdot    v27.4s, v23.16b, v0.16b
    tbl     v20.16b, {v16.16b}, v2.16b
    tbl     v21.16b, {v17.16b}, v2.16b
    tbl     v22.16b, {v18.16b}, v2.16b
    tbl     v23.16b, {v19.16b}, v2.16b
    add     x8, x8, #8
    add     x9, x9, #8
    subs    w10, w10, #8
    sdot    v24.4s, v20.16b, v5.16b
    sdot    v25.4s, v21.16b, v5.16b
    sdot    v26.4s, v22.16b, v5.16b
    sdot    v27.4s, v23.16b, v5.16b
    tbl     v16.16b, {v16.16b}, v3.16b
    tbl     v17.16b, {v17.16b}, v3.16b
    tbl     v18.16b, {v18.16b}, v3.16b
    tbl     v19.16b, {v19.16b}, v3.16b
    sdot    v28.4s, v20.16b, v0.16b
    sdot    v29.4s, v21.16b, v0.16b
    sdot    v30.4s, v22.16b, v0.16b
    sdot    v31.4s, v23.16b, v0.16b
    sdot    v28.4s, v16.16b, v5.16b
    sdot    v29.4s, v17.16b, v5.16b
    sdot    v30.4s, v18.16b, v5.16b
    sdot    v31.4s, v19.16b, v5.16b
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
    sdot    v24.4s, v17.16b, v0.16b
    sdot    v25.4s, v18.16b, v0.16b
    sdot    v24.4s, v18.16b, v5.16b
    sdot    v25.4s, v19.16b, v5.16b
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

    .p2align 4
.Lh8_w4:
    cmp     w6, #4
    b.lt    .Lh8_w4_tail
.Lh8_w4_loop:
    ld1     {v16.16b}, [x0], x1
    ld1     {v17.16b}, [x0], x1
    ld1     {v18.16b}, [x0], x1
    ld1     {v19.16b}, [x0], x1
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
    sdot    v24.4s, v20.16b, v0.16b
    sdot    v25.4s, v21.16b, v0.16b
    sdot    v26.4s, v22.16b, v0.16b
    sdot    v27.4s, v23.16b, v0.16b
    tbl     v16.16b, {v16.16b}, v2.16b
    tbl     v17.16b, {v17.16b}, v2.16b
    tbl     v18.16b, {v18.16b}, v2.16b
    tbl     v19.16b, {v19.16b}, v2.16b
    sdot    v24.4s, v16.16b, v5.16b
    sdot    v25.4s, v17.16b, v5.16b
    sdot    v26.4s, v18.16b, v5.16b
    sdot    v27.4s, v19.16b, v5.16b
    uzp1    v24.8h, v24.8h, v25.8h
    uzp1    v26.8h, v26.8h, v27.8h
    sqrshrun v24.8b, v24.8h, #6
    sqrshrun v26.8b, v26.8h, #6
    st1     {v24.s}[0], [x2], x3
    st1     {v24.s}[1], [x2], x3
    st1     {v26.s}[0], [x2], x3
    st1     {v26.s}[1], [x2], x3
    sub     w6, w6, #4
    cmp     w6, #4
    b.ge    .Lh8_w4_loop
    cbz     w6, .Lhdone
.Lh8_w4_tail:
    ld1     {v16.16b}, [x0], x1
    movi    v24.4s, #32, lsl #8
    eor     v16.16b, v16.16b, v4.16b
    tbl     v17.16b, {v16.16b}, v1.16b
    tbl     v18.16b, {v16.16b}, v2.16b
    sdot    v24.4s, v17.16b, v0.16b
    sdot    v24.4s, v18.16b, v5.16b
    xtn     v24.4h, v24.4s
    sqrshrun v24.8b, v24.8h, #6
    st1     {v24.s}[0], [x2], x3
    subs    w6, w6, #1
    b.ne    .Lh8_w4_tail
    ret
    .size svt_convolve8_horiz_dotprod_asm, .-svt_convolve8_horiz_dotprod_asm

// 4-tap horizontal DotProd filter (USE_4_TAPS in subpel ME / 4-wide filters).
// x0 = src starting at tap 2, x1 = src_stride, x2 = dst, x3 = dst_stride,
// x4 = 8-entry filter_x (active taps at [2..5]), w5 = w (4 or multiple of 8),
// w6 = h (> 0), x7 = svt_kDotProdPermuteTbl.
    .p2align 5
    .global svt_convolve4_horiz_dotprod_asm
    .hidden svt_convolve4_horiz_dotprod_asm
    .type svt_convolve4_horiz_dotprod_asm, %function
svt_convolve4_horiz_dotprod_asm:
    ldr     d0, [x4, #4]
    ldp     q1, q2, [x7]
    movi    v4.16b, #128
    shrn    v0.8b, v0.8h, #1
    dup     v0.4s, v0.s[0]
    cmp     w5, #4
    b.eq    .Lh4_w4
    cmp     w6, #4
    b.lt    .Lh4_tail
.Lh4_rows:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w5
.Lh4_cols:
    mov     x11, x8
    mov     x12, x9
    ld1     {v16.16b}, [x11], x1
    ld1     {v17.16b}, [x11], x1
    ld1     {v18.16b}, [x11], x1
    ld1     {v19.16b}, [x11], x1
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
    sdot    v24.4s, v20.16b, v0.16b
    sdot    v25.4s, v21.16b, v0.16b
    sdot    v26.4s, v22.16b, v0.16b
    sdot    v27.4s, v23.16b, v0.16b
    tbl     v16.16b, {v16.16b}, v2.16b
    tbl     v17.16b, {v17.16b}, v2.16b
    tbl     v18.16b, {v18.16b}, v2.16b
    tbl     v19.16b, {v19.16b}, v2.16b
    add     x8, x8, #8
    add     x9, x9, #8
    subs    w10, w10, #8
    sdot    v28.4s, v16.16b, v0.16b
    sdot    v29.4s, v17.16b, v0.16b
    sdot    v30.4s, v18.16b, v0.16b
    sdot    v31.4s, v19.16b, v0.16b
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
    b.ne    .Lh4_cols
    add     x0, x0, x1, lsl #2
    add     x2, x2, x3, lsl #2
    sub     w6, w6, #4
    cmp     w6, #4
    b.ge    .Lh4_rows
    cbz     w6, .Lh4_done
.Lh4_tail:
    mov     x8, #0
.Lh4_tailcol:
    ldr     q16, [x0, x8]
    movi    v24.4s, #32, lsl #8
    movi    v25.4s, #32, lsl #8
    eor     v16.16b, v16.16b, v4.16b
    tbl     v17.16b, {v16.16b}, v1.16b
    tbl     v18.16b, {v16.16b}, v2.16b
    sdot    v24.4s, v17.16b, v0.16b
    sdot    v25.4s, v18.16b, v0.16b
    uzp1    v24.8h, v24.8h, v25.8h
    sqrshrun v24.8b, v24.8h, #6
    str     d24, [x2, x8]
    add     x8, x8, #8
    cmp     w8, w5
    b.lt    .Lh4_tailcol
    add     x0, x0, x1
    add     x2, x2, x3
    subs    w6, w6, #1
    b.ne    .Lh4_tail
.Lh4_done:
    ret

    .p2align 4
.Lh4_w4:
    cmp     w6, #4
    b.lt    .Lh4_w4_tail
.Lh4_w4_loop:
    ld1     {v16.8b}, [x0], x1
    ld1     {v17.8b}, [x0], x1
    ld1     {v18.8b}, [x0], x1
    ld1     {v19.8b}, [x0], x1
    movi    v24.4s, #32, lsl #8
    movi    v25.4s, #32, lsl #8
    movi    v26.4s, #32, lsl #8
    movi    v27.4s, #32, lsl #8
    .irp n,16,17,18,19
        eor v\n\().8b, v\n\().8b, v4.8b
    .endr
    tbl     v20.16b, {v16.16b}, v1.16b
    tbl     v21.16b, {v17.16b}, v1.16b
    tbl     v22.16b, {v18.16b}, v1.16b
    tbl     v23.16b, {v19.16b}, v1.16b
    sdot    v24.4s, v20.16b, v0.16b
    sdot    v25.4s, v21.16b, v0.16b
    sdot    v26.4s, v22.16b, v0.16b
    sdot    v27.4s, v23.16b, v0.16b
    uzp1    v24.8h, v24.8h, v25.8h
    uzp1    v26.8h, v26.8h, v27.8h
    sqrshrun v24.8b, v24.8h, #6
    sqrshrun v26.8b, v26.8h, #6
    st1     {v24.s}[0], [x2], x3
    st1     {v24.s}[1], [x2], x3
    st1     {v26.s}[0], [x2], x3
    st1     {v26.s}[1], [x2], x3
    sub     w6, w6, #4
    cmp     w6, #4
    b.ge    .Lh4_w4_loop
    cbz     w6, .Lh4_done
.Lh4_w4_tail:
    ld1     {v16.8b}, [x0], x1
    movi    v24.4s, #32, lsl #8
    eor     v16.8b, v16.8b, v4.8b
    tbl     v17.16b, {v16.16b}, v1.16b
    sdot    v24.4s, v17.16b, v0.16b
    xtn     v24.4h, v24.4s
    sqrshrun v24.8b, v24.8h, #6
    st1     {v24.s}[0], [x2], x3
    subs    w6, w6, #1
    b.ne    .Lh4_w4_tail
    ret
    .size svt_convolve4_horiz_dotprod_asm, .-svt_convolve4_horiz_dotprod_asm

// Vertical 4-tap filter (USE_4_TAPS in subpel ME). Input starts at tap 2.
// x0 = src, x1 = src_stride, x2 = dst, x3 = dst_stride, x4 = filter_y,
// w5 = w (4 or multiple of 8), w6 = h (positive multiple of 4).
    .p2align 5
    .global svt_convolve4_vert_asm
    .hidden svt_convolve4_vert_asm
    .type svt_convolve4_vert_asm, %function
svt_convolve4_vert_asm:
    ldr     d0, [x4, #4]
    sshr    v0.4h, v0.4h, #1
    cmp     w5, #4
    b.eq    .Lv4_w4
    cmp     w5, #16
    b.lt    .Lv4_w8
.Lv4_w16:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w6
    ld1     {v16.16b}, [x8], x1
    ld1     {v18.16b}, [x8], x1
    ld1     {v20.16b}, [x8], x1
    uxtl2   v17.8h, v16.16b
    uxtl    v16.8h, v16.8b
    uxtl2   v19.8h, v18.16b
    uxtl    v18.8h, v18.8b
    uxtl2   v21.8h, v20.16b
    uxtl    v20.8h, v20.8b
.Lv4_w16_row:
    ld1     {v22.16b}, [x8], x1
    ld1     {v24.16b}, [x8], x1
    mul     v1.8h, v16.8h, v0.h[0]
    mul     v2.8h, v17.8h, v0.h[0]
    mul     v3.8h, v18.8h, v0.h[0]
    mul     v4.8h, v19.8h, v0.h[0]
    uxtl2   v23.8h, v22.16b
    uxtl    v22.8h, v22.8b
    uxtl2   v25.8h, v24.16b
    uxtl    v24.8h, v24.8b
    mla     v1.8h, v18.8h, v0.h[1]
    mla     v2.8h, v19.8h, v0.h[1]
    mla     v3.8h, v20.8h, v0.h[1]
    mla     v4.8h, v21.8h, v0.h[1]
    mla     v1.8h, v20.8h, v0.h[2]
    mla     v2.8h, v21.8h, v0.h[2]
    mla     v3.8h, v22.8h, v0.h[2]
    mla     v4.8h, v23.8h, v0.h[2]
    mla     v1.8h, v22.8h, v0.h[3]
    mla     v2.8h, v23.8h, v0.h[3]
    mla     v3.8h, v24.8h, v0.h[3]
    mla     v4.8h, v25.8h, v0.h[3]
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun2 v1.16b, v2.8h, #6
    sqrshrun v3.8b, v3.8h, #6
    sqrshrun2 v3.16b, v4.8h, #6
    st1     {v1.16b}, [x9], x3
    st1     {v3.16b}, [x9], x3
    ld1     {v26.16b}, [x8], x1
    ld1     {v28.16b}, [x8], x1
    mul     v1.8h, v20.8h, v0.h[0]
    mul     v2.8h, v21.8h, v0.h[0]
    mul     v3.8h, v22.8h, v0.h[0]
    mul     v4.8h, v23.8h, v0.h[0]
    uxtl2   v27.8h, v26.16b
    uxtl    v26.8h, v26.8b
    uxtl2   v29.8h, v28.16b
    uxtl    v28.8h, v28.8b
    mla     v1.8h, v22.8h, v0.h[1]
    mla     v2.8h, v23.8h, v0.h[1]
    mla     v3.8h, v24.8h, v0.h[1]
    mla     v4.8h, v25.8h, v0.h[1]
    mla     v1.8h, v24.8h, v0.h[2]
    mla     v2.8h, v25.8h, v0.h[2]
    mla     v3.8h, v26.8h, v0.h[2]
    mla     v4.8h, v27.8h, v0.h[2]
    mla     v1.8h, v26.8h, v0.h[3]
    mla     v2.8h, v27.8h, v0.h[3]
    mla     v3.8h, v28.8h, v0.h[3]
    mla     v4.8h, v29.8h, v0.h[3]
    mov     v16.16b, v24.16b
    mov     v17.16b, v25.16b
    mov     v18.16b, v26.16b
    mov     v19.16b, v27.16b
    mov     v20.16b, v28.16b
    mov     v21.16b, v29.16b
    subs    w10, w10, #4
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun2 v1.16b, v2.8h, #6
    sqrshrun v3.8b, v3.8h, #6
    sqrshrun2 v3.16b, v4.8h, #6
    st1     {v1.16b}, [x9], x3
    st1     {v3.16b}, [x9], x3
    b.ne    .Lv4_w16_row
    add     x0, x0, #16
    add     x2, x2, #16
    sub     w5, w5, #16
    cmp     w5, #16
    b.ge    .Lv4_w16
    cbz     w5, .Lv4_done
.Lv4_w8:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w6
    .irp n,16,17,18
        ld1 {v\n\().8b}, [x8], x1
    .endr
    .irp n,16,17,18
        uxtl v\n\().8h, v\n\().8b
    .endr
.Lv4_w8_row:
    .irp n,19,20,21,22
        ld1 {v\n\().8b}, [x8], x1
    .endr
    mul     v1.8h, v16.8h, v0.h[0]
    mul     v2.8h, v17.8h, v0.h[0]
    mul     v3.8h, v18.8h, v0.h[0]
    .irp n,19,20,21,22
        uxtl v\n\().8h, v\n\().8b
    .endr
    mul     v4.8h, v19.8h, v0.h[0]
    mla     v1.8h, v17.8h, v0.h[1]
    mla     v2.8h, v18.8h, v0.h[1]
    mla     v3.8h, v19.8h, v0.h[1]
    mla     v4.8h, v20.8h, v0.h[1]
    mla     v1.8h, v18.8h, v0.h[2]
    mla     v2.8h, v19.8h, v0.h[2]
    mla     v3.8h, v20.8h, v0.h[2]
    mla     v4.8h, v21.8h, v0.h[2]
    mla     v1.8h, v19.8h, v0.h[3]
    mla     v2.8h, v20.8h, v0.h[3]
    mla     v3.8h, v21.8h, v0.h[3]
    mla     v4.8h, v22.8h, v0.h[3]
    mov     v16.16b, v20.16b
    mov     v17.16b, v21.16b
    mov     v18.16b, v22.16b
    subs    w10, w10, #4
    .irp n,1,2,3,4
        sqrshrun v\n\().8b, v\n\().8h, #6
    .endr
    .irp n,1,2,3,4
        st1 {v\n\().8b}, [x9], x3
    .endr
    b.ne    .Lv4_w8_row
.Lv4_done:
    ret

    .p2align 4
.Lv4_w4:
    ld1     {v16.s}[0], [x0], x1
    ld1     {v17.s}[0], [x0], x1
    ld1     {v18.s}[0], [x0], x1
    ins     v16.s[1], v17.s[0]
    ins     v17.s[1], v18.s[0]
    uxtl    v16.8h, v16.8b
    uxtl    v17.8h, v17.8b
.Lv4_w4_row:
    ld1     {v19.s}[0], [x0], x1
    ld1     {v20.s}[0], [x0], x1
    ld1     {v21.s}[0], [x0], x1
    ld1     {v22.s}[0], [x0], x1
    ins     v18.s[1], v19.s[0]
    ins     v19.s[1], v20.s[0]
    ins     v20.s[1], v21.s[0]
    ins     v21.s[1], v22.s[0]
    uxtl    v23.8h, v18.8b
    uxtl    v24.8h, v19.8b
    uxtl    v25.8h, v20.8b
    uxtl    v26.8h, v21.8b
    mul     v1.8h, v16.8h, v0.h[0]
    mul     v2.8h, v23.8h, v0.h[0]
    mla     v1.8h, v17.8h, v0.h[1]
    mla     v2.8h, v24.8h, v0.h[1]
    mla     v1.8h, v23.8h, v0.h[2]
    mla     v2.8h, v25.8h, v0.h[2]
    mla     v1.8h, v24.8h, v0.h[3]
    mla     v2.8h, v26.8h, v0.h[3]
    mov     v16.16b, v25.16b
    mov     v17.16b, v26.16b
    mov     v18.16b, v22.16b
    subs    w6, w6, #4
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun v2.8b, v2.8h, #6
    st1     {v1.s}[0], [x2], x3
    st1     {v1.s}[1], [x2], x3
    st1     {v2.s}[0], [x2], x3
    st1     {v2.s}[1], [x2], x3
    b.ne    .Lv4_w4_row
    ret
    .size svt_convolve4_vert_asm, .-svt_convolve4_vert_asm

// Vertical regular 6-tap filter. The outer taps of the eight-entry coefficient
// table are zero. Input starts at tap 1. Height is a positive multiple of four.
// Supports w == 4 and multiples of 8 (with 16-wide main loop).
    .p2align 5
    .global svt_convolve6_vert_asm
    .hidden svt_convolve6_vert_asm
    .type svt_convolve6_vert_asm, %function
svt_convolve6_vert_asm:
    ldr     q0, [x4]
    sshr    v0.8h, v0.8h, #1
    cmp     w5, #4
    b.eq    .Lv6_w4
    cmp     w5, #16
    b.lt    .Lvcol
.Lv6_w16:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w6
    ld1     {v16.16b}, [x8], x1
    ld1     {v18.16b}, [x8], x1
    ld1     {v20.16b}, [x8], x1
    ld1     {v22.16b}, [x8], x1
    ld1     {v24.16b}, [x8], x1
    uxtl2   v17.8h, v16.16b
    uxtl    v16.8h, v16.8b
    uxtl2   v19.8h, v18.16b
    uxtl    v18.8h, v18.8b
    uxtl2   v21.8h, v20.16b
    uxtl    v20.8h, v20.8b
    uxtl2   v23.8h, v22.16b
    uxtl    v22.8h, v22.8b
    uxtl2   v25.8h, v24.16b
    uxtl    v24.8h, v24.8b
.Lv6_w16_row:
    // Load rows 5 and 6 -> (v26,v27), (v28,v29)
    ld1     {v26.16b}, [x8], x1
    ld1     {v28.16b}, [x8], x1
    mul     v1.8h, v16.8h, v0.h[1]
    mul     v2.8h, v17.8h, v0.h[1]
    mul     v3.8h, v18.8h, v0.h[1]
    mul     v4.8h, v19.8h, v0.h[1]
    uxtl2   v27.8h, v26.16b
    uxtl    v26.8h, v26.8b
    uxtl2   v29.8h, v28.16b
    uxtl    v28.8h, v28.8b
    mla     v1.8h, v18.8h, v0.h[2]
    mla     v2.8h, v19.8h, v0.h[2]
    mla     v3.8h, v20.8h, v0.h[2]
    mla     v4.8h, v21.8h, v0.h[2]
    mla     v1.8h, v20.8h, v0.h[3]
    mla     v2.8h, v21.8h, v0.h[3]
    mla     v3.8h, v22.8h, v0.h[3]
    mla     v4.8h, v23.8h, v0.h[3]
    mla     v1.8h, v22.8h, v0.h[4]
    mla     v2.8h, v23.8h, v0.h[4]
    mla     v3.8h, v24.8h, v0.h[4]
    mla     v4.8h, v25.8h, v0.h[4]
    mla     v1.8h, v24.8h, v0.h[5]
    mla     v2.8h, v25.8h, v0.h[5]
    mla     v3.8h, v26.8h, v0.h[5]
    mla     v4.8h, v27.8h, v0.h[5]
    mla     v1.8h, v26.8h, v0.h[6]
    mla     v2.8h, v27.8h, v0.h[6]
    mla     v3.8h, v28.8h, v0.h[6]
    mla     v4.8h, v29.8h, v0.h[6]
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun2 v1.16b, v2.8h, #6
    sqrshrun v3.8b, v3.8h, #6
    sqrshrun2 v3.16b, v4.8h, #6
    st1     {v1.16b}, [x9], x3
    st1     {v3.16b}, [x9], x3
    // Load rows 7 and 8 -> (v5,v6), (v30,v31)
    ld1     {v5.16b}, [x8], x1
    ld1     {v30.16b}, [x8], x1
    mul     v1.8h, v20.8h, v0.h[1]
    mul     v2.8h, v21.8h, v0.h[1]
    mul     v3.8h, v22.8h, v0.h[1]
    mul     v4.8h, v23.8h, v0.h[1]
    uxtl2   v6.8h, v5.16b
    uxtl    v5.8h, v5.8b
    uxtl2   v31.8h, v30.16b
    uxtl    v30.8h, v30.8b
    mla     v1.8h, v22.8h, v0.h[2]
    mla     v2.8h, v23.8h, v0.h[2]
    mla     v3.8h, v24.8h, v0.h[2]
    mla     v4.8h, v25.8h, v0.h[2]
    mla     v1.8h, v24.8h, v0.h[3]
    mla     v2.8h, v25.8h, v0.h[3]
    mla     v3.8h, v26.8h, v0.h[3]
    mla     v4.8h, v27.8h, v0.h[3]
    mla     v1.8h, v26.8h, v0.h[4]
    mla     v2.8h, v27.8h, v0.h[4]
    mla     v3.8h, v28.8h, v0.h[4]
    mla     v4.8h, v29.8h, v0.h[4]
    mla     v1.8h, v28.8h, v0.h[5]
    mla     v2.8h, v29.8h, v0.h[5]
    mla     v3.8h, v5.8h,  v0.h[5]
    mla     v4.8h, v6.8h,  v0.h[5]
    mla     v1.8h, v5.8h,  v0.h[6]
    mla     v2.8h, v6.8h,  v0.h[6]
    mla     v3.8h, v30.8h, v0.h[6]
    mla     v4.8h, v31.8h, v0.h[6]
    mov     v16.16b, v24.16b
    mov     v17.16b, v25.16b
    mov     v18.16b, v26.16b
    mov     v19.16b, v27.16b
    mov     v20.16b, v28.16b
    mov     v21.16b, v29.16b
    mov     v22.16b, v5.16b
    mov     v23.16b, v6.16b
    mov     v24.16b, v30.16b
    mov     v25.16b, v31.16b
    subs    w10, w10, #4
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun2 v1.16b, v2.8h, #6
    sqrshrun v3.8b, v3.8h, #6
    sqrshrun2 v3.16b, v4.8h, #6
    st1     {v1.16b}, [x9], x3
    st1     {v3.16b}, [x9], x3
    b.ne    .Lv6_w16_row
    add     x0, x0, #16
    add     x2, x2, #16
    sub     w5, w5, #16
    cmp     w5, #16
    b.ge    .Lv6_w16
    cbz     w5, .Lv6_done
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
.Lv6_done:
    ret

    .p2align 4
.Lv6_w4:
    ld1     {v16.s}[0], [x0], x1
    ld1     {v17.s}[0], [x0], x1
    ld1     {v18.s}[0], [x0], x1
    ld1     {v19.s}[0], [x0], x1
    ld1     {v20.s}[0], [x0], x1
    ins     v16.s[1], v17.s[0]
    ins     v17.s[1], v18.s[0]
    ins     v18.s[1], v19.s[0]
    ins     v19.s[1], v20.s[0]
    .irp n,16,17,18,19
        uxtl v\n\().8h, v\n\().8b
    .endr
.Lv6_w4_row:
    ld1     {v21.s}[0], [x0], x1
    ld1     {v22.s}[0], [x0], x1
    ld1     {v23.s}[0], [x0], x1
    ld1     {v24.s}[0], [x0], x1
    ins     v20.s[1], v21.s[0]
    ins     v21.s[1], v22.s[0]
    ins     v22.s[1], v23.s[0]
    ins     v23.s[1], v24.s[0]
    uxtl    v25.8h, v20.8b
    uxtl    v26.8h, v21.8b
    uxtl    v27.8h, v22.8b
    uxtl    v28.8h, v23.8b
    mul     v1.8h, v16.8h, v0.h[1]
    mul     v2.8h, v18.8h, v0.h[1]
    mla     v1.8h, v17.8h, v0.h[2]
    mla     v2.8h, v19.8h, v0.h[2]
    mla     v1.8h, v18.8h, v0.h[3]
    mla     v2.8h, v25.8h, v0.h[3]
    mla     v1.8h, v19.8h, v0.h[4]
    mla     v2.8h, v26.8h, v0.h[4]
    mla     v1.8h, v25.8h, v0.h[5]
    mla     v2.8h, v27.8h, v0.h[5]
    mla     v1.8h, v26.8h, v0.h[6]
    mla     v2.8h, v28.8h, v0.h[6]
    mov     v16.16b, v25.16b
    mov     v17.16b, v26.16b
    mov     v18.16b, v27.16b
    mov     v19.16b, v28.16b
    mov     v20.16b, v24.16b
    subs    w6, w6, #4
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun v2.8b, v2.8h, #6
    st1     {v1.s}[0], [x2], x3
    st1     {v1.s}[1], [x2], x3
    st1     {v2.s}[0], [x2], x3
    st1     {v2.s}[1], [x2], x3
    b.ne    .Lv6_w4_row
    ret
    .size svt_convolve6_vert_asm, .-svt_convolve6_vert_asm

// Vertical 8-tap filter (exact int16_t accumulation for halved even AV2 taps:
// worst-case sharp filter range is [-7140, +23460], well inside int16_t).
// Input starts at tap 0. Supports w == 4 and multiples of 8; h multiple of 4.
    .p2align 5
    .global svt_convolve8_vert_asm
    .hidden svt_convolve8_vert_asm
    .type svt_convolve8_vert_asm, %function
svt_convolve8_vert_asm:
    ldr     q0, [x4]
    sshr    v0.8h, v0.8h, #1
    cmp     w5, #4
    b.eq    .Lv8_w4
.Lv8_col:
    mov     x8, x0
    mov     x9, x2
    mov     w10, w6
    .irp n,16,17,18,19,20,21,22
        ld1 {v\n\().8b}, [x8], x1
    .endr
    .irp n,16,17,18,19,20,21,22
        uxtl v\n\().8h, v\n\().8b
    .endr
.Lv8_row:
    .irp n,23,24,25,26
        ld1 {v\n\().8b}, [x8], x1
    .endr
    mul     v1.8h, v16.8h, v0.h[0]
    mul     v2.8h, v17.8h, v0.h[0]
    mul     v3.8h, v18.8h, v0.h[0]
    mul     v4.8h, v19.8h, v0.h[0]
    .irp n,23,24,25,26
        uxtl v\n\().8h, v\n\().8b
    .endr
    tap     1,v17,v18,v19,v20
    tap     2,v18,v19,v20,v21
    tap     3,v19,v20,v21,v22
    tap     4,v20,v21,v22,v23
    tap     5,v21,v22,v23,v24
    tap     6,v22,v23,v24,v25
    tap     7,v23,v24,v25,v26
    mov     v16.16b, v20.16b
    mov     v17.16b, v21.16b
    mov     v18.16b, v22.16b
    mov     v19.16b, v23.16b
    mov     v20.16b, v24.16b
    mov     v21.16b, v25.16b
    mov     v22.16b, v26.16b
    subs    w10, w10, #4
    .irp n,1,2,3,4
        sqrshrun v\n\().8b, v\n\().8h, #6
    .endr
    .irp n,1,2,3,4
        st1 {v\n\().8b}, [x9], x3
    .endr
    b.ne    .Lv8_row
    add     x0, x0, #8
    add     x2, x2, #8
    subs    w5, w5, #8
    b.ne    .Lv8_col
    ret

    .p2align 4
.Lv8_w4:
    ld1     {v16.s}[0], [x0], x1
    ld1     {v17.s}[0], [x0], x1
    ld1     {v18.s}[0], [x0], x1
    ld1     {v19.s}[0], [x0], x1
    ld1     {v20.s}[0], [x0], x1
    ld1     {v21.s}[0], [x0], x1
    ld1     {v22.s}[0], [x0], x1
    ins     v16.s[1], v17.s[0]
    ins     v17.s[1], v18.s[0]
    ins     v18.s[1], v19.s[0]
    ins     v19.s[1], v20.s[0]
    ins     v20.s[1], v21.s[0]
    ins     v21.s[1], v22.s[0]
    .irp n,16,17,18,19,20,21
        uxtl v\n\().8h, v\n\().8b
    .endr
.Lv8_w4_row:
    ld1     {v23.s}[0], [x0], x1
    ld1     {v24.s}[0], [x0], x1
    ld1     {v25.s}[0], [x0], x1
    ld1     {v26.s}[0], [x0], x1
    ins     v22.s[1], v23.s[0]
    ins     v23.s[1], v24.s[0]
    ins     v24.s[1], v25.s[0]
    ins     v25.s[1], v26.s[0]
    uxtl    v27.8h, v22.8b
    uxtl    v28.8h, v23.8b
    uxtl    v29.8h, v24.8b
    uxtl    v30.8h, v25.8b
    mul     v1.8h, v16.8h, v0.h[0]
    mul     v2.8h, v18.8h, v0.h[0]
    mla     v1.8h, v17.8h, v0.h[1]
    mla     v2.8h, v19.8h, v0.h[1]
    mla     v1.8h, v18.8h, v0.h[2]
    mla     v2.8h, v20.8h, v0.h[2]
    mla     v1.8h, v19.8h, v0.h[3]
    mla     v2.8h, v21.8h, v0.h[3]
    mla     v1.8h, v20.8h, v0.h[4]
    mla     v2.8h, v27.8h, v0.h[4]
    mla     v1.8h, v21.8h, v0.h[5]
    mla     v2.8h, v28.8h, v0.h[5]
    mla     v1.8h, v27.8h, v0.h[6]
    mla     v2.8h, v29.8h, v0.h[6]
    mla     v1.8h, v28.8h, v0.h[7]
    mla     v2.8h, v30.8h, v0.h[7]
    mov     v16.16b, v20.16b
    mov     v17.16b, v21.16b
    mov     v18.16b, v27.16b
    mov     v19.16b, v28.16b
    mov     v20.16b, v29.16b
    mov     v21.16b, v30.16b
    mov     v22.16b, v26.16b
    subs    w6, w6, #4
    sqrshrun v1.8b, v1.8h, #6
    sqrshrun v2.8b, v2.8h, #6
    st1     {v1.s}[0], [x2], x3
    st1     {v1.s}[1], [x2], x3
    st1     {v2.s}[0], [x2], x3
    st1     {v2.s}[1], [x2], x3
    b.ne    .Lv8_w4_row
    ret
    .size svt_convolve8_vert_asm, .-svt_convolve8_vert_asm

    .section .note.GNU-stack,"",%progbits
