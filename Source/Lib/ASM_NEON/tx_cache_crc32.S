/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE.md and PATENTS in the project root.
 */

    .arch armv8-a+crc
    .text
    .p2align 5
    .global av2_tx_cache_hash_crc32
    .hidden av2_tx_cache_hash_crc32
    .type av2_tx_cache_hash_crc32, %function
// Same two independent CRC32C streams and metadata as av2_tx_cache_hash_c.
// x0 points to residuals. Stride and width are in int16_t samples.
av2_tx_cache_hash_crc32:
    mov     w7, #-1
    mov     w8, #0x79b9
    movk    w8, #0x9e37, lsl #16
    mov     x9, #0xa5a5
    movk    x9, #0xa5a5, lsl #16
    orr     x9, x9, x9, lsl #32
    orr     w6, w6, w5, lsl #16
    orr     x6, x6, x4, lsl #32
    mov     w10, w3
    orr     x10, x10, x2, lsl #32
    sub     w1, w1, w2
    sbfiz   x1, x1, #1, #32
    cmp     w3, #0
    b.le    .Lmeta
    cmp     w2, #0
    b.le    .Lmeta
.Lrow:
    mov     w11, w2
    tbz     w11, #2, .Lpair
    ldr     x12, [x0], #8
    subs    w11, w11, #4
    eor     x13, x12, x9
    crc32cx w7, w7, x12
    crc32cx w8, w8, x13
    b.eq    .Lnext
.Lpair:
    ldp     x12, x13, [x0], #16
    subs    w11, w11, #8
    eor     x14, x12, x9
    eor     x15, x13, x9
    crc32cx w7, w7, x12
    crc32cx w8, w8, x14
    crc32cx w7, w7, x13
    crc32cx w8, w8, x15
    b.gt    .Lpair
.Lnext:
    add     x0, x0, x1
    subs    w3, w3, #1
    b.gt    .Lrow
.Lmeta:
    crc32cx w7, w7, x6
    crc32cx w8, w8, x10
    orr     x0, x7, x8, lsl #32
    ret
    .size av2_tx_cache_hash_crc32, .-av2_tx_cache_hash_crc32

    .section .note.GNU-stack,"",%progbits
