/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE.md and PATENTS in the project root.
 */

    .text
    .p2align 4
.Llevels:
    .byte 0,1,2,3, 0,1,2,3, 12,13,14,15, 12,13,14,15
    .byte 8,9,10,11, 8,9,10,11, 4,5,6,7, 4,5,6,7
.Lids:
    .byte 0,0,0,0, 0,0,0,1, 0,0,0,2, 0,0,0,3
    .byte 0,0,0,4, 0,0,0,5, 0,0,0,6, 0,0,0,7
.Lstate:
    .byte 0,1,8,9,20,21,28,29,4,5,12,13,16,17,24,25
    .byte 3,11,23,31,7,15,19,27

// Four predecessors contribute to states (0,4,1,5) or (6,2,7,3).
// Each node is {int64_t rdCost, int32_t rate, packed level/id}.
// LD2 separates the cost stream from the packed words during the load.
// Rate products are unsigned. SRSRA implements the signed rounded shift
// of the reference, and strict comparisons preserve tie-breaking.
.macro decide_four rz, first, second, group
    ld2     {v16.2d,v17.2d}, [x0], #32
    ld2     {v18.2d,v19.2d}, [x0], #32
    ldp     q21, q22, [x4], #32
    umull   v29.2d, \rz\().2s, v6.2s
    umull2  v30.2d, \rz\().4s, v6.4s
    dup     v25.2d, v3.d[0]
    dup     v26.2d, v4.d[1]
    dup     v27.2d, v4.d[0]
    dup     v28.2d, v3.d[1]
    // Rates 0257 for even and 3164 for odd.
    rev64   v22.4s, v22.4s
    uzp1    v17.4s, v17.4s, v19.4s
    ext     v19.16b, v16.16b, v16.16b, #8
    ext     v20.16b, v18.16b, v18.16b, #8
    uzp1    v23.4s, v21.4s, v22.4s
    uzp2    v24.4s, v21.4s, v22.4s
    add     v25.2d, v25.2d, v16.2d
    add     v26.2d, v26.2d, v18.2d
    rev64   v24.4s, v24.4s
    umull   v21.2d, v23.2s, v6.2s
    umull2  v22.2d, v23.4s, v6.4s
    srsra   v16.2d, v29.2d, #9
    srsra   v18.2d, v30.2d, #9
    add     v27.2d, v27.2d, v19.2d
    add     v28.2d, v28.2d, v20.2d
    umull   v19.2d, v24.2s, v6.2s
    umull2  v20.2d, v24.4s, v6.4s
    srsra   v25.2d, v21.2d, #9
    srsra   v26.2d, v22.2d, #9
    ldp     q21, q22, [x7]
    ldr     q31, [x7, #(32 + 16 * \group)]
    srsra   v27.2d, v19.2d, #9
    srsra   v28.2d, v20.2d, #9
    cmgt    v29.2d, v25.2d, v16.2d
    cmgt    v30.2d, v26.2d, v18.2d
    tbl     v21.16b, {v5.16b}, v21.16b
    tbl     v22.16b, {v5.16b}, v22.16b
    bit     v25.16b, v16.16b, v29.16b
    bit     v26.16b, v18.16b, v30.16b
    uzp1    v29.4s, v29.4s, v30.4s
    rev64   v20.4s, v17.4s
    rev64   v18.4s, v31.4s
    cmgt    v16.2d, v25.2d, v27.2d
    cmgt    v30.2d, v26.2d, v28.2d
    bic     v21.16b, v21.16b, v29.16b
    bit     v23.16b, \rz\().16b, v29.16b
    orr     v22.16b, v22.16b, v18.16b
    orr     v21.16b, v21.16b, v31.16b
    bit     v25.16b, v27.16b, v16.16b
    bit     v26.16b, v28.16b, v30.16b
    uzp1    v16.4s, v16.4s, v30.4s
    bit     v17.16b, v20.16b, v16.16b
    bit     v23.16b, v24.16b, v16.16b
    bit     v21.16b, v22.16b, v16.16b
    add     v23.4s, v23.4s, v17.4s
.if \group == 0
    cbz     w5, .Lno_eob
    // A fresh EOB can start only in states 0 and 4.
    zip1    v27.2d, v3.2d, v4.2d
    umull   v28.2d, v2.2s, v6.2s
    uzp1    v29.4s, v5.4s, v5.4s
    orr     v29.4s, #255, lsl #24
    srsra   v27.2d, v28.2d, #9
    cmgt    v28.2d, v25.2d, v27.2d
    bit     v25.16b, v27.16b, v28.16b
    xtn     v28.2s, v28.2d
    bit     v23.16b, v2.16b, v28.16b
    bit     v21.16b, v29.16b, v28.16b
.Lno_eob:
.endif
    // The zero-rate register now holds the packed decisions for the
    // context update, avoiding a second pass over the trellis.
    mov     \rz\().16b, v21.16b
    zip1    v17.4s, v23.4s, v21.4s
    zip2    v18.4s, v23.4s, v21.4s
    zip1    v19.2d, v25.2d, v17.2d
    zip1    v20.2d, v26.2d, v18.2d
    zip2    v21.2d, v25.2d, v17.2d
    zip2    v22.2d, v26.2d, v18.2d
    stp     q19, q20, [x1, #\first]
    stp     q21, q22, [x1, #\second]
.endm

// x0 prev, x1 out, x2 levels, x3 predecessor ids, x4 rates, w5 try_eob,
// w6 level clamp. v0/v1 zero rates, d2 EOB rates, v3/v4 distortions,
// v5 levels, d6 replicated rdmult, d7 previous mapping. Return new mapping.
    .p2align 5
    .global svt_tcq_decide8
    .hidden svt_tcq_decide8
    .type svt_tcq_decide8, %function
svt_tcq_decide8:
    adr     x7, .Llevels
    dup     v6.2d, v6.d[0]
    decide_four v0, 0, 64, 0
    decide_four v1, 96, 32, 1
    ldr     q16, [x7, #64]
    ldr     d17, [x7, #80]
    dup     v18.8h, w6
    tbl     v16.16b, {v0.16b,v1.16b}, v16.16b
    tbl     v17.8b, {v0.16b,v1.16b}, v17.8b
    umin    v16.8h, v16.8h, v18.8h
    tbl     v0.8b, {v7.16b}, v17.8b
    cmlt    v19.8b, v17.8b, #0
    xtn     v16.8b, v16.8h
    str     d17, [x3]
    orr     v0.8b, v0.8b, v19.8b
    str     d16, [x2]
    ret
    .size svt_tcq_decide8, .-svt_tcq_decide8

    .section .note.GNU-stack,"",%progbits
