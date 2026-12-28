/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */
#ifndef SVT_AV2_GPU_ME_H
#define SVT_AV2_GPU_ME_H

#include <stdbool.h>
#include <stdint.h>

struct SvtGpuMe;
struct SvtGpuFrame;
struct PictureParentControlSet;
struct MeContext;

typedef struct SvtGpuHme {
    uint32_t mv0, sad0, mv1, sad1;
} SvtGpuHme;

struct SequenceControlSet;
bool             svt_gpu_hme_enabled(const struct SequenceControlSet* scs);
void             svt_gpu_hme_window(struct MeContext* me, int ref, uint16_t dist, int16_t* sw, int16_t* sh);
const SvtGpuHme* svt_gpu_hme_get(struct SvtGpuFrame* f, struct MeContext* me, unsigned ref, unsigned x, unsigned y,
                                 unsigned level, int sw, int sh);
bool svt_gpu_hme_pick(struct SvtGpuFrame* f, const SvtGpuHme* result, struct MeContext* me, unsigned ref, unsigned ix,
                      unsigned iy, unsigned level);

void svt_gpu_submit(struct SvtGpuMe** state, struct PictureParentControlSet* pcs);
void svt_gpu_merge(struct SvtGpuFrame* frame, struct MeContext* me, int ref, uint32_t x, uint32_t y);
void svt_gpu_frame_free(struct SvtGpuFrame** frame);
void svt_gpu_hme_clear(struct SvtGpuMe* g);
void svt_gpu_me_free(struct SvtGpuMe* state);

#endif
