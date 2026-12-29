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
// void resample_output_lbd_neon(
//     uint8_t* dst, int dst_stride, const uint8_t* above_row,
//     const uint8_t* left_col, uint16_t* ml_output,
//     int bw_log2, int bh_log2, int transpose)
//
// Full AArch64 NEON implementation of Intra DIP 8x8 -> (2^bw_log2 x 2^bh_log2)
// bilinear resampling. Uses in-register 8x8 transpose, st4/zip horizontal
// upsampling, and row-major 16-wide vertical interpolation.
// 100% bit-exact with resample_output_lbd_c for all bw, bh in {4,8,16,32,64}.
// ============================================================================
    .p2align 5
    .global resample_output_lbd_neon
    .hidden resample_output_lbd_neon
    .type resample_output_lbd_neon, %function
resample_output_lbd_neon:
    // Stack: 64 bytes for 8x8 narrowed/transposed base grid + callee-saved regs
    stp     x29, x30, [sp, #-112]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    // [sp, #48 .. #111] = 64-byte base[8][8] scratch

    sxtw    x1, w1                  // dst_stride

    // ---- Step 1: Load 8x8 uint16_t ml_output -> 8 rows x 8 uint8_t in v0..v7 ----
    ldp     q16, q17, [x4, #0]
    ldp     q18, q19, [x4, #32]
    ldp     q20, q21, [x4, #64]
    ldp     q22, q23, [x4, #96]
    xtn     v0.8b, v16.8h
    xtn     v1.8b, v17.8h
    xtn     v2.8b, v18.8h
    xtn     v3.8b, v19.8h
    xtn     v4.8b, v20.8h
    xtn     v5.8b, v21.8h
    xtn     v6.8b, v22.8h
    xtn     v7.8b, v23.8h

    // Optional 8x8 byte transpose in registers
    cbz     w7, .Ldip_store_base
    trn1    v16.8b, v0.8b, v1.8b
    trn2    v17.8b, v0.8b, v1.8b
    trn1    v18.8b, v2.8b, v3.8b
    trn2    v19.8b, v2.8b, v3.8b
    trn1    v20.8b, v4.8b, v5.8b
    trn2    v21.8b, v4.8b, v5.8b
    trn1    v22.8b, v6.8b, v7.8b
    trn2    v23.8b, v6.8b, v7.8b

    trn1    v0.4h, v16.4h, v18.4h
    trn2    v2.4h, v16.4h, v18.4h
    trn1    v1.4h, v17.4h, v19.4h
    trn2    v3.4h, v17.4h, v19.4h
    trn1    v4.4h, v20.4h, v22.4h
    trn2    v6.4h, v20.4h, v22.4h
    trn1    v5.4h, v21.4h, v23.4h
    trn2    v7.4h, v21.4h, v23.4h

    trn1    v16.2s, v0.2s, v4.2s
    trn2    v20.2s, v0.2s, v4.2s
    trn1    v17.2s, v1.2s, v5.2s
    trn2    v21.2s, v1.2s, v5.2s
    trn1    v18.2s, v2.2s, v6.2s
    trn2    v22.2s, v2.2s, v6.2s
    trn1    v19.2s, v3.2s, v7.2s
    trn2    v23.2s, v3.2s, v7.2s

    mov     v0.8b, v16.8b
    mov     v1.8b, v17.8b
    mov     v2.8b, v18.8b
    mov     v3.8b, v19.8b
    mov     v4.8b, v20.8b
    mov     v5.8b, v21.8b
    mov     v6.8b, v22.8b
    mov     v7.8b, v23.8b

.Ldip_store_base:
    add     x8, sp, #48
    stp     d0, d1, [x8, #0]
    stp     d2, d3, [x8, #16]
    stp     d4, d5, [x8, #32]
    stp     d6, d7, [x8, #48]

    // Derive upx_log2, upy_log2, downx, downy, ny, my, bw
    // bw_log2 in w5 (2..6), bh_log2 in w6 (2..6)
    subs    w9, w5, #3              // upx_log2 = max(0, bw_log2 - 3)
    csel    w9, wzr, w9, lt
    subs    w10, w6, #3             // upy_log2 = max(0, bh_log2 - 3)
    csel    w10, wzr, w10, lt
    mov     w11, #1
    lsl     w19, w11, w5            // bw = 1 << bw_log2
    lsl     w20, w11, w10           // my = 1 << upy_log2 (1, 2, 4, 8)
    // ny = bh_log2 == 2 ? 4 : 8; base_row_step = bh_log2 == 2 ? 16 : 8 bytes
    cmp     w6, #2
    mov     w21, #8
    mov     w12, #4
    csel    w21, w12, w21, eq       // ny (4 or 8)
    mov     x22, #8
    mov     x12, #16
    csel    x22, x12, x22, eq       // base_row_step (16 if bh==4 else 8)

    // ---- Step 2: Populate anchor rows + Horizontal interpolation ----
    // Anchor row i sits at y = i * my + (my - 1).
    sub     w12, w20, #1            // y = my - 1
    sxtw    x13, w12
    madd    x13, x13, x1, x0        // dst_row = dst + y * dst_stride
    mul     x14, x20, x1            // my * dst_stride
    mov     w15, w21                // row counter = ny
    mov     x16, x8                 // base_ptr = &base[0][0]

    cmp     w5, #2
    b.eq    .Ldip_h_w4
    cmp     w5, #3
    b.eq    .Ldip_h_w8
    cmp     w5, #4
    b.eq    .Ldip_h_w16
    cmp     w5, #5
    b.eq    .Ldip_h_w32
    b       .Ldip_h_w64

// bw == 4: pick even columns (0, 2, 4, 6) from base row
.Ldip_h_w4:
    ldr     d0, [x16]
    uzp1    v0.8b, v0.8b, v0.8b
    str     s0, [x13]
    add     x16, x16, x22
    add     x13, x13, x14
    subs    w15, w15, #1
    b.ne    .Ldip_h_w4
    b       .Ldip_vert

// bw == 8: direct 8-byte store
.Ldip_h_w8:
    ldr     d0, [x16]
    str     d0, [x13]
    add     x16, x16, x22
    add     x13, x13, x14
    subs    w15, w15, #1
    b.ne    .Ldip_h_w8
    b       .Ldip_vert

// bw == 16 (mx == 2): uhadd(p0, p1) interleaved with p1 -> 16 bytes
.Ldip_h_w16:
    ldr     d1, [x16]               // p1 = base[0..7]
    ldrb    w17, [x3, x12]          // left_col[y]
    dup     v0.8b, w17
    ext     v0.8b, v0.8b, v1.8b, #7 // p0 = {left, base[0..6]}
    uhadd   v2.8b, v0.8b, v1.8b     // (p0 + p1) >> 1
    zip1    v3.8b, v2.8b, v1.8b
    zip2    v4.8b, v2.8b, v1.8b
    stp     d3, d4, [x13]
    add     x16, x16, x22
    add     x13, x13, x14
    add     w12, w12, w20
    subs    w15, w15, #1
    b.ne    .Ldip_h_w16
    b       .Ldip_vert

// bw == 32 (mx == 4): st4 interleaves {c1, c2, c3, p1} -> 32 bytes in 1 store!
.Ldip_h_w32:
    movi    v24.8b, #3
.Ldip_h_w32_l:
    ldr     d3, [x16]               // p1 = base[0..7]
    ldrb    w17, [x3, x12]          // left_col[y]
    dup     v16.8b, w17
    ext     v16.8b, v16.8b, v3.8b, #7   // p0 = {left, base[0..6]}
    // c1 = (3*p0 + p1) >> 2, c2 = (p0 + p1) >> 1, c3 = (p0 + 3*p1) >> 2
    umull   v17.8h, v16.8b, v24.8b  // 3*p0
    uaddw   v17.8h, v17.8h, v3.8b   // 3*p0 + p1
    shrn    v0.8b, v17.8h, #2       // c1
    uhadd   v1.8b, v16.8b, v3.8b    // c2
    umull   v18.8h, v3.8b, v24.8b   // 3*p1
    uaddw   v18.8h, v18.8h, v16.8b  // p0 + 3*p1
    shrn    v2.8b, v18.8h, #2       // c3
    st4     {v0.8b, v1.8b, v2.8b, v3.8b}, [x13]
    add     x16, x16, x22
    add     x13, x13, x14
    add     w12, w12, w20
    subs    w15, w15, #1
    b.ne    .Ldip_h_w32_l
    b       .Ldip_vert

// bw == 64 (mx == 8): compute c1..c8, transpose 8x8 -> 64 contiguous bytes
.Ldip_h_w64:
    movi    v24.8b, #7
    movi    v25.8b, #6
    movi    v26.8b, #5
    movi    v27.8b, #3
    movi    v28.8b, #2
.Ldip_h_w64_l:
    ldr     d7, [x16]               // c8 = p1 = base[0..7]
    ldrb    w17, [x3, x12]
    dup     v16.8b, w17
    ext     v16.8b, v16.8b, v7.8b, #7   // p0 = {left, base[0..6]}

    // c1 = (7*p0 + 1*p1) >> 3
    umull   v17.8h, v16.8b, v24.8b
    uaddw   v17.8h, v17.8h, v7.8b
    shrn    v0.8b, v17.8h, #3
    // c2 = (6*p0 + 2*p1) >> 3 = (3*p0 + p1) >> 2
    umull   v17.8h, v16.8b, v27.8b
    uaddw   v17.8h, v17.8h, v7.8b
    shrn    v1.8b, v17.8h, #2
    // c3 = (5*p0 + 3*p1) >> 3
    umull   v17.8h, v16.8b, v26.8b
    umlal   v17.8h, v7.8b, v27.8b
    shrn    v2.8b, v17.8h, #3
    // c4 = (4*p0 + 4*p1) >> 3 = uhadd(p0, p1)
    uhadd   v3.8b, v16.8b, v7.8b
    // c5 = (3*p0 + 5*p1) >> 3
    umull   v17.8h, v16.8b, v27.8b
    umlal   v17.8h, v7.8b, v26.8b
    shrn    v4.8b, v17.8h, #3
    // c6 = (2*p0 + 6*p1) >> 3 = (p0 + 3*p1) >> 2
    umull   v17.8h, v7.8b, v27.8b
    uaddw   v17.8h, v17.8h, v16.8b
    shrn    v5.8b, v17.8h, #2
    // c7 = (1*p0 + 7*p1) >> 3
    umull   v17.8h, v7.8b, v24.8b
    uaddw   v17.8h, v17.8h, v16.8b
    shrn    v6.8b, v17.8h, #3

    // 8x8 byte transpose v0..v7 -> 8 contiguous 8-byte chunks of the 64-byte row
    trn1    v16.8b, v0.8b, v1.8b
    trn2    v17.8b, v0.8b, v1.8b
    trn1    v18.8b, v2.8b, v3.8b
    trn2    v19.8b, v2.8b, v3.8b
    trn1    v20.8b, v4.8b, v5.8b
    trn2    v21.8b, v4.8b, v5.8b
    trn1    v22.8b, v6.8b, v7.8b
    trn2    v23.8b, v6.8b, v7.8b

    trn1    v0.4h, v16.4h, v18.4h
    trn2    v2.4h, v16.4h, v18.4h
    trn1    v1.4h, v17.4h, v19.4h
    trn2    v3.4h, v17.4h, v19.4h
    trn1    v4.4h, v20.4h, v22.4h
    trn2    v6.4h, v20.4h, v22.4h
    trn1    v5.4h, v21.4h, v23.4h
    trn2    v7.4h, v21.4h, v23.4h

    trn1    v16.2s, v0.2s, v4.2s
    trn2    v20.2s, v0.2s, v4.2s
    trn1    v17.2s, v1.2s, v5.2s
    trn2    v21.2s, v1.2s, v5.2s
    trn1    v18.2s, v2.2s, v6.2s
    trn2    v22.2s, v2.2s, v6.2s
    trn1    v19.2s, v3.2s, v7.2s
    trn2    v23.2s, v3.2s, v7.2s

    stp     d16, d17, [x13, #0]
    stp     d18, d19, [x13, #16]
    stp     d20, d21, [x13, #32]
    stp     d22, d23, [x13, #48]

    add     x16, x16, x22
    add     x13, x13, x14
    add     w12, w12, w20
    subs    w15, w15, #1
    b.ne    .Ldip_h_w64_l

// ---- Step 3: Row-major Vertical interpolation (my in {1, 2, 4, 8}) ----
.Ldip_vert:
    cmp     w20, #1
    b.eq    .Ldip_done
    cmp     w20, #2
    b.eq    .Ldip_v_my2
    cmp     w20, #4
    b.eq    .Ldip_v_my4
    b       .Ldip_v_my8

// my == 2 (bh == 16): row y+0 = uhadd(above/prev_anchor, anchor)
.Ldip_v_my2:
    mov     x8, x2                  // prev_row = above_row
    mov     x9, x0                  // out_row0 = dst + 0
    mov     w10, #8                 // 8 bands (ny == 8 when bh >= 16)
.Ldip_v2_band:
    add     x11, x9, x1             // anchor_row = out_row0 + stride
    mov     x12, x8
    mov     x13, x11
    mov     x14, x9
    mov     w15, w19                // bw
    cmp     w15, #16
    b.lt    .Ldip_v2_small
1:
    ldr     q0, [x12], #16
    ldr     q1, [x13], #16
    uhadd   v2.16b, v0.16b, v1.16b
    str     q2, [x14], #16
    subs    w15, w15, #16
    b.ne    1b
    b       .Ldip_v2_next
.Ldip_v2_small:
    cmp     w15, #8
    b.lt    2f
    ldr     d0, [x12]
    ldr     d1, [x13]
    uhadd   v2.8b, v0.8b, v1.8b
    str     d2, [x14]
    b       .Ldip_v2_next
2:
    ldr     s0, [x12]
    ldr     s1, [x13]
    uhadd   v2.8b, v0.8b, v1.8b
    str     s2, [x14]
.Ldip_v2_next:
    mov     x8, x11                 // next prev_row = this anchor_row
    add     x9, x11, x1             // next out_row0 = anchor_row + stride
    subs    w10, w10, #1
    b.ne    .Ldip_v2_band
    b       .Ldip_done

// my == 4 (bh == 32): rows y+0, y+1, y+2 interpolated between prev_row and y+3
.Ldip_v_my4:
    movi    v24.16b, #3
    mov     x8, x2                  // prev_row = above_row
    mov     x9, x0                  // r0 = dst
    mov     w10, #8
.Ldip_v4_band:
    add     x11, x9, x1             // r1
    add     x12, x11, x1            // r2
    add     x13, x12, x1            // r3 (anchor)
    mov     x14, #0                 // col offset
    cmp     w19, #16
    b.lt    .Ldip_v4_small
1:
    ldr     q0, [x8, x14]           // p0
    ldr     q1, [x13, x14]          // p1
    // r0 = (3*p0 + p1) >> 2
    umull   v2.8h, v0.8b, v24.8b
    umull2  v3.8h, v0.16b, v24.16b
    uaddw   v2.8h, v2.8h, v1.8b
    uaddw2  v3.8h, v3.8h, v1.16b
    shrn    v4.8b, v2.8h, #2
    shrn2   v4.16b, v3.8h, #2
    str     q4, [x9, x14]
    // r1 = uhadd(p0, p1)
    uhadd   v5.16b, v0.16b, v1.16b
    str     q5, [x11, x14]
    // r2 = (p0 + 3*p1) >> 2
    umull   v2.8h, v1.8b, v24.8b
    umull2  v3.8h, v1.16b, v24.16b
    uaddw   v2.8h, v2.8h, v0.8b
    uaddw2  v3.8h, v3.8h, v0.16b
    shrn    v6.8b, v2.8h, #2
    shrn2   v6.16b, v3.8h, #2
    str     q6, [x12, x14]
    add     x14, x14, #16
    cmp     w14, w19
    b.lt    1b
    b       .Ldip_v4_next
.Ldip_v4_small:
    cmp     w19, #8
    b.lt    2f
    ldr     d0, [x8]
    ldr     d1, [x13]
    umull   v2.8h, v0.8b, v24.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #2
    str     d4, [x9]
    uhadd   v5.8b, v0.8b, v1.8b
    str     d5, [x11]
    umull   v2.8h, v1.8b, v24.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v6.8b, v2.8h, #2
    str     d6, [x12]
    b       .Ldip_v4_next
2:
    ldr     s0, [x8]
    ldr     s1, [x13]
    umull   v2.8h, v0.8b, v24.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #2
    str     s4, [x9]
    uhadd   v5.8b, v0.8b, v1.8b
    str     s5, [x11]
    umull   v2.8h, v1.8b, v24.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v6.8b, v2.8h, #2
    str     s6, [x12]
.Ldip_v4_next:
    mov     x8, x13
    add     x9, x13, x1
    subs    w10, w10, #1
    b.ne    .Ldip_v4_band
    b       .Ldip_done

// my == 8 (bh == 64): rows y+0..y+6 interpolated between prev_row and y+7
.Ldip_v_my8:
    movi    v24.16b, #7
    movi    v25.16b, #5
    movi    v26.16b, #3
    mov     x8, x2                  // prev_row = above_row
    mov     x9, x0                  // r0 = dst
    mov     w10, #8
.Ldip_v8_band:
    add     x11, x9, x1, lsl #3     // next_band = r0 + 8*stride
    sub     x12, x11, x1            // r7 = anchor = r0 + 7*stride
    mov     x13, #0                 // col offset
    cmp     w19, #16
    b.lt    .Ldip_v8_small
1:
    ldr     q0, [x8, x13]           // p0
    ldr     q1, [x12, x13]          // p1
    add     x14, x9, x13            // dst_col = r0 + col

    // k1=1: (7*p0 + 1*p1) >> 3
    umull   v2.8h, v0.8b, v24.8b
    umull2  v3.8h, v0.16b, v24.16b
    uaddw   v2.8h, v2.8h, v1.8b
    uaddw2  v3.8h, v3.8h, v1.16b
    shrn    v4.8b, v2.8h, #3
    shrn2   v4.16b, v3.8h, #3
    str     q4, [x14]
    add     x14, x14, x1

    // k1=2: (3*p0 + 1*p1) >> 2
    umull   v2.8h, v0.8b, v26.8b
    umull2  v3.8h, v0.16b, v26.16b
    uaddw   v2.8h, v2.8h, v1.8b
    uaddw2  v3.8h, v3.8h, v1.16b
    shrn    v4.8b, v2.8h, #2
    shrn2   v4.16b, v3.8h, #2
    str     q4, [x14]
    add     x14, x14, x1

    // k1=3: (5*p0 + 3*p1) >> 3
    umull   v2.8h, v0.8b, v25.8b
    umull2  v3.8h, v0.16b, v25.16b
    umlal   v2.8h, v1.8b, v26.8b
    umlal2  v3.8h, v1.16b, v26.16b
    shrn    v4.8b, v2.8h, #3
    shrn2   v4.16b, v3.8h, #3
    str     q4, [x14]
    add     x14, x14, x1

    // k1=4: uhadd(p0, p1)
    uhadd   v4.16b, v0.16b, v1.16b
    str     q4, [x14]
    add     x14, x14, x1

    // k1=5: (3*p0 + 5*p1) >> 3
    umull   v2.8h, v0.8b, v26.8b
    umull2  v3.8h, v0.16b, v26.16b
    umlal   v2.8h, v1.8b, v25.8b
    umlal2  v3.8h, v1.16b, v25.16b
    shrn    v4.8b, v2.8h, #3
    shrn2   v4.16b, v3.8h, #3
    str     q4, [x14]
    add     x14, x14, x1

    // k1=6: (1*p0 + 3*p1) >> 2
    umull   v2.8h, v1.8b, v26.8b
    umull2  v3.8h, v1.16b, v26.16b
    uaddw   v2.8h, v2.8h, v0.8b
    uaddw2  v3.8h, v3.8h, v0.16b
    shrn    v4.8b, v2.8h, #2
    shrn2   v4.16b, v3.8h, #2
    str     q4, [x14]
    add     x14, x14, x1

    // k1=7: (1*p0 + 7*p1) >> 3
    umull   v2.8h, v1.8b, v24.8b
    umull2  v3.8h, v1.16b, v24.16b
    uaddw   v2.8h, v2.8h, v0.8b
    uaddw2  v3.8h, v3.8h, v0.16b
    shrn    v4.8b, v2.8h, #3
    shrn2   v4.16b, v3.8h, #3
    str     q4, [x14]

    add     x13, x13, #16
    cmp     w13, w19
    b.lt    1b
    b       .Ldip_v8_next

.Ldip_v8_small:
    cmp     w19, #8
    b.lt    2f
    ldr     d0, [x8]
    ldr     d1, [x12]
    mov     x14, x9
    umull   v2.8h, v0.8b, v24.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #3
    str     d4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v26.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #2
    str     d4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v25.8b
    umlal   v2.8h, v1.8b, v26.8b
    shrn    v4.8b, v2.8h, #3
    str     d4, [x14]
    add     x14, x14, x1
    uhadd   v4.8b, v0.8b, v1.8b
    str     d4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v26.8b
    umlal   v2.8h, v1.8b, v25.8b
    shrn    v4.8b, v2.8h, #3
    str     d4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v1.8b, v26.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v4.8b, v2.8h, #2
    str     d4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v1.8b, v24.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v4.8b, v2.8h, #3
    str     d4, [x14]
    b       .Ldip_v8_next
2:
    ldr     s0, [x8]
    ldr     s1, [x12]
    mov     x14, x9
    umull   v2.8h, v0.8b, v24.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #3
    str     s4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v26.8b
    uaddw   v2.8h, v2.8h, v1.8b
    shrn    v4.8b, v2.8h, #2
    str     s4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v25.8b
    umlal   v2.8h, v1.8b, v26.8b
    shrn    v4.8b, v2.8h, #3
    str     s4, [x14]
    add     x14, x14, x1
    uhadd   v4.8b, v0.8b, v1.8b
    str     s4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v0.8b, v26.8b
    umlal   v2.8h, v1.8b, v25.8b
    shrn    v4.8b, v2.8h, #3
    str     s4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v1.8b, v26.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v4.8b, v2.8h, #2
    str     s4, [x14]
    add     x14, x14, x1
    umull   v2.8h, v1.8b, v24.8b
    uaddw   v2.8h, v2.8h, v0.8b
    shrn    v4.8b, v2.8h, #3
    str     s4, [x14]

.Ldip_v8_next:
    mov     x8, x12
    mov     x9, x11
    subs    w10, w10, #1
    b.ne    .Ldip_v8_band

.Ldip_done:
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #112
    ret
    .size resample_output_lbd_neon, .-resample_output_lbd_neon


// ============================================================================
// void av2_dip_matrix_multiplication_neon(
//     const uint16_t* A,   // x0: [11][64]
//     const uint16_t* B,   // x1: [11]
//     uint16_t* C,         // x2: [64]
//     int bd)              // w3: bit depth (8, 10, 12)
//
// Computes C[i] = clip_pixel_highbd(((4 * sum_{j=0..10}(A[j*64+i]*B[j]) + 2048) >> 12) - sum(B), bd)
// Using exact identity: ((4*acc + 2048) >> 12) == (acc + 512) >> 10 == urshr(acc, 10).
// Processes 16 outputs per iteration (4 iterations = 64 outputs). Leaf function.
// ============================================================================
    .p2align 5
    .global av2_dip_matrix_multiplication_neon
    .hidden av2_dip_matrix_multiplication_neon
    .type av2_dip_matrix_multiplication_neon, %function
av2_dip_matrix_multiplication_neon:
    // Load B[0..7] into q0 (v0), B[8..10] into d1 (v1) with zero over-read
    ldr     q0, [x1]
    ldr     s1, [x1, #16]
    ldrh    w4, [x1, #20]
    ins     v1.h[2], w4
    ins     v1.h[3], wzr

    // sum = B[0] + ... + B[10] -> broadcast in v28.4s
    uaddlv  s2, v0.8h
    uaddlv  s3, v1.4h
    add     v2.2s, v2.2s, v3.2s
    dup     v28.4s, v2.s[0]

    // max_val = (1 << bd) - 1 -> broadcast in v29.4s; 0 in v30.4s
    mov     w4, #1
    lsl     w4, w4, w3
    sub     w4, w4, #1
    dup     v29.4s, w4
    movi    v30.4s, #0

    mov     w5, #4                  // 4 chunks x 16 outputs = 64
.Ldip_mm_loop:
    mov     x6, x0                  // A_row = A + chunk_offset

    // j = 0
    ldp     q20, q21, [x6]
    add     x6, x6, #128
    umull   v16.4s, v20.4h, v0.h[0]
    umull2  v17.4s, v20.8h, v0.h[0]
    umull   v18.4s, v21.4h, v0.h[0]
    umull2  v19.4s, v21.8h, v0.h[0]

    // j = 1..7
    .irp idx,1,2,3,4,5,6,7
        ldp     q20, q21, [x6]
        add     x6, x6, #128
        umlal   v16.4s, v20.4h, v0.h[\idx]
        umlal2  v17.4s, v20.8h, v0.h[\idx]
        umlal   v18.4s, v21.4h, v0.h[\idx]
        umlal2  v19.4s, v21.8h, v0.h[\idx]
    .endr

    // j = 8..10
    .irp idx,0,1,2
        ldp     q20, q21, [x6]
        add     x6, x6, #128
        umlal   v16.4s, v20.4h, v1.h[\idx]
        umlal2  v17.4s, v20.8h, v1.h[\idx]
        umlal   v18.4s, v21.4h, v1.h[\idx]
        umlal2  v19.4s, v21.8h, v1.h[\idx]
    .endr

    // ((acc + 512) >> 10) - sum, clamped to [0, max_val]
    urshr   v16.4s, v16.4s, #10
    urshr   v17.4s, v17.4s, #10
    urshr   v18.4s, v18.4s, #10
    urshr   v19.4s, v19.4s, #10
    sub     v16.4s, v16.4s, v28.4s
    sub     v17.4s, v17.4s, v28.4s
    sub     v18.4s, v18.4s, v28.4s
    sub     v19.4s, v19.4s, v28.4s
    smax    v16.4s, v16.4s, v30.4s
    smax    v17.4s, v17.4s, v30.4s
    smax    v18.4s, v18.4s, v30.4s
    smax    v19.4s, v19.4s, v30.4s
    smin    v16.4s, v16.4s, v29.4s
    smin    v17.4s, v17.4s, v29.4s
    smin    v18.4s, v18.4s, v29.4s
    smin    v19.4s, v19.4s, v29.4s
    xtn     v16.4h, v16.4s
    xtn2    v16.8h, v17.4s
    xtn     v18.4h, v18.4s
    xtn2    v18.8h, v19.4s
    stp     q16, q18, [x2], #32

    add     x0, x0, #32
    subs    w5, w5, #1
    b.ne    .Ldip_mm_loop
    ret
    .size av2_dip_matrix_multiplication_neon, .-av2_dip_matrix_multiplication_neon

    .section .note.GNU-stack,"",%progbits
