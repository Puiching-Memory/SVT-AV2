/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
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
    .p2align 4
.Ltcq_consts:
    // +0: slot = {0, 1, 2, 3}
    .word 0, 1, 2, 3
    // +16: kRep4Lo
    .byte 0,0,0,0, 1,1,1,1, 2,2,2,2, 3,3,3,3
    // +32: kRep4Hi
    .byte 4,4,4,4, 5,5,5,5, 6,6,6,6, 7,7,7,7
    // +48: kZeroCostByteOffsets
    .byte 0,1,0,1, 16,17,16,17, 0,1,0,1, 16,17,16,17
    // +64: kPairOff
    .byte 0,1,2,3, 0,1,2,3, 4,5,6,7, 4,5,6,7

// Four predecessors contribute to states (0,4,1,5) or (6,2,7,3).
// Each node is {int64_t rdCost, int32_t rate, packed level/id}.
// LD2 separates the cost stream from the packed words during the load.
// Rate products are unsigned. SRSRA implements the signed rounded shift
// of the reference, and strict comparisons preserve tie-breaking.
.macro decide_four_core rz, r_lo, r_hi, first, second, group, from_mem
    ld2     {v16.2d,v17.2d}, [x0], #32
    ld2     {v18.2d,v19.2d}, [x0], #32
.if \from_mem
    ldp     q21, q22, [x4], #32
.endif
    umull   v29.2d, \rz\().2s, v6.2s
    umull2  v30.2d, \rz\().4s, v6.4s
    dup     v25.2d, v3.d[0]
    dup     v26.2d, v4.d[1]
    dup     v27.2d, v4.d[0]
    dup     v28.2d, v3.d[1]
    // Rates 0257 for even and 3164 for odd.
.if \from_mem
    rev64   v22.4s, v22.4s
    uzp1    v17.4s, v17.4s, v19.4s
    ext     v19.16b, v16.16b, v16.16b, #8
    ext     v20.16b, v18.16b, v18.16b, #8
    uzp1    v23.4s, v21.4s, v22.4s
    uzp2    v24.4s, v21.4s, v22.4s
.else
    rev64   v22.4s, \r_hi\().4s
    uzp1    v17.4s, v17.4s, v19.4s
    ext     v19.16b, v16.16b, v16.16b, #8
    ext     v20.16b, v18.16b, v18.16b, #8
    uzp1    v23.4s, \r_lo\().4s, v22.4s
    uzp2    v24.4s, \r_lo\().4s, v22.4s
.endif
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
    cbz     w5, .Lno_eob_\@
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
.Lno_eob_\@:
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
    decide_four_core v0, v21, v22, 0, 64, 0, 1
    decide_four_core v1, v21, v22, 96, 32, 1, 1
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

// ============================================================================
// Fused default-region (scan_hi >= 10, scan_lo > 0, iqmatrix == NULL) diagonal
// trellis loop:
//   uint8x8_t svt_tcq_diag_def_asm(const TcqDiagDefParams* p,
//                                  uint8x16_t zt0, uint8x16_t zt1,
//                                  uint8x8_t orig);
//
// Eliminates per-coefficient bl svt_tcq_decide8, 64B r[0..3] stack spill+load,
// 32B zt stack reload, dead pq->absLevel store, and scan/iqmatrix loads.
// ============================================================================
    .p2align 5
    .global svt_tcq_diag_def_asm
    .hidden svt_tcq_diag_def_asm
    .type svt_tcq_diag_def_asm, %function
svt_tcq_diag_def_asm:
    stp     x29, x30, [sp, #-160]!
    stp     x19, x20, [sp, #16]
    stp     x21, x22, [sp, #32]
    stp     x23, x24, [sp, #48]
    stp     x25, x26, [sp, #64]
    stp     x27, x28, [sp, #80]
    stp     d8,  d9,  [sp, #96]
    stp     d10, d11, [sp, #112]
    stp     d12, d13, [sp, #128]
    stp     d14, d15, [sp, #144]

    mov     x19, x0                 // p
    mov     v8.16b, v0.16b          // zt0 pinned
    mov     v9.16b, v1.16b          // zt1 pinned
    mov     v7.16b, v2.16b          // orig pinned

    adr     x7,  .Llevels
    adr     x14, .Ltcq_consts
    ldr     q10, [x14, #48]         // kZeroCostByteOffsets pinned
    ldr     q11, [x14, #64]         // kPairOff pinned

    ldr     w8,  [x19, #132]        // rdmult (u32)
    dup     v6.4s, w8               // replicated rdmult pinned
    ldr     w5,  [x19, #128]        // try_eob pinned
    ldr     w6,  [x19, #136]        // clamp_level (MAX_VAL_BR_CTX) pinned

    ldr     x20, [x19, #0]          // tcoeff
    ldr     x21, [x19, #40]         // ctx_col
    ldr     x22, [x19, #48]         // lev_new_col
    ldr     x23, [x19, #56]         // prev_st_col
    ldr     x24, [x19, #64]         // trellis_pos
    ldrsw   x25, [x19, #88]         // blk_pos
    ldrsw   x26, [x19, #92]         // blk_pos_inc
    ldr     w27, [x19, #96]         // scan_pos = scan_hi
    ldr     w28, [x19, #100]        // scan_lo
    ldr     x29, [x19, #24]         // base_cost_low_tbl (+bd)
    ldr     x30, [x19, #32]         // mid_cost_tbl

    .p2align 4
.Ltcq_def_loop:
    // 1. abs_tqc & get_qidx (scan_pos > 0)
    ldr     w8,  [x20, x25, lsl #2] // tqc = tcoeff[blk_pos]
    ldr     w10, [x19, #112]        // quant1 = quant[1]
    cmp     w8,  #0
    cneg    w8,  w8, lt             // w8 = abs_tqc
    ldr     w11, [x19, #120]        // q_shift = 16 - log_scale + QUANT_FP_BITS
    smull   x9,  w8, w10            // (int64_t)abs_tqc * quant1
    mov     x12, #1
    lsl     x12, x12, x11           // 1LL << q_shift
    sub     x9,  x9, x12            // + add
    asr     x9,  x9, x11            // >> q_shift
    mov     x10, #1
    cmp     x9,  #1
    csel    x9,  x10, x9, lt
    mov     x10, #32767
    cmp     x9,  x10
    csel    x9,  x10, x9, gt        // w9 = qIdx in [1, 32767]

    // 2. quant_candidates -> lvl in v5, d01 in v3, d23 in v4
    adr     x14, .Ltcq_consts
    ldr     q17, [x14, #0]          // slot = {0,1,2,3}
    dup     v16.4s, w9              // q
    sub     v17.4s, v17.4s, v16.4s  // slot - q
    movi    v18.4s, #3
    and     v17.16b, v17.16b, v18.16b
    add     v16.4s, v16.4s, v17.4s  // qc
    movi    v18.4s, #1
    add     v5.4s,  v16.4s, v18.4s
    sshr    v5.4s,  v5.4s, #1       // lvl = (qc + 1) >> 1 (v5!)

    ldr     w10, [x19, #116]        // dqv = dequant[1]
    ldr     w11, [x19, #124]        // log_scale
    dup     v18.4s, w10             // dqv
    neg     w12, w11                // -log_scale
    sub     w13, w11, #1            // log_scale - 1
    smull   v19.2d,  v16.2s, v18.2s
    smull2  v20.2d,  v16.4s, v18.4s
    dup     v21.4s, w12             // -log_scale
    dup     v22.4s, w13             // log_scale - 1
    srshr   v19.2d,  v19.2d, #3     // QUANT_TABLE_BITS == 3
    srshr   v20.2d,  v20.2d, #3
    xtn     v19.2s,  v19.2d
    xtn2    v19.4s,  v20.2d
    sshl    v19.4s,  v19.4s, v21.4s // dq
    dup     v20.4s, w8              // abs_tqc
    sub     v20.4s, v20.4s, v19.4s  // abs_tqc - dq
    dup     v23.2s, w8              // abs_tqc (lo)
    sshl    v20.4s, v20.4s, v22.4s  // diff
    sshl    v23.2s, v23.2s, v22.2s  // a = abs_tqc << (log_scale - 1)
    smull   v23.2d, v23.2s, v23.2s  // dist0
    smull   v3.2d,  v20.2s, v20.2s
    smull2  v4.2d,  v20.4s, v20.4s
    sub     v3.2d,  v3.2d,  v23.2d
    sub     v4.2d,  v4.2d,  v23.2d
    shl     v3.2d,  v3.2d,  #7      // RDDIV_BITS == 7 (d01 in v3)
    shl     v4.2d,  v4.2d,  #7      // d23 in v4

    // 3. coef = vtbl1_u8(ctx[col], orig) & rate_zero_def -> rz0 (v0), rz1 (v1)
    ldr     d16, [x21]              // ctx[col]
    tbl     v16.8b, {v16.16b}, v7.8b // coef
    movi    v17.8b, #0x0f
    and     v17.8b, v16.8b, v17.8b  // c_lo = coef & 0x0f
    shl     v18.8b, v17.8b, #1
    zip1    v18.16b, v18.16b, v18.16b
    add     v18.16b, v18.16b, v10.16b
    tbl     v18.16b, {v8.16b, v9.16b}, v18.16b
    uxtl    v0.4s,  v18.4h          // rz0
    uxtl2   v1.4s,  v18.8h          // rz1

    // 4. rates_def -> r[0..3] directly in v12..v15, re in v2
    sub     w10, w9, #1
    mov     w11, #4
    cmp     w10, #4
    csel    w10, w11, w10, gt       // base_idx = min(qIdx - 1, 4)

    // eob_ctx = get_lower_levels_ctx_eob (scan_pos > 0)
    ldr     w11, [x19, #104]        // eob_thr1
    ldr     w12, [x19, #108]        // eob_thr2
    mov     w13, #3
    cmp     w27, w12
    mov     w15, #2
    csel    w13, w15, w13, le
    cmp     w27, w11
    mov     w15, #1
    csel    w13, w15, w13, le       // w13 = eob_ctx in {1, 2, 3}

    ldr     x11, [x19, #8]          // block_eob_rate
    ldr     x12, [x19, #16]         // base_eob_cost_tbl
    ldrh    w15, [x11, x27, lsl #1] // block_eob_rate[scan_pos]
    dup     v2.4s, w15
    add     x12, x12, x10, lsl #4   // base_eob_cost_tbl[base_idx] (stride 16)
    ldr     s18, [x12, x13, lsl #2] // 2 x uint16_t
    uaddw   v2.4s, v2.4s, v18.4h    // eob_cost in v2

    // lookup_pairs(base_cost_low_tbl[base_idx][bd], c_lo) -> v12..v15
    add     x11, x10, x10, lsl #2   // base_idx * 5
    add     x11, x29, x11, lsl #5   // + base_idx * 160
    ld1     {v20.16b, v21.16b, v22.16b, v23.16b}, [x11]
    shl     v17.8b, v17.8b, #3      // c_lo << 3
    ldp     q24, q25, [x14, #16]    // kRep4Lo, kRep4Hi
    tbl     v24.16b, {v17.16b}, v24.16b
    tbl     v25.16b, {v17.16b}, v25.16b
    add     v24.16b, v24.16b, v11.16b
    add     v25.16b, v25.16b, v11.16b
    tbl     v24.16b, {v20.16b, v21.16b, v22.16b, v23.16b}, v24.16b
    tbl     v25.16b, {v20.16b, v21.16b, v22.16b, v23.16b}, v25.16b
    uxtl    v12.4s, v24.4h
    uxtl2   v13.4s, v24.8h
    uxtl    v14.4s, v25.4h
    uxtl2   v15.4s, v25.8h

    cmp     w9, #1
    b.le    .Ltcq_def_decide

    // qIdx > 1: add mid_cost_tbl[min(qIdx-1, 10)]
    sub     w10, w9, #1
    mov     w11, #10
    cmp     w10, #10
    csel    w10, w11, w10, gt       // mid_idx
    mov     w11, #56
    umaddl  x11, w10, w11, x30      // mid_cost_tbl + mid_idx * 56
    ldr     s18, [x11]              // mid_eob_cost (2 x u16)
    uaddw   v2.4s, v2.4s, v18.4h
    ld1     {v20.16b, v21.16b, v22.16b, v23.16b}, [x11]
    ushr    v17.8b, v16.8b, #4      // coef >> 4
    shl     v17.8b, v17.8b, #3
    ldp     q24, q25, [x14, #16]
    tbl     v24.16b, {v17.16b}, v24.16b
    tbl     v25.16b, {v17.16b}, v25.16b
    add     v24.16b, v24.16b, v11.16b
    add     v25.16b, v25.16b, v11.16b
    tbl     v24.16b, {v20.16b, v21.16b, v22.16b, v23.16b}, v24.16b
    tbl     v25.16b, {v20.16b, v21.16b, v22.16b, v23.16b}, v25.16b
    uaddw   v12.4s, v12.4s, v24.4h
    uaddw2  v13.4s, v13.4s, v24.8h
    uaddw   v14.4s, v14.4s, v25.4h
    uaddw2  v15.4s, v15.4s, v25.8h

    cmp     w9, #6
    b.lt    .Ltcq_def_decide

    // qIdx >= 6: high-range Golomb cost
    sub     w10, w9, #5             // gol_idx
    cmp     w10, #248
    b.gt    .Ltcq_def_hr_exp
    ldr     x11, [x19, #72]         // kGolombHrLength
    ldr     x12, [x19, #80]         // kGolombShuf
    ldr     d20, [x11, x10]         // zero-extends upper 64b
    and     w13, w9, #3
    add     w15, w9, #3
    and     w15, w15, #3
    lsl     w13, w13, #4
    lsl     w15, w15, #4
    ldr     q21, [x12, x13]
    ldr     q22, [x12, x15]
    tbl     v21.16b, {v20.16b}, v21.16b
    tbl     v22.16b, {v20.16b}, v22.16b
    b       .Ltcq_def_hr_add
.Ltcq_def_hr_exp:
    movi    v20.4s, #17
    shsub   v20.4s, v5.4s, v20.4s
    clz     v20.4s, v20.4s
    movi    v21.4s, #33
    sub     v20.4s, v21.4s, v20.4s
    shl     v20.4s, v20.4s, #10
    uzp1    v21.4s, v20.4s, v20.4s
    uzp2    v22.4s, v20.4s, v20.4s
.Ltcq_def_hr_add:
    add     v2.4s,  v2.4s,  v21.4s
    add     v12.4s, v12.4s, v21.4s
    add     v13.4s, v13.4s, v22.4s
    add     v14.4s, v14.4s, v21.4s
    add     v15.4s, v15.4s, v22.4s

.Ltcq_def_decide:
    // 5. Fused decide8 directly from r[0..3] in v12..v15 (zero stack spill!)
    add     x0, x24, #128           // prev = decision + 8 nodes
    mov     x1, x24                 // out  = decision
    decide_four_core v0, v12, v13, 0,  64, 0, 0
    decide_four_core v1, v14, v15, 96, 32, 1, 0

    ldr     q16, [x7, #64]          // .Lstate level perm
    ldr     d17, [x7, #80]          // .Lstate prevId perm
    dup     v18.8h, w6              // MAX_VAL_BR_CTX
    tbl     v16.16b, {v0.16b,v1.16b}, v16.16b
    tbl     v17.8b,  {v0.16b,v1.16b}, v17.8b
    umin    v16.8h,  v16.8h, v18.8h
    tbl     v0.8b,   {v7.16b}, v17.8b
    cmlt    v19.8b,  v17.8b, #0
    xtn     v16.8b,  v16.8h
    str     d17, [x23]              // prev_st[col]
    orr     v7.8b,   v0.8b, v19.8b  // updated orig stays in v7!
    str     d16, [x22]              // lev_new[col]

    // Step to next coefficient along the diagonal
    add     x25, x25, x26           // blk_pos += blk_pos_inc
    sub     x21, x21, #8            // --col for ctx
    sub     x22, x22, #8            // --col for lev_new
    sub     x23, x23, #8            // --col for prev_st
    sub     x24, x24, #128          // --scan_pos for trellis
    sub     w27, w27, #1
    cmp     w27, w28
    b.ge    .Ltcq_def_loop

    mov     v0.16b, v7.16b          // return updated orig in d0
    ldp     d14, d15, [sp, #144]
    ldp     d12, d13, [sp, #128]
    ldp     d10, d11, [sp, #112]
    ldp     d8,  d9,  [sp, #96]
    ldp     x27, x28, [sp, #80]
    ldp     x25, x26, [sp, #64]
    ldp     x23, x24, [sp, #48]
    ldp     x21, x22, [sp, #32]
    ldp     x19, x20, [sp, #16]
    ldp     x29, x30, [sp], #160
    ret
    .size svt_tcq_diag_def_asm, .-svt_tcq_diag_def_asm

    .section .note.GNU-stack,"",%progbits
