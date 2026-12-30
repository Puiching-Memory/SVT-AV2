/*
 * Copyright (c) 2016, Alliance for Open Media. All rights reserved
 *
 * This source code is subject to the terms of the BSD 2 Clause License and
 * the Alliance for Open Media Patent License 1.0. If the BSD 2 Clause License
 * was not distributed with this source code in the LICENSE file, you can
 * obtain it at https://www.aomedia.org/license/software-license. If the Alliance for Open
 * Media Patent License 1.0 was not distributed with this source code in the
 * PATENTS file, you can obtain it at https://www.aomedia.org/license/patent-license.
 */
#ifndef enc_cdef_h
#define enc_cdef_h

#include "definitions.h"
#include "pcs.h"

#ifdef __cplusplus
extern "C" {
#endif
// Persistent per-thread CDEF frame-apply scratch buffers (grown on demand, freed in CdefContext dctor)
typedef struct CdefFrameScratch {
    uint16_t* srcbuf;
    uint16_t* linebuf[3];
    uint16_t* colbuf[3];
    size_t    linebuf_cap[3];
    size_t    colbuf_cap[3];
} CdefFrameScratch;

// Per-picture 16-bit CDEF shadows (recon + source), persisted on PCS and freed in pcs dctor
void svt_aom_cdef_build_shadows(struct SequenceControlSet* scs, PictureControlSet* pcs);
void svt_aom_cdef_free_shadows(PictureControlSet* pcs);
void svt_aom_cdef_scratch_free(CdefFrameScratch* scratch);

// Per-thread block context (xd)
void* svt_aom_cdef_xd_alloc(void);
void  svt_aom_cdef_xd_free(void* xd);

void svt_av2_cdef_search(struct SequenceControlSet* scs, PictureControlSet* pcs, uint32_t segment_index, void* xd);
void svt_av2_cdef_finish(PictureControlSet* pcs);
void svt_av2_cdef_frame(struct SequenceControlSet* scs, PictureControlSet* pcs, void* xd, CdefFrameScratch* scratch);
#ifdef __cplusplus
}
#endif
#endif // AV1_COMMON_CDEF_H_
