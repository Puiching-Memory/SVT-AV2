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
// Helper macro: filter 8 pixels at [src_ptr] (reads ONLY [0..10], zero over-read)
// using 4-tap signed int8 filter in v0.4b[0], returning 8 uint8 pixels in d18.
// Expects:
//   v24.16b = 0x80 (range shift for SDOT)
//   v25.4s  = 16448 (128 * 128 + 64)
//   v26.16b = tbl8_lo = {0,1,2,3, 1,2,3,4, 2,3,4,5, 3,4,5,6}
//   v27.16b = tbl8_hi = {4,5,6,7, 5,6,7,9, 6,7,9,10, 7,9,10,11}
// Clobbers: v16, v17, v18, v19
// ============================================================================
.macro IDIF_FILTER8 src_ptr
    ldr     d16, [\src_ptr]
    ldr     s17, [\src_ptr, #7]
    ins     v16.s[2], v17.s[0]
    eor     v16.16b, v16.16b, v24.16b
    tbl     v17.16b, {v16.16b}, v26.16b
    tbl     v16.16b, {v16.16b}, v27.16b
    mov     v18.16b, v25.16b
    mov     v19.16b, v25.16b
    sdot    v18.4s, v17.16b, v0.4b[0]
    sdot    v19.4s, v16.16b, v0.4b[0]
    sshr    v18.4s, v18.4s, #7
    sshr    v19.4s, v19.4s, #7
    sqxtn   v18.4h, v18.4s
    sqxtn2  v18.8h, v19.4s
    sqxtun  v18.8b, v18.8h
.endm

// Filter 4 pixels at [src_ptr] (reads ONLY [0..6], zero over-read), output in s18.
// Expects v28.16b = tbl4 = {0,1,2,3, 1,2,3,5, 2,3,5,6, 3,5,6,7}.
.macro IDIF_FILTER4 src_ptr
    ldr     s16, [\src_ptr]
    ldr     s17, [\src_ptr, #3]
    ins     v16.s[1], v17.s[0]
    eor     v16.16b, v16.16b, v24.16b
    tbl     v17.16b, {v16.16b}, v28.16b
    mov     v18.16b, v25.16b
    sdot    v18.4s, v17.16b, v0.4b[0]
    sshr    v18.4s, v18.4s, #7
    sqxtn   v18.4h, v18.4s
    sqxtun  v18.8b, v18.8h
.endm

// Internal leaf helper: filter `w13` pixels horizontally from `x11` (= ref + base - 1)
// into contiguous `x12` (= dst) with `w14` (= shift in 0..31), `x10` = filter_tbl.
// Clobbers: x11, x12, w13, x15, w16, w17, v0, v16..v19.
    .p2align 4
.Lidif_row_contig:
    cbz     w14, .Lidif_rc_copy
    ldr     s0, [x10, x14, lsl #2]      // 4 x int8_t filter taps
.Lidif_rc_8:
    cmp     w13, #8
    b.lt    .Lidif_rc_4
    IDIF_FILTER8 x11
    str     d18, [x12], #8
    add     x11, x11, #8
    sub     w13, w13, #8
    b       .Lidif_rc_8
.Lidif_rc_4:
    cmp     w13, #4
    b.lt    .Lidif_rc_1
    IDIF_FILTER4 x11
    str     s18, [x12], #4
    add     x11, x11, #4
    sub     w13, w13, #4
.Lidif_rc_1:
    cbz     w13, .Lidif_rc_ret
1:
    ldr     s16, [x11], #1              // 4 source bytes
    eor     v16.16b, v16.16b, v24.16b
    mov     v18.16b, v25.16b
    sdot    v18.4s, v16.16b, v0.4b[0]
    sshr    v18.4s, v18.4s, #7
    sqxtn   v18.4h, v18.4s
    sqxtun  v18.8b, v18.8h
    st1     {v18.b}[0], [x12], #1
    subs    w13, w13, #1
    b.ne    1b
    ret

.Lidif_rc_copy:
    // shift == 0: dst[k] = src[k + 1] (since x11 = ref + base - 1)
    add     x11, x11, #1
.Lidif_rc_cp8:
    cmp     w13, #8
    b.lt    .Lidif_rc_cp4
    ldr     d16, [x11], #8
    str     d16, [x12], #8
    sub     w13, w13, #8
    b       .Lidif_rc_cp8
.Lidif_rc_cp4:
    cmp     w13, #4
    b.lt    .Lidif_rc_cp1
    ldr     s16, [x11], #4
    str     s16, [x12], #4
    sub     w13, w13, #4
.Lidif_rc_cp1:
    cbz     w13, .Lidif_rc_ret
1:
    ldrb    w16, [x11], #1
    strb    w16, [x12], #1
    subs    w13, w13, #1
    b.ne    1b
.Lidif_rc_ret:
    ret


// Internal leaf helper: filter `w13` pixels vertically from `x11` (= left + base - 1)
// into strided column `x12` (stride = `x1`), with `w14` (= shift in 0..31), `x10` = filter_tbl.
// Clobbers: x11, x12, w13, w16, v0, v16..v19.
    .p2align 4
.Lidif_col_strided:
    cbz     w14, .Lidif_cs_copy
    ldr     s0, [x10, x14, lsl #2]
.Lidif_cs_8:
    cmp     w13, #8
    b.lt    .Lidif_cs_4
    IDIF_FILTER8 x11
    st1     {v18.b}[0], [x12], x1
    st1     {v18.b}[1], [x12], x1
    st1     {v18.b}[2], [x12], x1
    st1     {v18.b}[3], [x12], x1
    st1     {v18.b}[4], [x12], x1
    st1     {v18.b}[5], [x12], x1
    st1     {v18.b}[6], [x12], x1
    st1     {v18.b}[7], [x12], x1
    add     x11, x11, #8
    sub     w13, w13, #8
    b       .Lidif_cs_8
.Lidif_cs_4:
    cmp     w13, #4
    b.lt    .Lidif_cs_1
    IDIF_FILTER4 x11
    st1     {v18.b}[0], [x12], x1
    st1     {v18.b}[1], [x12], x1
    st1     {v18.b}[2], [x12], x1
    st1     {v18.b}[3], [x12], x1
    add     x11, x11, #4
    sub     w13, w13, #4
.Lidif_cs_1:
    cbz     w13, .Lidif_cs_ret
1:
    ldr     s16, [x11], #1
    eor     v16.16b, v16.16b, v24.16b
    mov     v18.16b, v25.16b
    sdot    v18.4s, v16.16b, v0.4b[0]
    sshr    v18.4s, v18.4s, #7
    sqxtn   v18.4h, v18.4s
    sqxtun  v18.8b, v18.8h
    st1     {v18.b}[0], [x12], x1
    subs    w13, w13, #1
    b.ne    1b
    ret

.Lidif_cs_copy:
    add     x11, x11, #1
.Lidif_cs_cp4:
    cmp     w13, #4
    b.lt    .Lidif_cs_cp1
    ldr     s16, [x11], #4
    st1     {v16.b}[0], [x12], x1
    st1     {v16.b}[1], [x12], x1
    st1     {v16.b}[2], [x12], x1
    st1     {v16.b}[3], [x12], x1
    sub     w13, w13, #4
    b       .Lidif_cs_cp4
.Lidif_cs_cp1:
    cbz     w13, .Lidif_cs_ret
1:
    ldrb    w16, [x11], #1
    strb    w16, [x12]
    add     x12, x12, x1
    subs    w13, w13, #1
    b.ne    1b
.Lidif_cs_ret:
    ret


// ============================================================================
// void av2_dr_prediction_z1_idif_neon_dotprod(
//     uint8_t* dst, ptrdiff_t stride, int bw, int bh,
//     const uint8_t* above, const uint8_t* left, int dx, int dy, int mrl_index)
// ============================================================================
    .p2align 5
    .global av2_dr_prediction_z1_idif_neon_dotprod
    .hidden av2_dr_prediction_z1_idif_neon_dotprod
    .type av2_dr_prediction_z1_idif_neon_dotprod, %function
av2_dr_prediction_z1_idif_neon_dotprod:
    ldr     w8, [sp]                // mrl_index
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    // Setup constants in v24..v28
    movi    v24.16b, #0x80
    mov     w9, #16448
    dup     v25.4s, w9
    adrp    x10, .Lidif_tbl8_lo
    add     x10, x10, :lo12:.Lidif_tbl8_lo
    ldp     q26, q27, [x10, #0]
    ldr     q28, [x10, #32]
    adrp    x10, .Lidif_filter_s8
    add     x10, x10, :lo12:.Lidif_filter_s8

    // max_base_x = (bw + bh) - 1 + (mrl_index << 1)
    add     w19, w2, w3
    sub     w19, w19, #1
    add     w19, w19, w8, lsl #1    // w19 = max_base_x
    sxtw    x9, w19
    ldrb    w20, [x4, x9]           // w20 = above[max_base_x]
    dup     v29.16b, w20

    // x = dx * (1 + mrl_index)
    add     w21, w8, #1
    mul     w21, w21, w6            // w21 = x
    mov     w22, w3                 // rem_rows = bh
    mov     x23, x0                 // cur_dst

.Lz1_row_loop:
    asr     w24, w21, #6            // base = x >> 6
    cmp     w24, w19
    b.gt    .Lz1_fill_rest

    // n_valid = min(bw, max_base_x - base + 1)
    sub     w13, w19, w24
    add     w13, w13, #1
    cmp     w13, w2
    csel    w13, w2, w13, gt        // w13 = n_valid
    sub     w9, w2, w13             // w9 = n_fill = bw - n_valid

    // shift = (x & 0x3F) >> 1
    ubfx    w14, w21, #1, #5
    sxtw    x11, w24
    add     x11, x4, x11
    sub     x11, x11, #1            // above + base - 1
    mov     x12, x23
    bl      .Lidif_row_contig

    // Fill trailing n_fill pixels (if any) at x12 with above[max_base_x]
    cbz     w9, .Lz1_next_row
.Lz1_tail_16:
    cmp     w9, #16
    b.lt    .Lz1_tail_8
    str     q29, [x12], #16
    sub     w9, w9, #16
    b       .Lz1_tail_16
.Lz1_tail_8:
    cmp     w9, #8
    b.lt    .Lz1_tail_4
    str     d29, [x12], #8
    sub     w9, w9, #8
.Lz1_tail_4:
    cmp     w9, #4
    b.lt    .Lz1_tail_1
    str     s29, [x12], #4
    sub     w9, w9, #4
.Lz1_tail_1:
    cbz     w9, .Lz1_next_row
1:
    strb    w20, [x12], #1
    subs    w9, w9, #1
    b.ne    1b

.Lz1_next_row:
    add     x23, x23, x1
    add     w21, w21, w6
    subs    w22, w22, #1
    b.ne    .Lz1_row_loop
    b       .Lz1_done

.Lz1_fill_rest:
    mov     x12, x23
    mov     w9, w2
1:
    cmp     w9, #16
    b.lt    2f
    str     q29, [x12], #16
    sub     w9, w9, #16
    b       1b
2:
    cmp     w9, #8
    b.lt    3f
    str     d29, [x12], #8
    sub     w9, w9, #8
3:
    cmp     w9, #4
    b.lt    4f
    str     s29, [x12], #4
    sub     w9, w9, #4
4:
    cbz     w9, 5f
    strb    w20, [x12], #1
    subs    w9, w9, #1
    b.ne    4b
5:
    add     x23, x23, x1
    subs    w22, w22, #1
    b.ne    .Lz1_fill_rest

.Lz1_done:
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret
    .size av2_dr_prediction_z1_idif_neon_dotprod, .-av2_dr_prediction_z1_idif_neon_dotprod


// ============================================================================
// void av2_dr_prediction_z3_idif_neon_dotprod(
//     uint8_t* dst, ptrdiff_t stride, int bw, int bh,
//     const uint8_t* above, const uint8_t* left, int dx, int dy, int mrl_index)
// ============================================================================
    .p2align 5
    .global av2_dr_prediction_z3_idif_neon_dotprod
    .hidden av2_dr_prediction_z3_idif_neon_dotprod
    .type av2_dr_prediction_z3_idif_neon_dotprod, %function
av2_dr_prediction_z3_idif_neon_dotprod:
    ldr     w8, [sp]                // mrl_index
    stp     x29, x30, [sp, #-64]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]

    movi    v24.16b, #0x80
    mov     w9, #16448
    dup     v25.4s, w9
    adrp    x10, .Lidif_tbl8_lo
    add     x10, x10, :lo12:.Lidif_tbl8_lo
    ldp     q26, q27, [x10, #0]
    ldr     q28, [x10, #32]
    adrp    x10, .Lidif_filter_s8
    add     x10, x10, :lo12:.Lidif_filter_s8

    // max_base_y = (bw + bh) - 1 + (mrl_index << 1)
    add     w19, w2, w3
    sub     w19, w19, #1
    add     w19, w19, w8, lsl #1
    sxtw    x9, w19
    ldrb    w20, [x5, x9]           // left[max_base_y]

    // y = dy * (1 + mrl_index)
    add     w21, w8, #1
    mul     w21, w21, w7            // w21 = y
    mov     w22, w2                 // rem_cols = bw
    mov     x23, x0                 // cur_dst_col

.Lz3_col_loop:
    asr     w24, w21, #6            // base = y >> 6
    mov     x12, x23
    cmp     w24, w19
    b.gt    .Lz3_fill_all

    sub     w13, w19, w24
    add     w13, w13, #1
    cmp     w13, w3
    csel    w13, w3, w13, gt        // n_valid = min(bh, max_base_y - base + 1)
    sub     w9, w3, w13             // n_fill = bh - n_valid

    ubfx    w14, w21, #1, #5
    sxtw    x11, w24
    add     x11, x5, x11
    sub     x11, x11, #1            // left + base - 1
    bl      .Lidif_col_strided

    cbz     w9, .Lz3_next_col
1:
    strb    w20, [x12]
    add     x12, x12, x1
    subs    w9, w9, #1
    b.ne    1b
    b       .Lz3_next_col

.Lz3_fill_all:
    mov     w9, w3
2:
    strb    w20, [x12]
    add     x12, x12, x1
    subs    w9, w9, #1
    b.ne    2b

.Lz3_next_col:
    add     x23, x23, #1
    add     w21, w21, w7
    subs    w22, w22, #1
    b.ne    .Lz3_col_loop

    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #64
    ret
    .size av2_dr_prediction_z3_idif_neon_dotprod, .-av2_dr_prediction_z3_idif_neon_dotprod


// ============================================================================
// void av2_dr_prediction_z2_idif_neon_dotprod(
//     uint8_t* dst, ptrdiff_t stride, int bw, int bh,
//     const uint8_t* above, const uint8_t* left, int dx, int dy, int mrl_index)
//
// Splits cleanly into:
//   1) Above triangle: row r, cols c in [c_thr(r) .. bw-1], constant shift per row
//   2) Left triangle:  col c, rows r in [r_start(c) .. bh-1], constant shift per col
// Zero stack scratch buffer, zero reference over-read, 100% bit-exact with C.
// ============================================================================
    .p2align 5
    .global av2_dr_prediction_z2_idif_neon_dotprod
    .hidden av2_dr_prediction_z2_idif_neon_dotprod
    .type av2_dr_prediction_z2_idif_neon_dotprod, %function
av2_dr_prediction_z2_idif_neon_dotprod:
    ldr     w8, [sp]                // mrl_index
    stp     x29, x30, [sp, #-80]!
    mov     x29, sp
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]

    movi    v24.16b, #0x80
    mov     w9, #16448
    dup     v25.4s, w9
    adrp    x10, .Lidif_tbl8_lo
    add     x10, x10, :lo12:.Lidif_tbl8_lo
    ldp     q26, q27, [x10, #0]
    ldr     q28, [x10, #32]
    adrp    x10, .Lidif_filter_s8
    add     x10, x10, :lo12:.Lidif_filter_s8

    mov     w26, w8                 // save mrl_index
    mvn     w19, w8                 // min_base_x = -1 - mrl_index = ~mrl_index

    // ---- Pass 1: Above region (row r = 0..bh-1) ----
    // x0 = -(1 + mrl_index) * dx; decrements by dx each row
    add     w20, w8, #1
    mul     w20, w20, w6
    neg     w20, w20                // x0 for r = 0
    mov     w21, w3                 // rem_rows = bh
    mov     x22, x0                 // dst_row = dst
    mov     w25, #0                 // track n_left_cols = c_thr(bh - 1)

.Lz2_above_loop:
    asr     w23, w20, #6            // base_x0 = x0 >> 6
    subs    w24, w19, w23           // c_thr = min_base_x - base_x0
    csel    w24, wzr, w24, lt
    cmp     w24, w2
    csel    w24, w2, w24, gt
    mov     w25, w24                // last row's c_thr == max n_left_cols

    subs    w13, w2, w24            // n_above = bw - c_thr
    b.le    .Lz2_above_next

    ubfx    w14, w20, #1, #5        // shift = (x0 & 0x3F) >> 1
    add     w9, w23, w24            // base_x0 + c_thr
    sxtw    x11, w9
    add     x11, x4, x11
    sub     x11, x11, #1            // above + base_x0 + c_thr - 1
    add     x12, x22, w24, uxtw     // dst_row + c_thr
    bl      .Lidif_row_contig

.Lz2_above_next:
    add     x22, x22, x1
    sub     w20, w20, w6
    subs    w21, w21, #1
    b.ne    .Lz2_above_loop

    // ---- Pass 2: Left region (col c = 0..n_left_cols-1) ----
    cbz     w25, .Lz2_done
    // y0 = -(1 + mrl_index) * dy; decrements by dy each col
    add     w20, w26, #1
    mul     w20, w20, w7
    neg     w20, w20                // y0 for c = 0
    mov     w21, #0                 // c = 0

.Lz2_left_loop:
    // r_start = clamp((((c - min_base_x) << 6) / dx) - mrl_index, 0, bh)
    sub     w23, w21, w19           // c - min_base_x (>= 1)
    lsl     w23, w23, #6
    udiv    w23, w23, w6
    subs    w23, w23, w26           // - mrl_index
    csel    w23, wzr, w23, lt
    cmp     w23, w3
    b.ge    .Lz2_left_next

    sub     w13, w3, w23            // n_left = bh - r_start
    asr     w24, w20, #6            // y0 >> 6
    add     w24, w24, w23           // base_y = (y0 >> 6) + r_start
    ubfx    w14, w20, #1, #5        // shift = (y0 & 0x3F) >> 1

    sxtw    x11, w24
    add     x11, x5, x11
    sub     x11, x11, #1            // left + base_y - 1

    sxtw    x9, w23
    madd    x12, x9, x1, x0
    add     x12, x12, w21, uxtw     // dst + r_start * stride + c
    bl      .Lidif_col_strided

.Lz2_left_next:
    sub     w20, w20, w7
    add     w21, w21, #1
    cmp     w21, w25
    b.lt    .Lz2_left_loop

.Lz2_done:
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #80
    ret
    .size av2_dr_prediction_z2_idif_neon_dotprod, .-av2_dr_prediction_z2_idif_neon_dotprod

    .section .rodata
    .p2align 4
.Lidif_tbl8_lo:
    .byte   0, 1, 2, 3,  1, 2, 3, 4,  2, 3, 4, 5,  3, 4, 5, 6
.Lidif_tbl8_hi:
    .byte   4, 5, 6, 7,  5, 6, 7, 9,  6, 7, 9, 10, 7, 9, 10, 11
.Lidif_tbl4:
    .byte   0, 1, 2, 3,  1, 2, 3, 5,  2, 3, 5, 6,  3, 5, 6, 7

    .p2align 4
.Lidif_filter_s8:
    .byte     0,   0,   0,   0      // shift 0 (handled by copy fast path)
    .byte    -2, 127,   4,  -1      // shift 1
    .byte    -3, 125,   8,  -2      // shift 2
    .byte    -5, 123,  13,  -3      // shift 3
    .byte    -6, 121,  17,  -4      // shift 4
    .byte    -7, 118,  22,  -5      // shift 5
    .byte    -9, 116,  27,  -6      // shift 6
    .byte    -9, 112,  32,  -7      // shift 7
    .byte   -10, 109,  37,  -8      // shift 8
    .byte   -11, 106,  41,  -8      // shift 9
    .byte   -11, 102,  46,  -9      // shift 10
    .byte   -12,  98,  52, -10      // shift 11
    .byte   -12,  94,  56, -10      // shift 12
    .byte   -12,  90,  61, -11      // shift 13
    .byte   -12,  85,  66, -11      // shift 14
    .byte   -12,  81,  71, -12      // shift 15
    .byte   -12,  76,  76, -12      // shift 16
    .byte   -12,  71,  81, -12      // shift 17
    .byte   -11,  66,  85, -12      // shift 18
    .byte   -11,  61,  90, -12      // shift 19
    .byte   -10,  56,  94, -12      // shift 20
    .byte   -10,  52,  98, -12      // shift 21
    .byte    -9,  46, 102, -11      // shift 22
    .byte    -8,  41, 106, -11      // shift 23
    .byte    -8,  37, 109, -10      // shift 24
    .byte    -7,  32, 112,  -9      // shift 25
    .byte    -6,  27, 116,  -9      // shift 26
    .byte    -5,  22, 118,  -7      // shift 27
    .byte    -4,  17, 121,  -6      // shift 28
    .byte    -3,  13, 123,  -5      // shift 29
    .byte    -2,   8, 125,  -3      // shift 30
    .byte    -1,   4, 127,  -2      // shift 31

    .section .note.GNU-stack,"",%progbits
