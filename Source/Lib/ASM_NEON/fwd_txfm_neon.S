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
    .section .rodata
    .p2align 4

// DCT-2 size-32 odd rows (1,3,5,...,31), cols 0..15, packed in 4-row x 4-col
// interleaved blocks for sequential ldp streaming with zero cache striding.
.Ldct32_odd_mat:
    // Group 0: rows 1, 3, 5, 7
    // j = 0..3
    .word  90,  90,  88,  85
    .word  90,  82,  67,  47
    .word  88,  67,  30, -13
    .word  85,  47, -13, -67
    // j = 4..7
    .word  82,  78,  73,  67
    .word  22,  -4, -30, -54
    .word -54, -82, -90, -78
    .word -90, -73, -22,  39
    // j = 8..11
    .word  61,  54,  47,  39
    .word -73, -85, -90, -88
    .word -47,  -4,  39,  73
    .word  82,  88,  54,  -4
    // j = 12..15
    .word  30,  22,  13,   4
    .word -78, -61, -39, -13
    .word  90,  85,  61,  22
    .word -61, -90, -78, -30

    // Group 1: rows 9, 11, 13, 15
    // j = 0..3
    .word  82,  22, -54, -90
    .word  78,  -4, -82, -73
    .word  73, -30, -90, -22
    .word  67, -54, -78,  39
    // j = 4..7
    .word -61,  13,  78,  85
    .word  13,  85,  67, -22
    .word  78,  67, -39, -90
    .word  85, -22, -90,   4
    // j = 8..11
    .word  30, -47, -90, -67
    .word -88, -61,  30,  90
    .word -13,  82,  61, -47
    .word  90,  13, -88, -30
    // j = 12..15
    .word   4,  73,  88,  39
    .word  54, -39, -90, -47
    .word -88,  -4,  85,  54
    .word  82,  47, -73, -61

    // Group 2: rows 17, 19, 21, 23
    // j = 0..3
    .word  61, -73, -47,  82
    .word  54, -85,  -4,  88
    .word  47, -90,  39,  54
    .word  39, -88,  73,  -4
    // j = 4..7
    .word  30, -88, -13,  90
    .word -47, -61,  82,  13
    .word -90,  30,  61, -88
    .word -67,  90, -47, -30
    // j = 8..11
    .word  -4, -90,  22,  85
    .word -90,  39,  67, -78
    .word  22,  67, -85,  13
    .word  85, -78,  13,  61
    // j = 12..15
    .word -39, -78,  54,  67
    .word -22,  90, -30, -73
    .word  73, -82,   4,  78
    .word -90,  54,  22, -82

    // Group 3: rows 25, 27, 29, 31
    // j = 0..3
    .word  30, -78,  90, -61
    .word  22, -61,  85, -90
    .word  13, -39,  61, -78
    .word   4, -13,  22, -30
    // j = 4..7
    .word   4,  54, -88,  82
    .word  73, -39,  -4,  47
    .word  88, -90,  85, -73
    .word  39, -47,  54, -61
    // j = 8..11
    .word -39, -22,  73, -90
    .word -78,  90, -82,  54
    .word  54, -30,   4,  22
    .word  67, -73,  78, -82
    // j = 12..15
    .word  67, -13, -47,  85
    .word -13, -30,  67, -88
    .word -47,  67, -82,  90
    .word  85, -88,  90, -90

// DCT-2 size-32 rows 2, 6, 10, 14, 18, 22, 26, 30, cols 0..7, packed 4-row x 4-col.
.Ldct32_ev2_mat:
    // Group 0: rows 2, 6, 10, 14
    // j = 0..3
    .word  90,  87,  80,  70
    .word  87,  57,   9, -43
    .word  80,   9, -70, -87
    .word  70, -43, -87,   9
    // j = 4..7
    .word  57,  43,  26,   9
    .word -80, -90, -70, -26
    .word -26,  57,  90,  43
    .word  90,  26, -80, -57
    // Group 1: rows 18, 22, 26, 30
    // j = 0..3
    .word  57, -80, -26,  90
    .word  43, -90,  57,  26
    .word  26, -70,  90, -80
    .word   9, -26,  43, -57
    // j = 4..7
    .word  -9, -87,  43,  70
    .word -87,  70,   9, -80
    .word  43,   9, -57,  87
    .word  70, -80,  87, -90

// DCT-2 size-8 odd rows (4, 12, 20, 28) & size-4 odd (8, 24).
.Ldct32_ev48_mat:
    .word  89,  75,  50,  18
    .word  75, -18, -89, -50
    .word  50, -89,  18,  75
    .word  18, -50,  75, -89
    .word  83,  35,  35, -83

    .text

// Helper macro: 4x4 in-place s32 transpose of (r0, r1, r2, r3) using (t0, t1, t2, t3)
.macro TRANSPOSE_4X4_S32 r0, r1, r2, r3, t0, t1, t2, t3
    trn1    \t0\().4s, \r0\().4s, \r1\().4s
    trn2    \t1\().4s, \r0\().4s, \r1\().4s
    trn1    \t2\().4s, \r2\().4s, \r3\().4s
    trn2    \t3\().4s, \r2\().4s, \r3\().4s
    trn1    \r0\().2d, \t0\().2d, \t2\().2d
    trn1    \r1\().2d, \t1\().2d, \t3\().2d
    trn2    \r2\().2d, \t0\().2d, \t2\().2d
    trn2    \r3\().2d, \t1\().2d, \t3\().2d
.endm

// Helper macro: compute 4 dot products of b[0..15] (v16..v31) against 4x16 mat at [matp]
// Outputs in v0..v3, uses v4..v7 as matrix temps, advances matp by 256 bytes.
.macro DOT4_B16 matp
    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mul     v0.4s, v16.4s, v4.s[0]
    mul     v1.4s, v16.4s, v5.s[0]
    mul     v2.4s, v16.4s, v6.s[0]
    mul     v3.4s, v16.4s, v7.s[0]
    mla     v0.4s, v17.4s, v4.s[1]
    mla     v1.4s, v17.4s, v5.s[1]
    mla     v2.4s, v17.4s, v6.s[1]
    mla     v3.4s, v17.4s, v7.s[1]
    mla     v0.4s, v18.4s, v4.s[2]
    mla     v1.4s, v18.4s, v5.s[2]
    mla     v2.4s, v18.4s, v6.s[2]
    mla     v3.4s, v18.4s, v7.s[2]
    mla     v0.4s, v19.4s, v4.s[3]
    mla     v1.4s, v19.4s, v5.s[3]
    mla     v2.4s, v19.4s, v6.s[3]
    mla     v3.4s, v19.4s, v7.s[3]

    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mla     v0.4s, v20.4s, v4.s[0]
    mla     v1.4s, v20.4s, v5.s[0]
    mla     v2.4s, v20.4s, v6.s[0]
    mla     v3.4s, v20.4s, v7.s[0]
    mla     v0.4s, v21.4s, v4.s[1]
    mla     v1.4s, v21.4s, v5.s[1]
    mla     v2.4s, v21.4s, v6.s[1]
    mla     v3.4s, v21.4s, v7.s[1]
    mla     v0.4s, v22.4s, v4.s[2]
    mla     v1.4s, v22.4s, v5.s[2]
    mla     v2.4s, v22.4s, v6.s[2]
    mla     v3.4s, v22.4s, v7.s[2]
    mla     v0.4s, v23.4s, v4.s[3]
    mla     v1.4s, v23.4s, v5.s[3]
    mla     v2.4s, v23.4s, v6.s[3]
    mla     v3.4s, v23.4s, v7.s[3]

    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mla     v0.4s, v24.4s, v4.s[0]
    mla     v1.4s, v24.4s, v5.s[0]
    mla     v2.4s, v24.4s, v6.s[0]
    mla     v3.4s, v24.4s, v7.s[0]
    mla     v0.4s, v25.4s, v4.s[1]
    mla     v1.4s, v25.4s, v5.s[1]
    mla     v2.4s, v25.4s, v6.s[1]
    mla     v3.4s, v25.4s, v7.s[1]
    mla     v0.4s, v26.4s, v4.s[2]
    mla     v1.4s, v26.4s, v5.s[2]
    mla     v2.4s, v26.4s, v6.s[2]
    mla     v3.4s, v26.4s, v7.s[2]
    mla     v0.4s, v27.4s, v4.s[3]
    mla     v1.4s, v27.4s, v5.s[3]
    mla     v2.4s, v27.4s, v6.s[3]
    mla     v3.4s, v27.4s, v7.s[3]

    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mla     v0.4s, v28.4s, v4.s[0]
    mla     v1.4s, v28.4s, v5.s[0]
    mla     v2.4s, v28.4s, v6.s[0]
    mla     v3.4s, v28.4s, v7.s[0]
    mla     v0.4s, v29.4s, v4.s[1]
    mla     v1.4s, v29.4s, v5.s[1]
    mla     v2.4s, v29.4s, v6.s[1]
    mla     v3.4s, v29.4s, v7.s[1]
    mla     v0.4s, v30.4s, v4.s[2]
    mla     v1.4s, v30.4s, v5.s[2]
    mla     v2.4s, v30.4s, v6.s[2]
    mla     v3.4s, v30.4s, v7.s[2]
    mla     v0.4s, v31.4s, v4.s[3]
    mla     v1.4s, v31.4s, v5.s[3]
    mla     v2.4s, v31.4s, v6.s[3]
    mla     v3.4s, v31.4s, v7.s[3]
.endm

// Helper macro: compute 4 dot products of d[0..7] (v16..v23) against 4x8 mat at [matp]
// Outputs in (o0, o1, o2, o3), uses v4..v7 as matrix temps, advances matp by 128 bytes.
.macro DOT4_D8 matp, o0, o1, o2, o3
    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mul     \o0\().4s, v16.4s, v4.s[0]
    mul     \o1\().4s, v16.4s, v5.s[0]
    mul     \o2\().4s, v16.4s, v6.s[0]
    mul     \o3\().4s, v16.4s, v7.s[0]
    mla     \o0\().4s, v17.4s, v4.s[1]
    mla     \o1\().4s, v17.4s, v5.s[1]
    mla     \o2\().4s, v17.4s, v6.s[1]
    mla     \o3\().4s, v17.4s, v7.s[1]
    mla     \o0\().4s, v18.4s, v4.s[2]
    mla     \o1\().4s, v18.4s, v5.s[2]
    mla     \o2\().4s, v18.4s, v6.s[2]
    mla     \o3\().4s, v18.4s, v7.s[2]
    mla     \o0\().4s, v19.4s, v4.s[3]
    mla     \o1\().4s, v19.4s, v5.s[3]
    mla     \o2\().4s, v19.4s, v6.s[3]
    mla     \o3\().4s, v19.4s, v7.s[3]

    ldp     q4, q5, [\matp], #32
    ldp     q6, q7, [\matp], #32
    mla     \o0\().4s, v20.4s, v4.s[0]
    mla     \o1\().4s, v20.4s, v5.s[0]
    mla     \o2\().4s, v20.4s, v6.s[0]
    mla     \o3\().4s, v20.4s, v7.s[0]
    mla     \o0\().4s, v21.4s, v4.s[1]
    mla     \o1\().4s, v21.4s, v5.s[1]
    mla     \o2\().4s, v21.4s, v6.s[1]
    mla     \o3\().4s, v21.4s, v7.s[1]
    mla     \o0\().4s, v22.4s, v4.s[2]
    mla     \o1\().4s, v22.4s, v5.s[2]
    mla     \o2\().4s, v22.4s, v6.s[2]
    mla     \o3\().4s, v22.4s, v7.s[2]
    mla     \o0\().4s, v23.4s, v4.s[3]
    mla     \o1\().4s, v23.4s, v5.s[3]
    mla     \o2\().4s, v23.4s, v6.s[3]
    mla     \o3\().4s, v23.4s, v7.s[3]
.endm

// Helper macro: load 4 pairs of s16 rows from [top]/[bot] into a_dst (stored to sp+sp_off)
// and b[0..3] in (b0..b3). Advances top += 4*sstride, bot -= 4*sstride.
.macro LOAD_BF_COL4 top, bot, sstride, sp_off, b0, b1, b2, b3
    ldr     d0, [\top]
    add     \top, \top, \sstride
    ldr     d4, [\bot]
    sub     \bot, \bot, \sstride
    ldr     d1, [\top]
    add     \top, \top, \sstride
    ldr     d5, [\bot]
    sub     \bot, \bot, \sstride
    ldr     d2, [\top]
    add     \top, \top, \sstride
    ldr     d6, [\bot]
    sub     \bot, \bot, \sstride
    ldr     d3, [\top]
    add     \top, \top, \sstride
    ldr     d7, [\bot]
    sub     \bot, \bot, \sstride

    saddl   v10.4s, v0.4h, v4.4h
    ssubl   \b0\().4s, v0.4h, v4.4h
    saddl   v11.4s, v1.4h, v5.4h
    ssubl   \b1\().4s, v1.4h, v5.4h
    saddl   v12.4s, v2.4h, v6.4h
    ssubl   \b2\().4s, v2.4h, v6.4h
    saddl   v13.4s, v3.4h, v7.4h
    ssubl   \b3\().4s, v3.4h, v7.4h
    stp     q10, q11, [sp, #(\sp_off)]
    stp     q12, q13, [sp, #(\sp_off + 32)]
.endm

// ============================================================================
// void svt_fwd_txfm_dct2_size32_col_asm(
//     const int16_t* src,   // x0
//     int32_t* dst,         // x1
//     int shift,            // w2
//     int line,             // w3 (multiple of 4)
//     int stride)           // w4 (in int16_t elements)
//
// Zero-spill-odd AArch64 NEON 32-pt DCT-2 column pass, 100% bit-exact with
// fwd_txfm_dct2_size32_col_neon(). Replaces GCC 9.4's 11,878-insn / 2,167-spill
// intrinsic expansion with ~16 stack ops per 4 columns.
// ============================================================================
    .p2align 5
    .global svt_fwd_txfm_dct2_size32_col_asm
    .hidden svt_fwd_txfm_dct2_size32_col_asm
    .type svt_fwd_txfm_dct2_size32_col_asm, %function
svt_fwd_txfm_dct2_size32_col_asm:
    sub     sp, sp, #304
    stp     d8,  d9,  [sp, #256]
    stp     d10, d11, [sp, #272]
    stp     d12, d13, [sp, #288]

    neg     w5, w2                  // -shift
    dup     v8.4s, w5               // v_negshift
    add     w6, w5, #6              // -shift + 6
    dup     v9.4s, w6               // v_shift_plus6

    sxtw    x4, w4
    lsl     x4, x4, #1              // src_stride_bytes = stride * 2
    mov     x5, #31
    mul     x5, x4, x5              // 31 * src_stride_bytes

    sxtw    x6, w3                  // dst_stride_elems = line
    lsl     x6, x6, #2              // dst_stride_bytes = line * 4
    lsl     x7, x6, #1              // 2 * dst_stride_bytes
    lsl     x8, x6, #2              // 4 * dst_stride_bytes

    adrp    x12, .Ldct32_odd_mat
    add     x12, x12, :lo12:.Ldct32_odd_mat
    adrp    x13, .Ldct32_ev2_mat
    add     x13, x13, :lo12:.Ldct32_ev2_mat
    adrp    x14, .Ldct32_ev48_mat
    add     x14, x14, :lo12:.Ldct32_ev48_mat

    .p2align 4
.Lcol32_loop:
    // Pass 1: Load 32x4 s16 inputs, butterfly -> a[0..15] on [sp, #0..240], b[0..15] in v16..v31
    mov     x9, x0                  // top = src
    add     x10, x0, x5             // bot = src + 31 * src_stride_bytes
    LOAD_BF_COL4 x9, x10, x4, 0,   v16, v17, v18, v19
    LOAD_BF_COL4 x9, x10, x4, 64,  v20, v21, v22, v23
    LOAD_BF_COL4 x9, x10, x4, 128, v24, v25, v26, v27
    LOAD_BF_COL4 x9, x10, x4, 192, v28, v29, v30, v31

    // Pass 2: ODD outputs (rows 1, 3, ..., 31) directly to dst!
    mov     x9, x12                 // mat_ptr = .Ldct32_odd_mat
    add     x10, x1, x6             // odd_dst = dst + 1 * dst_stride_bytes
    mov     w11, #4
.Lcol32_odd:
    DOT4_B16 x9
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    str     q0, [x10]
    add     x10, x10, x7
    str     q1, [x10]
    add     x10, x10, x7
    str     q2, [x10]
    add     x10, x10, x7
    str     q3, [x10]
    add     x10, x10, x7
    subs    w11, w11, #1
    b.ne    .Lcol32_odd

    // Pass 3: EVEN outputs (rows 0, 2, 4, ..., 30) from a[0..15]
    ldp     q16, q17, [sp, #0]
    ldp     q18, q19, [sp, #32]
    ldp     q20, q21, [sp, #64]
    ldp     q22, q23, [sp, #96]
    ldp     q24, q25, [sp, #128]
    ldp     q26, q27, [sp, #160]
    ldp     q28, q29, [sp, #192]
    ldp     q30, q31, [sp, #224]

    // Butterfly 16 -> c[0..7] in v0..v7, d[0..7] in v16..v23
    add     v0.4s, v16.4s, v31.4s
    sub     v16.4s, v16.4s, v31.4s
    add     v1.4s, v17.4s, v30.4s
    sub     v17.4s, v17.4s, v30.4s
    add     v2.4s, v18.4s, v29.4s
    sub     v18.4s, v18.4s, v29.4s
    add     v3.4s, v19.4s, v28.4s
    sub     v19.4s, v19.4s, v28.4s
    add     v4.4s, v20.4s, v27.4s
    sub     v20.4s, v20.4s, v27.4s
    add     v5.4s, v21.4s, v26.4s
    sub     v21.4s, v21.4s, v26.4s
    add     v6.4s, v22.4s, v25.4s
    sub     v22.4s, v22.4s, v25.4s
    add     v7.4s, v23.4s, v24.4s
    sub     v23.4s, v23.4s, v24.4s

    // Butterfly 8 -> e[0..3] in v24..v27, f[0..3] in v28..v31
    add     v24.4s, v0.4s, v7.4s
    sub     v28.4s, v0.4s, v7.4s
    add     v25.4s, v1.4s, v6.4s
    sub     v29.4s, v1.4s, v6.4s
    add     v26.4s, v2.4s, v5.4s
    sub     v30.4s, v2.4s, v5.4s
    add     v27.4s, v3.4s, v4.4s
    sub     v31.4s, v3.4s, v4.4s

    // Butterfly 4 -> g0,g1 (v0,v1), h0,h1 (v2,v3), i0,j0 (v4,v5)
    add     v0.4s, v24.4s, v27.4s
    sub     v2.4s, v24.4s, v27.4s
    add     v1.4s, v25.4s, v26.4s
    sub     v3.4s, v25.4s, v26.4s
    add     v4.4s, v0.4s, v1.4s     // i0
    sub     v5.4s, v0.4s, v1.4s     // j0

    // Outputs 0, 8, 16, 24
    ldr     q6, [x14, #64]          // {83, 35, 35, -83}
    srshl   v0.4s, v4.4s, v9.4s     // out 0
    srshl   v1.4s, v5.4s, v9.4s     // out 16
    mul     v4.4s, v2.4s, v6.s[0]
    mul     v5.4s, v2.4s, v6.s[2]
    mla     v4.4s, v3.4s, v6.s[1]
    mla     v5.4s, v3.4s, v6.s[3]
    srshl   v4.4s, v4.4s, v8.4s     // out 8
    srshl   v5.4s, v5.4s, v8.4s     // out 24

    // Outputs 4, 12, 20, 28 from f[0..3] (v28..v31)
    ldp     q24, q25, [x14, #0]
    ldp     q26, q27, [x14, #32]
    mul     v10.4s, v28.4s, v24.s[0]
    mul     v11.4s, v28.4s, v25.s[0]
    mul     v12.4s, v28.4s, v26.s[0]
    mul     v13.4s, v28.4s, v27.s[0]
    mla     v10.4s, v29.4s, v24.s[1]
    mla     v11.4s, v29.4s, v25.s[1]
    mla     v12.4s, v29.4s, v26.s[1]
    mla     v13.4s, v29.4s, v27.s[1]
    mla     v10.4s, v30.4s, v24.s[2]
    mla     v11.4s, v30.4s, v25.s[2]
    mla     v12.4s, v30.4s, v26.s[2]
    mla     v13.4s, v30.4s, v27.s[2]
    mla     v10.4s, v31.4s, v24.s[3]
    mla     v11.4s, v31.4s, v25.s[3]
    mla     v12.4s, v31.4s, v26.s[3]
    mla     v13.4s, v31.4s, v27.s[3]
    srshl   v10.4s, v10.4s, v8.4s   // out 4
    srshl   v11.4s, v11.4s, v8.4s   // out 12
    srshl   v12.4s, v12.4s, v8.4s   // out 20
    srshl   v13.4s, v13.4s, v8.4s   // out 28

    // Store outputs 0, 4, 8, 12, 16, 20, 24, 28 (stride = x8 = 4 * dst_stride_bytes)
    mov     x10, x1
    str     q0,  [x10]
    add     x10, x10, x8
    str     q10, [x10]
    add     x10, x10, x8
    str     q4,  [x10]
    add     x10, x10, x8
    str     q11, [x10]
    add     x10, x10, x8
    str     q1,  [x10]
    add     x10, x10, x8
    str     q12, [x10]
    add     x10, x10, x8
    str     q5,  [x10]
    add     x10, x10, x8
    str     q13, [x10]

    // Outputs 2, 6, 10, 14 and 18, 22, 26, 30 from d[0..7] (v16..v23)
    mov     x9, x13                 // .Ldct32_ev2_mat
    add     x10, x1, x7             // dst + 2 * dst_stride_bytes
    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    str     q0, [x10]
    add     x10, x10, x8
    str     q1, [x10]
    add     x10, x10, x8
    str     q2, [x10]
    add     x10, x10, x8
    str     q3, [x10]
    add     x10, x10, x8

    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    str     q0, [x10]
    add     x10, x10, x8
    str     q1, [x10]
    add     x10, x10, x8
    str     q2, [x10]
    add     x10, x10, x8
    str     q3, [x10]

    add     x0, x0, #8              // src += 4 int16_t
    add     x1, x1, #16             // dst += 4 int32_t
    subs    w3, w3, #4
    b.ne    .Lcol32_loop

    ldp     d8,  d9,  [sp, #256]
    ldp     d10, d11, [sp, #272]
    ldp     d12, d13, [sp, #288]
    add     sp, sp, #304
    ret
    .size svt_fwd_txfm_dct2_size32_col_asm, .-svt_fwd_txfm_dct2_size32_col_asm


// Helper macro for row pass: load 4x4 at [src + lo_off] and [src + hi_off] (stride 128B),
// transpose both, butterfly -> a[0..3] stored at [sp + sp_off], b[0..3] in (b0..b3).
.macro LOAD_BF_ROW4 src, lo_off, hi_off, sp_off, b0, b1, b2, b3
    ldr     q0, [\src, #(\lo_off)]
    ldr     q1, [\src, #(\lo_off + 128)]
    ldr     q2, [\src, #(\lo_off + 256)]
    ldr     q3, [\src, #(\lo_off + 384)]
    TRANSPOSE_4X4_S32 v0, v1, v2, v3, v4, v5, v6, v7

    ldr     q4, [\src, #(\hi_off)]
    ldr     q5, [\src, #(\hi_off + 128)]
    ldr     q6, [\src, #(\hi_off + 256)]
    ldr     q7, [\src, #(\hi_off + 384)]
    TRANSPOSE_4X4_S32 v4, v5, v6, v7, v10, v11, v12, v13

    add     v10.4s, v0.4s, v7.4s
    sub     \b0\().4s, v0.4s, v7.4s
    add     v11.4s, v1.4s, v6.4s
    sub     \b1\().4s, v1.4s, v6.4s
    add     v12.4s, v2.4s, v5.4s
    sub     \b2\().4s, v2.4s, v5.4s
    add     v13.4s, v3.4s, v4.4s
    sub     \b3\().4s, v3.4s, v4.4s
    stp     q10, q11, [sp, #(\sp_off)]
    stp     q12, q13, [sp, #(\sp_off + 32)]
.endm

// Helper macro: transpose (r0, r1, r2, r3) and store to [dst + off], stride 128B.
// r1 and r3 are already loaded & optionally scaled from stack odd[2k], odd[2k+1].
// Uses v0..v7 as scratch.
.macro STORE_ROW_BLOCK4 dst, off, r0, r2, odd_sp_off
    mov     v0.16b, \r0\().16b
    mov     v2.16b, \r2\().16b
    cbz     w4, 1f
    sqrdmulh v4.4s, v0.4s, v9.4s
    sqrdmulh v5.4s, v2.4s, v9.4s
    add     v0.4s, v0.4s, v4.4s
    add     v2.4s, v2.4s, v5.4s
1:
    ldp     q1, q3, [sp, #(\odd_sp_off)]
    TRANSPOSE_4X4_S32 v0, v1, v2, v3, v4, v5, v6, v7
    str     q0, [\dst, #(\off)]
    str     q1, [\dst, #(\off + 128)]
    str     q2, [\dst, #(\off + 256)]
    str     q3, [\dst, #(\off + 384)]
.endm

// ============================================================================
// void svt_fwd_txfm_dct2_size32_row_asm(
//     const int32_t* src,   // x0 (stride = 32 ints = 128 bytes)
//     int32_t* dst,         // x1 (stride = 32 ints = 128 bytes)
//     int shift,            // w2
//     int line,             // w3 (multiple of 4)
//     int scale)            // w4 (0 or NewSqrt2 scale)
//
// Low-spill AArch64 NEON 32-pt DCT-2 row pass, 100% bit-exact with
// fwd_txfm_dct2_size32_row_neon(). Replaces GCC 9.4's 6,632-insn / 412-spill
// intrinsic expansion.
// ============================================================================
    .p2align 5
    .global svt_fwd_txfm_dct2_size32_row_asm
    .hidden svt_fwd_txfm_dct2_size32_row_asm
    .type svt_fwd_txfm_dct2_size32_row_asm, %function
svt_fwd_txfm_dct2_size32_row_asm:
    stp     d8,  d9,  [sp, #-64]!
    stp     d10, d11, [sp, #16]
    stp     d12, d13, [sp, #32]
    stp     d14, d15, [sp, #48]
    sub     sp, sp, #512

    neg     w5, w2                  // -shift
    dup     v8.4s, w5               // v_negshift
    dup     v9.4s, w4               // v_scale
    add     w6, w5, #6              // -shift + 6
    dup     v14.4s, w6              // v_shift_plus6

    adrp    x12, .Ldct32_odd_mat
    add     x12, x12, :lo12:.Ldct32_odd_mat
    adrp    x13, .Ldct32_ev2_mat
    add     x13, x13, :lo12:.Ldct32_ev2_mat
    adrp    x14, .Ldct32_ev48_mat
    add     x14, x14, :lo12:.Ldct32_ev48_mat

    .p2align 4
.Lrow32_loop:
    // Pass 1: Load 4x32 inputs, 4x4 transpose, butterfly -> a[0..15] on [sp, #0..240], b[0..15] in v16..v31
    LOAD_BF_ROW4 x0,  0, 112,   0, v16, v17, v18, v19
    LOAD_BF_ROW4 x0, 16,  96,  64, v20, v21, v22, v23
    LOAD_BF_ROW4 x0, 32,  80, 128, v24, v25, v26, v27
    LOAD_BF_ROW4 x0, 48,  64, 192, v28, v29, v30, v31

    // Pass 2: Compute odd[0..15], srshl, optional scale, store to [sp, #256..496]
    mov     x9, x12
    add     x10, sp, #256
    mov     w11, #4
.Lrow32_odd:
    DOT4_B16 x9
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    cbz     w4, .Lrow32_odd_noscale
    sqrdmulh v4.4s, v0.4s, v9.4s
    sqrdmulh v5.4s, v1.4s, v9.4s
    sqrdmulh v6.4s, v2.4s, v9.4s
    sqrdmulh v7.4s, v3.4s, v9.4s
    add     v0.4s, v0.4s, v4.4s
    add     v1.4s, v1.4s, v5.4s
    add     v2.4s, v2.4s, v6.4s
    add     v3.4s, v3.4s, v7.4s
.Lrow32_odd_noscale:
    stp     q0, q1, [x10], #32
    stp     q2, q3, [x10], #32
    subs    w11, w11, #1
    b.ne    .Lrow32_odd

    // Pass 3: Load a[0..15] into v16..v31
    ldp     q16, q17, [sp, #0]
    ldp     q18, q19, [sp, #32]
    ldp     q20, q21, [sp, #64]
    ldp     q22, q23, [sp, #96]
    ldp     q24, q25, [sp, #128]
    ldp     q26, q27, [sp, #160]
    ldp     q28, q29, [sp, #192]
    ldp     q30, q31, [sp, #224]

    // Butterfly 16 -> c[0..7] in v0..v7, d[0..7] in v16..v23
    add     v0.4s, v16.4s, v31.4s
    sub     v16.4s, v16.4s, v31.4s
    add     v1.4s, v17.4s, v30.4s
    sub     v17.4s, v17.4s, v30.4s
    add     v2.4s, v18.4s, v29.4s
    sub     v18.4s, v18.4s, v29.4s
    add     v3.4s, v19.4s, v28.4s
    sub     v19.4s, v19.4s, v28.4s
    add     v4.4s, v20.4s, v27.4s
    sub     v20.4s, v20.4s, v27.4s
    add     v5.4s, v21.4s, v26.4s
    sub     v21.4s, v21.4s, v26.4s
    add     v6.4s, v22.4s, v25.4s
    sub     v22.4s, v22.4s, v25.4s
    add     v7.4s, v23.4s, v24.4s
    sub     v23.4s, v23.4s, v24.4s

    // Butterfly 8 -> e[0..3] in v24..v27, f[0..3] in v28..v31
    add     v24.4s, v0.4s, v7.4s
    sub     v28.4s, v0.4s, v7.4s
    add     v25.4s, v1.4s, v6.4s
    sub     v29.4s, v1.4s, v6.4s
    add     v26.4s, v2.4s, v5.4s
    sub     v30.4s, v2.4s, v5.4s
    add     v27.4s, v3.4s, v4.4s
    sub     v31.4s, v3.4s, v4.4s

    // Butterfly 4 on e[0..3] (v24..v27) -> g0,g1 (v0,v1), h0,h1 (v2,v3), i0,j0 (v4,v5)
    add     v0.4s, v24.4s, v27.4s
    sub     v2.4s, v24.4s, v27.4s
    add     v1.4s, v25.4s, v26.4s
    sub     v3.4s, v25.4s, v26.4s
    add     v4.4s, v0.4s, v1.4s     // i0
    sub     v5.4s, v0.4s, v1.4s     // j0

    // Compute even[0,2,4,6] (outputs 0,8,16,24) -> v24, v26, v10, v11
    ldr     q6, [x14, #64]          // {83, 35, 35, -83}
    srshl   v24.4s, v4.4s, v14.4s   // even[0] (out 0)
    srshl   v10.4s, v5.4s, v14.4s   // even[4] (out 16)
    mul     v0.4s, v2.4s, v6.s[0]
    mul     v1.4s, v2.4s, v6.s[2]
    mla     v0.4s, v3.4s, v6.s[1]
    mla     v1.4s, v3.4s, v6.s[3]
    srshl   v26.4s, v0.4s, v8.4s    // even[2] (out 8)
    srshl   v11.4s, v1.4s, v8.4s    // even[6] (out 24)

    // Compute even[1,3,5,7] (outputs 4,12,20,28) from f[0..3] (v28..v31) -> v0..v3
    ldp     q4, q5, [x14, #0]
    ldp     q6, q7, [x14, #32]
    mul     v0.4s, v28.4s, v4.s[0]
    mul     v1.4s, v28.4s, v5.s[0]
    mul     v2.4s, v28.4s, v6.s[0]
    mul     v3.4s, v28.4s, v7.s[0]
    mla     v0.4s, v29.4s, v4.s[1]
    mla     v1.4s, v29.4s, v5.s[1]
    mla     v2.4s, v29.4s, v6.s[1]
    mla     v3.4s, v29.4s, v7.s[1]
    mla     v0.4s, v30.4s, v4.s[2]
    mla     v1.4s, v30.4s, v5.s[2]
    mla     v2.4s, v30.4s, v6.s[2]
    mla     v3.4s, v30.4s, v7.s[2]
    mla     v0.4s, v31.4s, v4.s[3]
    mla     v1.4s, v31.4s, v5.s[3]
    mla     v2.4s, v31.4s, v6.s[3]
    mla     v3.4s, v31.4s, v7.s[3]
    srshl   v25.4s, v0.4s, v8.4s    // even[1] (out 4)
    srshl   v27.4s, v1.4s, v8.4s    // even[3] (out 12)
    mov     v28.16b, v10.16b        // even[4] (out 16)
    srshl   v29.4s, v2.4s, v8.4s    // even[5] (out 20)
    mov     v30.16b, v11.16b        // even[6] (out 24)
    srshl   v31.4s, v3.4s, v8.4s    // even[7] (out 28)

    // Group 0: r2[0..3] (outputs 2, 6, 10, 14) from d[0..7] (v16..v23), transpose & store cols 0..15
    mov     x9, x13                 // .Ldct32_ev2_mat
    DOT4_D8 x9, v10, v11, v12, v13
    srshl   v10.4s, v10.4s, v8.4s
    srshl   v11.4s, v11.4s, v8.4s
    srshl   v12.4s, v12.4s, v8.4s
    srshl   v13.4s, v13.4s, v8.4s
    STORE_ROW_BLOCK4 x1,  0, v24, v10, 256
    STORE_ROW_BLOCK4 x1, 16, v25, v11, 288
    STORE_ROW_BLOCK4 x1, 32, v26, v12, 320
    STORE_ROW_BLOCK4 x1, 48, v27, v13, 352

    // Group 1: r2[4..7] (outputs 18, 22, 26, 30) from d[0..7] (v16..v23), transpose & store cols 16..31
    DOT4_D8 x9, v10, v11, v12, v13
    srshl   v10.4s, v10.4s, v8.4s
    srshl   v11.4s, v11.4s, v8.4s
    srshl   v12.4s, v12.4s, v8.4s
    srshl   v13.4s, v13.4s, v8.4s
    STORE_ROW_BLOCK4 x1,  64, v28, v10, 384
    STORE_ROW_BLOCK4 x1,  80, v29, v11, 416
    STORE_ROW_BLOCK4 x1,  96, v30, v12, 448
    STORE_ROW_BLOCK4 x1, 112, v31, v13, 480

    add     x0, x0, #512            // src += 4 * 32 int32_t
    add     x1, x1, #512            // dst += 4 * 32 int32_t
    subs    w3, w3, #4
    b.ne    .Lrow32_loop

    add     sp, sp, #512
    ldp     d14, d15, [sp, #48]
    ldp     d12, d13, [sp, #32]
    ldp     d10, d11, [sp, #16]
    ldp     d8,  d9,  [sp], #64
    ret
    .size svt_fwd_txfm_dct2_size32_row_asm, .-svt_fwd_txfm_dct2_size32_row_asm

// ============================================================================
// void svt_fwd_txfm_dct2_size16_col_asm(
//     const int16_t* src,   // x0
//     int32_t* dst,         // x1
//     int shift,            // w2
//     int line,             // w3 (multiple of 4)
//     int stride)           // w4 (in int16_t elements)
//
// Zero-spill AArch64 NEON 16-pt DCT-2 column pass, 100% bit-exact with
// fwd_txfm_dct2_size16_col_neon(). Reuses .Ldct32_ev2_mat and .Ldct32_ev48_mat.
// ============================================================================
    .p2align 5
    .global svt_fwd_txfm_dct2_size16_col_asm
    .hidden svt_fwd_txfm_dct2_size16_col_asm
    .type svt_fwd_txfm_dct2_size16_col_asm, %function
svt_fwd_txfm_dct2_size16_col_asm:
    stp     d8,  d9,  [sp, #-48]!
    stp     d10, d11, [sp, #16]
    stp     d12, d13, [sp, #32]

    neg     w5, w2                  // -shift
    dup     v8.4s, w5               // v_negshift
    add     w6, w5, #6              // -shift + 6
    dup     v9.4s, w6               // v_shift_plus6

    sxtw    x4, w4
    lsl     x4, x4, #1              // sstride = stride * 2 bytes
    sxtw    x7, w3
    lsl     x7, x7, #2              // dstride = line * 4 bytes

    add     x8, x4, x4, lsl #1      // 3 * sstride
    add     x8, x8, x8, lsl #2      // 15 * sstride

    adrp    x12, .Ldct32_ev2_mat
    add     x12, x12, :lo12:.Ldct32_ev2_mat
    adrp    x13, .Ldct32_ev48_mat
    add     x13, x13, :lo12:.Ldct32_ev48_mat

    .p2align 4
.Lcol16_loop:
    mov     x9, x0                  // top = src
    add     x10, x0, x8             // bot = src + 15 * sstride

    // Load 8 symmetric pairs -> a[0..7] in v24..v31, b[0..7] in v16..v23 (zero spills)
    ldr     d0, [x9]
    add     x9, x9, x4
    ldr     d4, [x10]
    sub     x10, x10, x4
    ldr     d1, [x9]
    add     x9, x9, x4
    ldr     d5, [x10]
    sub     x10, x10, x4
    ldr     d2, [x9]
    add     x9, x9, x4
    ldr     d6, [x10]
    sub     x10, x10, x4
    ldr     d3, [x9]
    add     x9, x9, x4
    ldr     d7, [x10]
    sub     x10, x10, x4
    saddl   v24.4s, v0.4h, v4.4h
    ssubl   v16.4s, v0.4h, v4.4h
    saddl   v25.4s, v1.4h, v5.4h
    ssubl   v17.4s, v1.4h, v5.4h
    saddl   v26.4s, v2.4h, v6.4h
    ssubl   v18.4s, v2.4h, v6.4h
    saddl   v27.4s, v3.4h, v7.4h
    ssubl   v19.4s, v3.4h, v7.4h

    ldr     d0, [x9]
    add     x9, x9, x4
    ldr     d4, [x10]
    sub     x10, x10, x4
    ldr     d1, [x9]
    add     x9, x9, x4
    ldr     d5, [x10]
    sub     x10, x10, x4
    ldr     d2, [x9]
    add     x9, x9, x4
    ldr     d6, [x10]
    sub     x10, x10, x4
    ldr     d3, [x9]
    ldr     d7, [x10]
    saddl   v28.4s, v0.4h, v4.4h
    ssubl   v20.4s, v0.4h, v4.4h
    saddl   v29.4s, v1.4h, v5.4h
    ssubl   v21.4s, v1.4h, v5.4h
    saddl   v30.4s, v2.4h, v6.4h
    ssubl   v22.4s, v2.4h, v6.4h
    saddl   v31.4s, v3.4h, v7.4h
    ssubl   v23.4s, v3.4h, v7.4h

    // Butterfly 8 on a[0..7] (v24..v31) -> c[0..3] in v0..v3, d[0..3] in v24..v27
    add     v0.4s, v24.4s, v31.4s
    sub     v24.4s, v24.4s, v31.4s
    add     v1.4s, v25.4s, v30.4s
    sub     v25.4s, v25.4s, v30.4s
    add     v2.4s, v26.4s, v29.4s
    sub     v26.4s, v26.4s, v29.4s
    add     v3.4s, v27.4s, v28.4s
    sub     v27.4s, v27.4s, v28.4s

    // Butterfly 4 on c[0..3] -> e0,e1 (v4,v5), f0,f1 (v6,v7), g0,h1 (v0,v1)
    add     v4.4s, v0.4s, v3.4s
    sub     v6.4s, v0.4s, v3.4s
    add     v5.4s, v1.4s, v2.4s
    sub     v7.4s, v1.4s, v2.4s
    add     v0.4s, v4.4s, v5.4s     // g0
    sub     v1.4s, v4.4s, v5.4s     // h1

    // even[0,2,4,6] (out 0,4,8,12) -> v28, v29, v30, v31
    ldr     q2, [x13, #64]          // {83, 35, 35, -83}
    srshl   v28.4s, v0.4s, v9.4s    // out 0
    srshl   v30.4s, v1.4s, v9.4s    // out 8
    mul     v3.4s, v6.4s, v2.s[0]
    mul     v4.4s, v6.4s, v2.s[2]
    mla     v3.4s, v7.4s, v2.s[1]
    mla     v4.4s, v7.4s, v2.s[3]
    srshl   v29.4s, v3.4s, v8.4s    // out 4
    srshl   v31.4s, v4.4s, v8.4s    // out 12

    // even[1,3,5,7] (out 2,6,10,14) from d[0..3] (v24..v27) -> v10..v13
    ldp     q4, q5, [x13, #0]
    ldp     q6, q7, [x13, #32]
    mul     v0.4s, v24.4s, v4.s[0]
    mul     v1.4s, v24.4s, v5.s[0]
    mul     v2.4s, v24.4s, v6.s[0]
    mul     v3.4s, v24.4s, v7.s[0]
    mla     v0.4s, v25.4s, v4.s[1]
    mla     v1.4s, v25.4s, v5.s[1]
    mla     v2.4s, v25.4s, v6.s[1]
    mla     v3.4s, v25.4s, v7.s[1]
    mla     v0.4s, v26.4s, v4.s[2]
    mla     v1.4s, v26.4s, v5.s[2]
    mla     v2.4s, v26.4s, v6.s[2]
    mla     v3.4s, v26.4s, v7.s[2]
    mla     v0.4s, v27.4s, v4.s[3]
    mla     v1.4s, v27.4s, v5.s[3]
    mla     v2.4s, v27.4s, v6.s[3]
    mla     v3.4s, v27.4s, v7.s[3]
    srshl   v10.4s, v0.4s, v8.4s    // out 2
    srshl   v11.4s, v1.4s, v8.4s    // out 6
    srshl   v12.4s, v2.4s, v8.4s    // out 10
    srshl   v13.4s, v3.4s, v8.4s    // out 14

    // odd[0..3] (out 1,3,5,7) from b[0..7] (v16..v23) -> v0..v3, store out 0..7
    mov     x9, x12
    mov     x10, x1
    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    str     q28, [x10]
    add     x10, x10, x7
    str     q0,  [x10]
    add     x10, x10, x7
    str     q10, [x10]
    add     x10, x10, x7
    str     q1,  [x10]
    add     x10, x10, x7
    str     q29, [x10]
    add     x10, x10, x7
    str     q2,  [x10]
    add     x10, x10, x7
    str     q11, [x10]
    add     x10, x10, x7
    str     q3,  [x10]
    add     x10, x10, x7

    // odd[4..7] (out 9,11,13,15) from b[0..7] (v16..v23) -> v0..v3, store out 8..15
    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v2.4s, v2.4s, v8.4s
    srshl   v3.4s, v3.4s, v8.4s
    str     q30, [x10]
    add     x10, x10, x7
    str     q0,  [x10]
    add     x10, x10, x7
    str     q12, [x10]
    add     x10, x10, x7
    str     q1,  [x10]
    add     x10, x10, x7
    str     q31, [x10]
    add     x10, x10, x7
    str     q2,  [x10]
    add     x10, x10, x7
    str     q13, [x10]
    add     x10, x10, x7
    str     q3,  [x10]

    add     x0, x0, #8              // src += 4 int16_t
    add     x1, x1, #16             // dst += 4 int32_t
    subs    w3, w3, #4
    b.ne    .Lcol16_loop

    ldp     d12, d13, [sp, #32]
    ldp     d10, d11, [sp, #16]
    ldp     d8,  d9,  [sp], #48
    ret
    .size svt_fwd_txfm_dct2_size16_col_asm, .-svt_fwd_txfm_dct2_size16_col_asm


// Helper macro for 16-pt row pass: optional scale + 4x4 transpose + store (stride 64B)
.macro STORE_ROW16_BLOCK4 dst, off
    cbz     w4, 1f
    sqrdmulh v4.4s, v0.4s, v9.4s
    sqrdmulh v5.4s, v1.4s, v9.4s
    sqrdmulh v6.4s, v2.4s, v9.4s
    sqrdmulh v7.4s, v3.4s, v9.4s
    add     v0.4s, v0.4s, v4.4s
    add     v1.4s, v1.4s, v5.4s
    add     v2.4s, v2.4s, v6.4s
    add     v3.4s, v3.4s, v7.4s
1:
    TRANSPOSE_4X4_S32 v0, v1, v2, v3, v4, v5, v6, v7
    str     q0, [\dst, #(\off)]
    str     q1, [\dst, #(\off + 64)]
    str     q2, [\dst, #(\off + 128)]
    str     q3, [\dst, #(\off + 192)]
.endm

// ============================================================================
// void svt_fwd_txfm_dct2_size16_row_asm(
//     const int32_t* src,   // x0 (stride = 16 ints = 64 bytes)
//     int32_t* dst,         // x1 (stride = 16 ints = 64 bytes)
//     int shift,            // w2
//     int line,             // w3 (multiple of 4)
//     int scale)            // w4 (0 or NewSqrt2 scale)
//
// Zero-spill AArch64 NEON 16-pt DCT-2 row pass, 100% bit-exact with
// fwd_txfm_dct2_size16_row_neon().
// ============================================================================
    .p2align 5
    .global svt_fwd_txfm_dct2_size16_row_asm
    .hidden svt_fwd_txfm_dct2_size16_row_asm
    .type svt_fwd_txfm_dct2_size16_row_asm, %function
svt_fwd_txfm_dct2_size16_row_asm:
    stp     d8,  d9,  [sp, #-64]!
    stp     d10, d11, [sp, #16]
    stp     d12, d13, [sp, #32]
    stp     d14, d15, [sp, #48]

    neg     w5, w2                  // -shift
    dup     v8.4s, w5               // v_negshift
    dup     v9.4s, w4               // v_scale
    add     w6, w5, #6              // -shift + 6
    dup     v14.4s, w6              // v_shift_plus6

    adrp    x12, .Ldct32_ev2_mat
    add     x12, x12, :lo12:.Ldct32_ev2_mat
    adrp    x13, .Ldct32_ev48_mat
    add     x13, x13, :lo12:.Ldct32_ev48_mat

    .p2align 4
.Lrow16_loop:
    // Load cols 0..3 & 12..15, transpose, butterfly -> a[0..3] in v24..v27, b[0..3] in v16..v19
    ldr     q0, [x0, #0]
    ldr     q1, [x0, #64]
    ldr     q2, [x0, #128]
    ldr     q3, [x0, #192]
    TRANSPOSE_4X4_S32 v0, v1, v2, v3, v4, v5, v6, v7
    ldr     q4, [x0, #48]
    ldr     q5, [x0, #112]
    ldr     q6, [x0, #176]
    ldr     q7, [x0, #240]
    TRANSPOSE_4X4_S32 v4, v5, v6, v7, v10, v11, v12, v13
    add     v24.4s, v0.4s, v7.4s
    sub     v16.4s, v0.4s, v7.4s
    add     v25.4s, v1.4s, v6.4s
    sub     v17.4s, v1.4s, v6.4s
    add     v26.4s, v2.4s, v5.4s
    sub     v18.4s, v2.4s, v5.4s
    add     v27.4s, v3.4s, v4.4s
    sub     v19.4s, v3.4s, v4.4s

    // Load cols 4..7 & 8..11, transpose, butterfly -> a[4..7] in v28..v31, b[4..7] in v20..v23
    ldr     q0, [x0, #16]
    ldr     q1, [x0, #80]
    ldr     q2, [x0, #144]
    ldr     q3, [x0, #208]
    TRANSPOSE_4X4_S32 v0, v1, v2, v3, v4, v5, v6, v7
    ldr     q4, [x0, #32]
    ldr     q5, [x0, #96]
    ldr     q6, [x0, #160]
    ldr     q7, [x0, #224]
    TRANSPOSE_4X4_S32 v4, v5, v6, v7, v10, v11, v12, v13
    add     v28.4s, v0.4s, v7.4s
    sub     v20.4s, v0.4s, v7.4s
    add     v29.4s, v1.4s, v6.4s
    sub     v21.4s, v1.4s, v6.4s
    add     v30.4s, v2.4s, v5.4s
    sub     v22.4s, v2.4s, v5.4s
    add     v31.4s, v3.4s, v4.4s
    sub     v23.4s, v3.4s, v4.4s

    // Butterfly 8 on a[0..7] (v24..v31) -> c[0..3] in v0..v3, d[0..3] in v24..v27
    add     v0.4s, v24.4s, v31.4s
    sub     v24.4s, v24.4s, v31.4s
    add     v1.4s, v25.4s, v30.4s
    sub     v25.4s, v25.4s, v30.4s
    add     v2.4s, v26.4s, v29.4s
    sub     v26.4s, v26.4s, v29.4s
    add     v3.4s, v27.4s, v28.4s
    sub     v27.4s, v27.4s, v28.4s

    // Butterfly 4 on c[0..3] -> e0,e1 (v4,v5), f0,f1 (v6,v7), g0,h1 (v0,v1)
    add     v4.4s, v0.4s, v3.4s
    sub     v6.4s, v0.4s, v3.4s
    add     v5.4s, v1.4s, v2.4s
    sub     v7.4s, v1.4s, v2.4s
    add     v0.4s, v4.4s, v5.4s     // g0
    sub     v1.4s, v4.4s, v5.4s     // h1

    // even[0,2,4,6] (out 0,4,8,12) -> v28, v29, v30, v31
    ldr     q2, [x13, #64]          // {83, 35, 35, -83}
    srshl   v28.4s, v0.4s, v14.4s   // out 0
    srshl   v30.4s, v1.4s, v14.4s   // out 8
    mul     v3.4s, v6.4s, v2.s[0]
    mul     v4.4s, v6.4s, v2.s[2]
    mla     v3.4s, v7.4s, v2.s[1]
    mla     v4.4s, v7.4s, v2.s[3]
    srshl   v29.4s, v3.4s, v8.4s    // out 4
    srshl   v31.4s, v4.4s, v8.4s    // out 12

    // even[1,3,5,7] (out 2,6,10,14) from d[0..3] (v24..v27) -> v10..v13
    ldp     q4, q5, [x13, #0]
    ldp     q6, q7, [x13, #32]
    mul     v0.4s, v24.4s, v4.s[0]
    mul     v1.4s, v24.4s, v5.s[0]
    mul     v2.4s, v24.4s, v6.s[0]
    mul     v3.4s, v24.4s, v7.s[0]
    mla     v0.4s, v25.4s, v4.s[1]
    mla     v1.4s, v25.4s, v5.s[1]
    mla     v2.4s, v25.4s, v6.s[1]
    mla     v3.4s, v25.4s, v7.s[1]
    mla     v0.4s, v26.4s, v4.s[2]
    mla     v1.4s, v26.4s, v5.s[2]
    mla     v2.4s, v26.4s, v6.s[2]
    mla     v3.4s, v26.4s, v7.s[2]
    mla     v0.4s, v27.4s, v4.s[3]
    mla     v1.4s, v27.4s, v5.s[3]
    mla     v2.4s, v27.4s, v6.s[3]
    mla     v3.4s, v27.4s, v7.s[3]
    srshl   v10.4s, v0.4s, v8.4s    // out 2
    srshl   v11.4s, v1.4s, v8.4s    // out 6
    srshl   v12.4s, v2.4s, v8.4s    // out 10
    srshl   v13.4s, v3.4s, v8.4s    // out 14

    // odd[0..3] (out 1,3,5,7) -> v0..v3; save v2,v3 into dead v24,v25
    mov     x9, x12
    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v24.4s, v2.4s, v8.4s
    srshl   v25.4s, v3.4s, v8.4s

    mov     v3.16b, v1.16b          // out 3
    mov     v1.16b, v0.16b          // out 1
    mov     v0.16b, v28.16b         // out 0
    mov     v2.16b, v10.16b         // out 2
    STORE_ROW16_BLOCK4 x1, 0

    mov     v0.16b, v29.16b         // out 4
    mov     v1.16b, v24.16b         // out 5
    mov     v2.16b, v11.16b         // out 6
    mov     v3.16b, v25.16b         // out 7
    STORE_ROW16_BLOCK4 x1, 16

    // odd[4..7] (out 9,11,13,15) -> v0..v3
    DOT4_D8 x9, v0, v1, v2, v3
    srshl   v0.4s, v0.4s, v8.4s
    srshl   v1.4s, v1.4s, v8.4s
    srshl   v24.4s, v2.4s, v8.4s
    srshl   v25.4s, v3.4s, v8.4s

    mov     v3.16b, v1.16b          // out 11
    mov     v1.16b, v0.16b          // out 9
    mov     v0.16b, v30.16b         // out 8
    mov     v2.16b, v12.16b         // out 10
    STORE_ROW16_BLOCK4 x1, 32

    mov     v0.16b, v31.16b         // out 12
    mov     v1.16b, v24.16b         // out 13
    mov     v2.16b, v13.16b         // out 14
    mov     v3.16b, v25.16b         // out 15
    STORE_ROW16_BLOCK4 x1, 48

    add     x0, x0, #256            // src += 4 * 16 int32_t
    add     x1, x1, #256            // dst += 4 * 16 int32_t
    subs    w3, w3, #4
    b.ne    .Lrow16_loop

    ldp     d14, d15, [sp, #48]
    ldp     d12, d13, [sp, #32]
    ldp     d10, d11, [sp, #16]
    ldp     d8,  d9,  [sp], #64
    ret
    .size svt_fwd_txfm_dct2_size16_row_asm, .-svt_fwd_txfm_dct2_size16_row_asm

    .section .note.GNU-stack,"",%progbits
