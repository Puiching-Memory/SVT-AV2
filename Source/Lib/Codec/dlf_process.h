/*
* Copyright(c) 2019 Intel Corporation
*
* This source code is subject to the terms of the BSD 2 Clause License and
* the Alliance for Open Media Patent License 1.0. If the BSD 2 Clause License
* was not distributed with this source code in the LICENSE file, you can
* obtain it at https://www.aomedia.org/license/software-license. If the Alliance for Open
* Media Patent License 1.0 was not distributed with this source code in the
* PATENTS file, you can obtain it at https://www.aomedia.org/license/patent-license.
*/

#ifndef dlf_process_h
#define dlf_process_h

#include "sys_resource_manager.h"
#include "object.h"
#include "pic_buffer_desc.h"
#include "svt_av2_formats.h"

/**************************************
 * Dlf Context
 **************************************/
struct macroblockd;

typedef struct DlfShadowBufs {
    uint16_t* recon[3];
    uint16_t* src[3];
    uint16_t* bak[3];
    size_t    recon_cap[3];
    size_t    src_cap[3];
    size_t    bak_cap[3];
    int       src_stride[3];
    int       src_height[3];
    int       src_load_w[3];
} DlfShadowBufs;

typedef struct DlfContext {
    Fifo* dlf_input_fifo_ptr;
    Fifo* dlf_output_fifo_ptr;
    // Per-thread DLF block context (MACROBLOCKD), allocated once in the ctor.
    struct macroblockd* dlf_xd;
    // Persistent per-thread 16-bit DLF shadow planes (grown on demand, freed in dctor).
    DlfShadowBufs shadows;
} DlfContext;

/**************************************
 * Extern Function Declarations
 **************************************/
SvtErrorType svt_aom_dlf_context_ctor(ThreadContext* thread_ctx, const EncHandle* enc_handle_ptr, int index);

SvtErrorType svt_aom_dlf_kernel_iter(void* context);
void*        svt_aom_dlf_kernel(void* input_ptr);

#endif // EbEntropyCodingProcess_h
