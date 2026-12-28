/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */
#ifndef SVT_AV2_GPU_ME_H
#define SVT_AV2_GPU_ME_H

#include <stdint.h>

struct SvtGpuMe;
struct SvtGpuFrame;
struct PictureParentControlSet;
struct MeContext;

void svt_gpu_submit(struct SvtGpuMe** state, struct PictureParentControlSet* pcs);
void svt_gpu_merge(struct SvtGpuFrame* frame, struct MeContext* me, int ref, uint32_t x, uint32_t y);
void svt_gpu_frame_free(struct SvtGpuFrame** frame);
void svt_gpu_me_free(struct SvtGpuMe* state);

#endif
