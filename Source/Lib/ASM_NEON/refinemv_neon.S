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
// unsigned int avm_sad_ds_lbd_neon(
//     const uint8_t* a, int a_stride, const uint8_t* b, int b_stride,
//     int width, int height)
//
// Downsampled-by-2-rows 8-bit SAD (y = 0, 2, 4, ... < height). Leaf function.
// ============================================================================
    .p2align 5
    .global avm_sad_ds_lbd_neon
    .hidden avm_sad_ds_lbd_neon
    .type avm_sad_ds_lbd_neon, %function
avm_sad_ds_lbd_neon:
    cmp     w5, #0
    b.le    .Lsad_ds_zero
    cmp     w4, #0
    b.le    .Lsad_ds_zero

    sxtw    x1, w1
    lsl     x1, x1, #1              // 2 * a_stride
    sxtw    x3, w3
    lsl     x3, x3, #1              // 2 * b_stride
    add     w5, w5, #1
    lsr     w5, w5, #1              // num_rows = (height + 1) / 2

    cmp     w4, #12
    b.eq    .Lsad_ds_w12
    cmp     w4, #20
    b.eq    .Lsad_ds_w20
    cmp     w4, #16
    b.eq    .Lsad_ds_w16
    cmp     w4, #8
    b.eq    .Lsad_ds_w8

    // General width
    movi    v0.4s, #0
    mov     w10, #0
.Lsad_ds_gen_row:
    mov     x6, x0
    mov     x7, x2
    mov     w8, w4
.Lsad_ds_gen_16:
    cmp     w8, #16
    b.lt    .Lsad_ds_gen_8
    ldr     q1, [x6], #16
    ldr     q2, [x7], #16
    uabd    v1.16b, v1.16b, v2.16b
    uaddlp  v1.8h, v1.16b
    uadalp  v0.4s, v1.8h
    sub     w8, w8, #16
    b       .Lsad_ds_gen_16
.Lsad_ds_gen_8:
    cmp     w8, #8
    b.lt    .Lsad_ds_gen_4
    ldr     d1, [x6], #8
    ldr     d2, [x7], #8
    uabd    v1.16b, v1.16b, v2.16b
    uaddlp  v1.8h, v1.16b
    uadalp  v0.4s, v1.8h
    sub     w8, w8, #8
.Lsad_ds_gen_4:
    cbz     w8, .Lsad_ds_gen_next
.Lsad_ds_gen_1:
    ldrb    w11, [x6], #1
    ldrb    w12, [x7], #1
    subs    w11, w11, w12
    cneg    w11, w11, lt
    add     w10, w10, w11
    subs    w8, w8, #1
    b.ne    .Lsad_ds_gen_1
.Lsad_ds_gen_next:
    add     x0, x0, x1
    add     x2, x2, x3
    subs    w5, w5, #1
    b.ne    .Lsad_ds_gen_row
    addv    s0, v0.4s
    fmov    w0, s0
    add     w0, w0, w10
    ret

.Lsad_ds_w8:
    movi    v0.4s, #0
.Lsad_ds_w8_l:
    ldr     d1, [x0]
    ldr     d2, [x2]
    add     x0, x0, x1
    add     x2, x2, x3
    uabd    v1.8b, v1.8b, v2.8b
    uaddlp  v1.4h, v1.8b
    uadalp  v0.2s, v1.4h
    subs    w5, w5, #1
    b.ne    .Lsad_ds_w8_l
    addv    s0, v0.4s
    fmov    w0, s0
    ret

.Lsad_ds_w12:
    movi    v0.4s, #0
.Lsad_ds_w12_l:
    ldr     d1, [x0]
    ldr     s3, [x0, #8]
    ldr     d2, [x2]
    ldr     s4, [x2, #8]
    add     x0, x0, x1
    add     x2, x2, x3
    ins     v1.s[2], v3.s[0]
    ins     v2.s[2], v4.s[0]
    mov     w9, #0
    ins     v1.s[3], w9
    ins     v2.s[3], w9
    uabd    v1.16b, v1.16b, v2.16b
    uaddlp  v1.8h, v1.16b
    uadalp  v0.4s, v1.8h
    subs    w5, w5, #1
    b.ne    .Lsad_ds_w12_l
    addv    s0, v0.4s
    fmov    w0, s0
    ret

.Lsad_ds_w16:
    movi    v0.4s, #0
.Lsad_ds_w16_l:
    ldr     q1, [x0]
    ldr     q2, [x2]
    add     x0, x0, x1
    add     x2, x2, x3
    uabd    v1.16b, v1.16b, v2.16b
    uaddlp  v1.8h, v1.16b
    uadalp  v0.4s, v1.8h
    subs    w5, w5, #1
    b.ne    .Lsad_ds_w16_l
    addv    s0, v0.4s
    fmov    w0, s0
    ret

.Lsad_ds_w20:
    movi    v0.4s, #0
.Lsad_ds_w20_l:
    ldr     q1, [x0]
    ldr     s3, [x0, #16]
    ldr     q2, [x2]
    ldr     s4, [x2, #16]
    add     x0, x0, x1
    add     x2, x2, x3
    uabd    v1.16b, v1.16b, v2.16b
    uabd    v3.16b, v3.16b, v4.16b
    uaddlp  v1.8h, v1.16b
    uaddlp  v3.8h, v3.16b
    uadalp  v0.4s, v1.8h
    uadalp  v0.4s, v3.8h
    subs    w5, w5, #1
    b.ne    .Lsad_ds_w20_l
    addv    s0, v0.4s
    fmov    w0, s0
    ret

.Lsad_ds_zero:
    mov     w0, #0
    ret
    .size avm_sad_ds_lbd_neon, .-avm_sad_ds_lbd_neon


// ============================================================================
// void avm_refinemv_sad24_lbd_neon(
//     const uint8_t* ref0, const uint8_t* ref1, int stride,
//     int width, int height, uint32_t* sad)
//
// Computes all 24 RefineMV 5x5 (excluding (0,0)) downsampled-by-2-rows SADs
// by loading each row once and evaluating all 5 horizontal shifts in registers.
// ============================================================================
    .p2align 5
    .global avm_refinemv_sad24_lbd_neon
    .hidden avm_refinemv_sad24_lbd_neon
    .type avm_refinemv_sad24_lbd_neon, %function
avm_refinemv_sad24_lbd_neon:
    cmp     w4, #0
    b.le    .Lsad24_fallback
    cmp     w4, #128
    b.gt    .Lsad24_fallback
    cmp     w3, #12
    b.eq    .Lsad24_w12
    cmp     w3, #20
    b.eq    .Lsad24_w20

.Lsad24_fallback:
    b       avm_refinemv_sad24_lbd_c

// ---- width == 12 (each row loads 16 bytes of a and 16 bytes of b) ----
.Lsad24_w12:
    sxtw    x2, w2                  // stride
    lsl     x6, x2, #1              // 2 * stride
    add     w7, w4, #1
    lsr     w7, w7, #1              // num_rows = (height + 1) / 2

    // mask12 = {0xff x 12, 0x00 x 4}
    movi    v24.16b, #0xff
    ins     v24.s[3], wzr

    // Loop r = -2, -1, 0, 1, 2 (encoded as r_idx = 0..4; r==0 is r_idx==2)
    mov     w8, #0
.Lsad24_w12_rloop:
    mov     w9, #4
    sub     w9, w9, w8              // 2 - r = 4 - r_idx
    madd    x10, x8, x2, x0         // a = ref0 + (2 + r) * stride
    madd    x11, x9, x2, x1         // b = ref1 + (2 - r) * stride

    movi    v0.8h, #0               // c = -2
    movi    v1.8h, #0               // c = -1
    movi    v2.8h, #0               // c =  0
    movi    v3.8h, #0               // c = +1
    movi    v4.8h, #0               // c = +2

    mov     w12, w7                 // row counter
.Lsad24_w12_yloop:
    ldr     q16, [x10]              // a[0..15]
    ldr     q17, [x11]              // b[0..15]
    add     x10, x10, x6
    add     x11, x11, x6

    // k = 0: a[0..11] vs b[4..15]
    ext     v18.16b, v17.16b, v17.16b, #4
    uabd    v20.16b, v16.16b, v18.16b
    and     v20.16b, v20.16b, v24.16b
    uadalp  v0.8h, v20.16b

    // k = 1: a[1..12] vs b[3..14]
    ext     v19.16b, v16.16b, v16.16b, #1
    ext     v18.16b, v17.16b, v17.16b, #3
    uabd    v20.16b, v19.16b, v18.16b
    and     v20.16b, v20.16b, v24.16b
    uadalp  v1.8h, v20.16b

    // k = 2: a[2..13] vs b[2..13] (skip when r_idx == 2)
    cmp     w8, #2
    b.eq    .Lsad24_w12_skip_c0
    ext     v19.16b, v16.16b, v16.16b, #2
    ext     v18.16b, v17.16b, v17.16b, #2
    uabd    v20.16b, v19.16b, v18.16b
    and     v20.16b, v20.16b, v24.16b
    uadalp  v2.8h, v20.16b
.Lsad24_w12_skip_c0:

    // k = 3: a[3..14] vs b[1..12]
    ext     v19.16b, v16.16b, v16.16b, #3
    ext     v18.16b, v17.16b, v17.16b, #1
    uabd    v20.16b, v19.16b, v18.16b
    and     v20.16b, v20.16b, v24.16b
    uadalp  v3.8h, v20.16b

    // k = 4: a[4..15] vs b[0..11]
    ext     v19.16b, v16.16b, v16.16b, #4
    uabd    v20.16b, v19.16b, v17.16b
    and     v20.16b, v20.16b, v24.16b
    uadalp  v4.8h, v20.16b

    subs    w12, w12, #1
    b.ne    .Lsad24_w12_yloop

    uaddlv  s0, v0.8h
    uaddlv  s1, v1.8h
    uaddlv  s3, v3.8h
    uaddlv  s4, v4.8h
    str     s0, [x5], #4
    str     s1, [x5], #4
    cmp     w8, #2
    b.eq    .Lsad24_w12_skip_store_c0
    uaddlv  s2, v2.8h
    str     s2, [x5], #4
.Lsad24_w12_skip_store_c0:
    str     s3, [x5], #4
    str     s4, [x5], #4

    add     w8, w8, #1
    cmp     w8, #5
    b.lt    .Lsad24_w12_rloop
    ret

// ---- width == 20 (each row loads 24 bytes of a and 24 bytes of b) ----
.Lsad24_w20:
    sxtw    x2, w2                  // stride
    lsl     x6, x2, #1              // 2 * stride
    add     w7, w4, #1
    lsr     w7, w7, #1              // num_rows = (height + 1) / 2

    // mask4 = {0xff x 4, 0x00 x 12}
    movi    v24.16b, #0
    mov     w9, #-1
    ins     v24.s[0], w9

    mov     w8, #0
.Lsad24_w20_rloop:
    mov     w9, #4
    sub     w9, w9, w8
    madd    x10, x8, x2, x0
    madd    x11, x9, x2, x1

    movi    v0.8h, #0
    movi    v1.8h, #0
    movi    v2.8h, #0
    movi    v3.8h, #0
    movi    v4.8h, #0

    mov     w12, w7
.Lsad24_w20_yloop:
    ldr     q16, [x10]              // a[0..15]
    ldr     d17, [x10, #16]         // a[16..23]
    ldr     q18, [x11]              // b[0..15]
    ldr     d19, [x11, #16]         // b[16..23]
    add     x10, x10, x6
    add     x11, x11, x6

    // k = 0: a[0..19] vs b[4..23]
    ext     v20.16b, v18.16b, v19.16b, #4
    uabd    v22.16b, v16.16b, v20.16b
    uadalp  v0.8h, v22.16b
    ext     v21.8b, v19.8b, v19.8b, #4
    uabd    v22.8b, v17.8b, v21.8b
    and     v22.16b, v22.16b, v24.16b
    uadalp  v0.8h, v22.16b

    // k = 1: a[1..20] vs b[3..22]
    ext     v20.16b, v16.16b, v17.16b, #1
    ext     v21.16b, v18.16b, v19.16b, #3
    uabd    v22.16b, v20.16b, v21.16b
    uadalp  v1.8h, v22.16b
    ext     v20.8b, v17.8b, v17.8b, #1
    ext     v21.8b, v19.8b, v19.8b, #3
    uabd    v22.8b, v20.8b, v21.8b
    and     v22.16b, v22.16b, v24.16b
    uadalp  v1.8h, v22.16b

    // k = 2: a[2..21] vs b[2..21]
    cmp     w8, #2
    b.eq    .Lsad24_w20_skip_c0
    ext     v20.16b, v16.16b, v17.16b, #2
    ext     v21.16b, v18.16b, v19.16b, #2
    uabd    v22.16b, v20.16b, v21.16b
    uadalp  v2.8h, v22.16b
    ext     v20.8b, v17.8b, v17.8b, #2
    ext     v21.8b, v19.8b, v19.8b, #2
    uabd    v22.8b, v20.8b, v21.8b
    and     v22.16b, v22.16b, v24.16b
    uadalp  v2.8h, v22.16b
.Lsad24_w20_skip_c0:

    // k = 3: a[3..22] vs b[1..20]
    ext     v20.16b, v16.16b, v17.16b, #3
    ext     v21.16b, v18.16b, v19.16b, #1
    uabd    v22.16b, v20.16b, v21.16b
    uadalp  v3.8h, v22.16b
    ext     v20.8b, v17.8b, v17.8b, #3
    ext     v21.8b, v19.8b, v19.8b, #1
    uabd    v22.8b, v20.8b, v21.8b
    and     v22.16b, v22.16b, v24.16b
    uadalp  v3.8h, v22.16b

    // k = 4: a[4..23] vs b[0..19]
    ext     v20.16b, v16.16b, v17.16b, #4
    uabd    v22.16b, v20.16b, v18.16b
    uadalp  v4.8h, v22.16b
    ext     v20.8b, v17.8b, v17.8b, #4
    uabd    v22.8b, v20.8b, v19.8b
    and     v22.16b, v22.16b, v24.16b
    uadalp  v4.8h, v22.16b

    subs    w12, w12, #1
    b.ne    .Lsad24_w20_yloop

    uaddlv  s0, v0.8h
    uaddlv  s1, v1.8h
    uaddlv  s3, v3.8h
    uaddlv  s4, v4.8h
    str     s0, [x5], #4
    str     s1, [x5], #4
    cmp     w8, #2
    b.eq    .Lsad24_w20_skip_store_c0
    uaddlv  s2, v2.8h
    str     s2, [x5], #4
.Lsad24_w20_skip_store_c0:
    str     s3, [x5], #4
    str     s4, [x5], #4

    add     w8, w8, #1
    cmp     w8, #5
    b.lt    .Lsad24_w20_rloop
    ret
    .size avm_refinemv_sad24_lbd_neon, .-avm_refinemv_sad24_lbd_neon


// ============================================================================
// void refinemv_pad_mc_border_lbd_neon(
//     const uint8_t* src, int src_stride, uint8_t* dst, int dst_stride,
//     int x0, int y0, int b_w, int b_h, const ReferenceArea* ref_area)
//
// Zero-call-overhead AArch64 implementation of refinemv_pad_mc_border_lbd_c.
// Uses branchless overlapping NEON head+tail loads/stores for ANY width
// (including subpel-extended widths 11, 15, 23, 39, 71) on the interior path
// and fast overlapping vector fill/copy on border paths. Leaf function.
// ============================================================================
    .p2align 5
    .global refinemv_pad_mc_border_lbd_neon
    .hidden refinemv_pad_mc_border_lbd_neon
    .type refinemv_pad_mc_border_lbd_neon, %function
refinemv_pad_mc_border_lbd_neon:
    cmp     w7, #0
    b.le    .Lpad_ret
    cmp     w6, #0
    b.le    .Lpad_ret

    ldr     x8, [sp]                // ref_area
    // PadBlock at offset 0: { int x0, x1, y0, y1 }
    ldp     w9,  w10, [x8, #0]      // w9 = ref_x0, w10 = ref_x1
    ldp     w11, w12, [x8, #8]      // w11 = ref_y0, w12 = ref_y1
    sxtw    x1, w1                  // src_stride
    sxtw    x3, w3                  // dst_stride

    // Fast path: strictly inside ref_area (left==0 && right==0 && no Y clamp).
    // Note: in this case src already points to ref_row + x0 for row y0!
    cmp     w4, w9
    b.lt    .Lpad_general
    add     w13, w4, w6
    cmp     w13, w10
    b.gt    .Lpad_general
    cmp     w5, w11
    b.lt    .Lpad_general
    add     w13, w5, w7
    cmp     w13, w12
    b.gt    .Lpad_general

    // Dispatch by b_w using overlapping head+tail vector loads/stores (0 scalar tails!)
    cmp     w6, #16
    b.lt    .Lpad_fast_lt16
    cmp     w6, #32
    b.gt    .Lpad_fast_gt32

    // ---- b_w in [16..32] (covers 16, 20, 23, 24, 32): 2 loads + 2 stores/row ----
    sub     w8, w6, #16             // tail offset (0..16), zero-extended to x8
    lsr     w9, w7, #1              // pairs of rows
    cbz     w9, .Lpad_f16_odd
.Lpad_f16_2:
    ldr     q0, [x0]
    ldr     q1, [x0, x8]
    add     x0, x0, x1
    ldr     q2, [x0]
    ldr     q3, [x0, x8]
    add     x0, x0, x1
    str     q0, [x2]
    str     q1, [x2, x8]
    add     x2, x2, x3
    str     q2, [x2]
    str     q3, [x2, x8]
    add     x2, x2, x3
    subs    w9, w9, #1
    b.ne    .Lpad_f16_2
.Lpad_f16_odd:
    tbz     w7, #0, .Lpad_ret
    ldr     q0, [x0]
    ldr     q1, [x0, x8]
    str     q0, [x2]
    str     q1, [x2, x8]
    ret

.Lpad_fast_gt32:
    sub     w8, w6, #16             // tail offset
    cmp     w6, #48
    b.gt    .Lpad_fast_gt48

    // ---- b_w in [33..48] (covers 39): 3 loads + 3 stores/row ----
.Lpad_f33:
    ldp     q0, q1, [x0]
    ldr     q2, [x0, x8]
    add     x0, x0, x1
    stp     q0, q1, [x2]
    str     q2, [x2, x8]
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_f33
    ret

.Lpad_fast_gt48:
    cmp     w6, #64
    b.gt    .Lpad_fast_gt64

    // ---- b_w in [49..64] (covers 64): 4 loads + 4 stores/row ----
.Lpad_f49:
    ldp     q0, q1, [x0]
    ldr     q2, [x0, #32]
    ldr     q3, [x0, x8]
    add     x0, x0, x1
    stp     q0, q1, [x2]
    str     q2, [x2, #32]
    str     q3, [x2, x8]
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_f49
    ret

.Lpad_fast_gt64:
    cmp     w6, #80
    b.gt    .Lpad_fast_wide

    // ---- b_w in [65..80] (covers 71): 5 loads + 5 stores/row ----
.Lpad_f65:
    ldp     q0, q1, [x0]
    ldp     q2, q3, [x0, #32]
    ldr     q4, [x0, x8]
    add     x0, x0, x1
    stp     q0, q1, [x2]
    stp     q2, q3, [x2, #32]
    str     q4, [x2, x8]
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_f65
    ret

    // ---- b_w > 80 (e.g. 135): 32-byte chunks + overlapping 16B tail ----
.Lpad_fast_wide:
    and     w9, w8, #~31            // bytes covered by 32B loop
    sub     w11, w8, w9             // remaining before tail (0..31)
.Lpad_fw_row:
    mov     x10, x0
    mov     x12, x2
    mov     w13, w9
1:
    ldp     q0, q1, [x10], #32
    stp     q0, q1, [x12], #32
    subs    w13, w13, #32
    b.ne    1b
    // Remaining [x10 .. x0 + b_w - 1] has length 16..47
    ldr     q0, [x10]
    str     q0, [x12]
    cmp     w11, #16
    b.le    2f
    ldr     q1, [x10, #16]
    str     q1, [x12, #16]
2:
    ldr     q2, [x0, x8]
    str     q2, [x2, x8]
    add     x0, x0, x1
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_fw_row
    ret

.Lpad_fast_lt16:
    cmp     w6, #8
    b.lt    .Lpad_fast_lt8

    // ---- b_w in [8..15] (covers 8, 11, 12, 15): 2 x 8B overlapping loads/stores ----
    sub     w8, w6, #8
    lsr     w9, w7, #1
    cbz     w9, .Lpad_f8_odd
.Lpad_f8_2:
    ldr     d0, [x0]
    ldr     d1, [x0, x8]
    add     x0, x0, x1
    ldr     d2, [x0]
    ldr     d3, [x0, x8]
    add     x0, x0, x1
    str     d0, [x2]
    str     d1, [x2, x8]
    add     x2, x2, x3
    str     d2, [x2]
    str     d3, [x2, x8]
    add     x2, x2, x3
    subs    w9, w9, #1
    b.ne    .Lpad_f8_2
.Lpad_f8_odd:
    tbz     w7, #0, .Lpad_ret
    ldr     d0, [x0]
    ldr     d1, [x0, x8]
    str     d0, [x2]
    str     d1, [x2, x8]
    ret

.Lpad_fast_lt8:
    cmp     w6, #4
    b.lt    .Lpad_fast_lt4
    sub     w8, w6, #4
.Lpad_f4:
    ldr     s0, [x0]
    ldr     s1, [x0, x8]
    add     x0, x0, x1
    str     s0, [x2]
    str     s1, [x2, x8]
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_f4
    ret

.Lpad_fast_lt4:
    mov     x16, x0
    mov     x17, x2
    mov     w8, w6
1:
    ldrb    w9, [x16], #1
    strb    w9, [x17], #1
    subs    w8, w8, #1
    b.ne    1b
    add     x0, x0, x1
    add     x2, x2, x3
    subs    w7, w7, #1
    b.ne    .Lpad_fast_lt4
.Lpad_ret:
    ret

// ---- General path (touches at least one of top/bottom/left/right ref_area borders) ----
.Lpad_general:
    sxtw    x13, w4                 // x0_64
    sxtw    x14, w5                 // y0_64

    // base_row = src - x0 - y0 * src_stride
    sub     x0, x0, x13
    msub    x0, x14, x1, x0

    // Initial clamped ref_row for y0
    cmp     w5, w12
    b.ge    .Lpad_y_bot
    cmp     w5, w11
    b.ge    .Lpad_y_mid
    sxtw    x15, w11                // ref_y0
    b       .Lpad_y_set
.Lpad_y_bot:
    sub     w15, w12, #1            // ref_y1 - 1
    sxtw    x15, w15
    b       .Lpad_y_set
.Lpad_y_mid:
    mov     x15, x14                // y0
.Lpad_y_set:
    madd    x0, x15, x1, x0         // ref_row

    // left = clamp(ref_x0 - x0, 0, b_w)
    subs    w14, w9, w4
    csel    w14, wzr, w14, lt
    cmp     w14, w6
    csel    w14, w6, w14, gt

    // right = clamp(x0 + b_w - ref_x1, 0, b_w)
    add     w15, w4, w6
    subs    w15, w15, w10
    csel    w15, wzr, w15, lt
    cmp     w15, w6
    csel    w15, w6, w15, gt

    // copy = b_w - left - right
    sub     w6, w6, w14
    sub     w6, w6, w15
    sxtw    x9, w9                  // ref_x0_64
    sub     w10, w10, #1
    sxtw    x10, w10                // (ref_x1 - 1)_64
    add     x13, x13, w14, sxtw     // x0 + left (offset from ref_row for copy)

.Lpad_brd_row:
    mov     x17, x2                 // cur_dst

    // ---- Left fill: w14 bytes of ref_row[ref_x0] (overlapping vector stores) ----
    cbz     w14, .Lpad_brd_copy
    ldrb    w4, [x0, x9]
    dup     v0.16b, w4
    cmp     w14, #16
    b.lt    .Lpad_lf_lt16
    mov     x16, #0
    sub     w8, w14, #16
1:
    str     q0, [x17, x16]
    add     x16, x16, #16
    cmp     w16, w8
    b.lt    1b
    str     q0, [x17, x8]
    add     x17, x17, w14, uxtw
    b       .Lpad_brd_copy
.Lpad_lf_lt16:
    cmp     w14, #8
    b.lt    .Lpad_lf_lt8
    sub     w8, w14, #8
    str     d0, [x17]
    str     d0, [x17, x8]
    add     x17, x17, w14, uxtw
    b       .Lpad_brd_copy
.Lpad_lf_lt8:
    cmp     w14, #4
    b.lt    .Lpad_lf_lt4
    sub     w8, w14, #4
    str     s0, [x17]
    str     s0, [x17, x8]
    add     x17, x17, w14, uxtw
    b       .Lpad_brd_copy
.Lpad_lf_lt4:
    mov     w8, w14
2:
    strb    w4, [x17], #1
    subs    w8, w8, #1
    b.ne    2b

    // ---- Middle copy: w6 bytes from ref_row + x0 + left (overlapping vector copies) ----
.Lpad_brd_copy:
    cbz     w6, .Lpad_brd_right
    add     x16, x0, x13
    cmp     w6, #16
    b.lt    .Lpad_cp_lt16
    sub     w8, w6, #16
    mov     x4, #0
1:
    ldr     q0, [x16, x4]
    str     q0, [x17, x4]
    add     x4, x4, #16
    cmp     w4, w8
    b.lt    1b
    ldr     q0, [x16, x8]
    str     q0, [x17, x8]
    add     x17, x17, w6, uxtw
    b       .Lpad_brd_right
.Lpad_cp_lt16:
    cmp     w6, #8
    b.lt    .Lpad_cp_lt8
    sub     w8, w6, #8
    ldr     d0, [x16]
    ldr     d1, [x16, x8]
    str     d0, [x17]
    str     d1, [x17, x8]
    add     x17, x17, w6, uxtw
    b       .Lpad_brd_right
.Lpad_cp_lt8:
    cmp     w6, #4
    b.lt    .Lpad_cp_lt4
    sub     w8, w6, #4
    ldr     s0, [x16]
    ldr     s1, [x16, x8]
    str     s0, [x17]
    str     s1, [x17, x8]
    add     x17, x17, w6, uxtw
    b       .Lpad_brd_right
.Lpad_cp_lt4:
    mov     w8, w6
2:
    ldrb    w4, [x16], #1
    strb    w4, [x17], #1
    subs    w8, w8, #1
    b.ne    2b

    // ---- Right fill: w15 bytes of ref_row[ref_x1 - 1] ----
.Lpad_brd_right:
    cbz     w15, .Lpad_brd_next
    ldrb    w4, [x0, x10]
    dup     v0.16b, w4
    cmp     w15, #16
    b.lt    .Lpad_rf_lt16
    mov     x16, #0
    sub     w8, w15, #16
1:
    str     q0, [x17, x16]
    add     x16, x16, #16
    cmp     w16, w8
    b.lt    1b
    str     q0, [x17, x8]
    b       .Lpad_brd_next
.Lpad_rf_lt16:
    cmp     w15, #8
    b.lt    .Lpad_rf_lt8
    sub     w8, w15, #8
    str     d0, [x17]
    str     d0, [x17, x8]
    b       .Lpad_brd_next
.Lpad_rf_lt8:
    cmp     w15, #4
    b.lt    .Lpad_rf_lt4
    sub     w8, w15, #4
    str     s0, [x17]
    str     s0, [x17, x8]
    b       .Lpad_brd_next
.Lpad_rf_lt4:
    mov     w8, w15
2:
    strb    w4, [x17], #1
    subs    w8, w8, #1
    b.ne    2b

.Lpad_brd_next:
    add     x2, x2, x3
    add     w5, w5, #1
    cmp     w5, w11
    b.le    1f
    cmp     w5, w12
    b.ge    1f
    add     x0, x0, x1
1:
    subs    w7, w7, #1
    b.ne    .Lpad_brd_row
    ret
    .size refinemv_pad_mc_border_lbd_neon, .-refinemv_pad_mc_border_lbd_neon


// ============================================================================
// void av2_copy_pred_array_lbd_neon(
//     const uint8_t* src1, const uint8_t* src2, int src_stride,
//     int16_t* dst1, int16_t* dst2, int bw, int bh,
//     int d0, int d1, int centered)
//
// Computes dst1[i*bw+j] = clamp(round_if_centered(d0*src1 - d1*src2), -1023, 1023)
// and (if dst2 != NULL) dst2[i*bw+j] = src1 - src2.
// ============================================================================
    .p2align 5
    .global av2_copy_pred_array_lbd_neon
    .hidden av2_copy_pred_array_lbd_neon
    .type av2_copy_pred_array_lbd_neon, %function
av2_copy_pred_array_lbd_neon:
    cmp     w6, #0
    b.le    .Lcp_ret
    cmp     w5, #0
    b.le    .Lcp_ret

    ldr     w8, [sp, #0]            // d1
    ldr     w9, [sp, #8]            // centered
    sxtw    x2, w2                  // src_stride

    dup     v24.4s, w7              // d0
    dup     v25.4s, w8              // d1
    mov     w10, #1023
    dup     v26.4s, w10             // +OPFL_PRED_MAX
    neg     w11, w10
    dup     v27.4s, w11             // -OPFL_PRED_MAX
    movi    v28.4s, #1              // +1 for ROUND_POWER_OF_TWO_SIGNED(..., 1)

.Lcp_row:
    mov     x12, x0                 // p1 = src1
    mov     x13, x1                 // p2 = src2
    mov     w14, w5                 // rem_w = bw

.Lcp_w8:
    cmp     w14, #8
    b.lt    .Lcp_w4

    ldr     d0, [x12], #8
    ldr     d1, [x13], #8
    uxtl    v0.8h, v0.8b
    uxtl    v1.8h, v1.8b
    uxtl    v2.4s, v0.4h
    uxtl2   v3.4s, v0.8h
    uxtl    v4.4s, v1.4h
    uxtl2   v5.4s, v1.8h
    mul     v2.4s, v2.4s, v24.4s
    mul     v3.4s, v3.4s, v24.4s
    mls     v2.4s, v4.4s, v25.4s
    mls     v3.4s, v5.4s, v25.4s
    cbz     w9, 1f
    // ROUND_POWER_OF_TWO_SIGNED(x, 1) == (x + 1 + (x < 0 ? -1 : 0)) >> 1
    cmlt    v6.4s, v2.4s, #0
    cmlt    v7.4s, v3.4s, #0
    add     v2.4s, v2.4s, v28.4s
    add     v3.4s, v3.4s, v28.4s
    add     v2.4s, v2.4s, v6.4s
    add     v3.4s, v3.4s, v7.4s
    sshr    v2.4s, v2.4s, #1
    sshr    v3.4s, v3.4s, #1
1:
    smax    v2.4s, v2.4s, v27.4s
    smax    v3.4s, v3.4s, v27.4s
    smin    v2.4s, v2.4s, v26.4s
    smin    v3.4s, v3.4s, v26.4s
    xtn     v2.4h, v2.4s
    xtn2    v2.8h, v3.4s
    str     q2, [x3], #16

    cbz     x4, 2f
    sub     v0.8h, v0.8h, v1.8h
    str     q0, [x4], #16
2:
    sub     w14, w14, #8
    b       .Lcp_w8

.Lcp_w4:
    cmp     w14, #4
    b.lt    .Lcp_w1

    ldr     s0, [x12], #4
    ldr     s1, [x13], #4
    uxtl    v0.8h, v0.8b
    uxtl    v1.8h, v1.8b
    uxtl    v2.4s, v0.4h
    uxtl    v4.4s, v1.4h
    mul     v2.4s, v2.4s, v24.4s
    mls     v2.4s, v4.4s, v25.4s
    cbz     w9, 1f
    cmlt    v6.4s, v2.4s, #0
    add     v2.4s, v2.4s, v28.4s
    add     v2.4s, v2.4s, v6.4s
    sshr    v2.4s, v2.4s, #1
1:
    smax    v2.4s, v2.4s, v27.4s
    smin    v2.4s, v2.4s, v26.4s
    xtn     v2.4h, v2.4s
    str     d2, [x3], #8

    cbz     x4, 2f
    sub     v0.4h, v0.4h, v1.4h
    str     d0, [x4], #8
2:
    sub     w14, w14, #4

.Lcp_w1:
    cbz     w14, .Lcp_next
1:
    ldrb    w15, [x12], #1
    ldrb    w16, [x13], #1
    mul     w17, w15, w7
    msub    w17, w16, w8, w17
    cbz     w9, 2f
    cmp     w17, #0
    csetm   w10, lt                 // -1 if < 0 else 0
    add     w17, w17, #1
    add     w17, w17, w10
    asr     w17, w17, #1
2:
    cmp     w17, w11
    csel    w17, w11, w17, lt
    mov     w10, #1023
    cmp     w17, w10
    csel    w17, w10, w17, gt
    strh    w17, [x3], #2
    cbz     x4, 3f
    sub     w15, w15, w16
    strh    w15, [x4], #2
3:
    subs    w14, w14, #1
    b.ne    1b

.Lcp_next:
    add     x0, x0, x2
    add     x1, x1, x2
    subs    w6, w6, #1
    b.ne    .Lcp_row

.Lcp_ret:
    ret
    .size av2_copy_pred_array_lbd_neon, .-av2_copy_pred_array_lbd_neon

    .section .note.GNU-stack,"",%progbits
