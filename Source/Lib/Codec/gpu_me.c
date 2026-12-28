/*
 * SPDX-License-Identifier: BSD-2-Clause
 * See LICENSE and PATENTS in the project root.
 */

#define CL_TARGET_OPENCL_VERSION 120
#include <CL/cl.h>
#include <stdlib.h>
#include <string.h>

#include "gpu_me.h"
#include "aom_dsp_rtcd.h"
#include "pcs.h"
#include "me_context.h"
#include "reference_object.h"
#include "sequence_control_set.h"
#include "svt_log.h"

// One in-order queue per picture-decision worker. Inputs are copied at enqueue
// time so neither the OpenCL implementation nor a recycled picture borrows a
// reference surface. Only the output and completion event live on the PCS.
typedef struct SvtGpuMe {
    cl_context       context;
    cl_command_queue queue;
    cl_kernel        kernel;
    unsigned         level;
    unsigned         submitted;
    bool             trace;
} SvtGpuMe;

typedef struct SvtGpuFrame {
    cl_event  ready;
    uint32_t* best;
    unsigned  width, height, cols, blocks, refs;
    unsigned  search_w, search_h;
    unsigned  tested, changed, mismatch;
    uint64_t  picture;
    int       status;
    bool      trace;
} SvtGpuFrame;

// Each workgroup covers a 16x16 block. Each lane scans several locations
// using full-resolution SAD. The 12 low bits preserve raster order on ties.
static const char me_source[] =
    "#pragma OPENCL EXTENSION cl_arm_integer_dot_product_int8 : enable\n"
    "#pragma OPENCL EXTENSION cl_arm_integer_dot_product_accumulate_int8 : enable\n"
    "__kernel void search(__global const uchar *src, __global const uchar *ref,\n"
    "  __global uint *out, int ss, int rs, int w, int h, int sw, int sh, int base) {\n"
    "  int i=get_group_id(0), lane=get_local_id(0), cols=w/16;\n"
    "  int x=(i%cols)*16, y=(i/cols)*16;\n"
    "  uint best=0xffffffffu; const uchar4 one=(uchar4)(1);\n"
    "  for (int d=lane; d<sw*sh; d+=128) {\n"
    "    int rx=x+d%sw-sw/2, ry=y+d/sw-sh/2;\n"
    "    if (rx<0 || ry<0 || rx>w-16 || ry>h-16) continue;\n"
    "    uint4 sum=(uint4)(0);\n"
    "    #pragma unroll 4\n"
    "    for(int r=0;r<16;r++) {\n"
    "      uchar16 v=abs_diff(vload16(0,src+(y+r)*ss+x), vload16(0,ref+(ry+r)*rs+rx));\n"
    "      sum.x=arm_dot_acc(v.s0123,one,sum.x); sum.y=arm_dot_acc(v.s4567,one,sum.y);\n"
    "      sum.z=arm_dot_acc(v.s89ab,one,sum.z); sum.w=arm_dot_acc(v.scdef,one,sum.w);\n"
    "    }\n"
    "    uint cost=sum.x+sum.y+sum.z+sum.w;\n"
    "    best=min(best,(cost<<12)|(uint)d);\n"
    "  }\n"
    "  __local uint val[128]; val[lane]=best; barrier(CLK_LOCAL_MEM_FENCE);\n"
    "  if(lane<16) { for(int k=1;k<8;k++) best=min(best,val[lane+k*16]); val[lane]=best; }\n"
    "  barrier(CLK_LOCAL_MEM_FENCE);\n"
    "  if(!lane) { for(int k=1;k<16;k++) best=min(best,val[k]); out[base+i]=best; }\n"
    "}\n";

static bool init_gpu(SvtGpuMe* g) {
    cl_platform_id platform;
    cl_device_id   device;
    if (clGetPlatformIDs(1, &platform, NULL) != CL_SUCCESS ||
        clGetDeviceIDs(platform, CL_DEVICE_TYPE_GPU, 1, &device, NULL) != CL_SUCCESS) {
        return false;
    }

    g->context = clCreateContext(NULL, 1, &device, NULL, NULL, NULL);
    if (!g->context) {
        return false;
    }
    g->queue = clCreateCommandQueue(g->context, device, 0, NULL);
    if (!g->queue) {
        return false;
    }

    const char* source  = me_source;
    cl_program  program = clCreateProgramWithSource(g->context, 1, &source, NULL, NULL);
    if (!program) {
        return false;
    }
    if (clBuildProgram(program, 1, &device, NULL, NULL, NULL) == CL_SUCCESS) {
        g->kernel = clCreateKernel(program, "search", NULL);
    } else {
        char log[1024] = {0};
        clGetProgramBuildInfo(program, device, CL_PROGRAM_BUILD_LOG, sizeof(log) - 1, log, NULL);
        SVT_WARN("GPU ME build failed: %s\n", log);
    }
    clReleaseProgram(program);
    if (!g->kernel) {
        return false;
    }

    char name[128] = {0};
    clGetDeviceInfo(device, CL_DEVICE_NAME, sizeof(name) - 1, name, NULL);
    SVT_INFO("GPU ME enabled on %s, level %u\n", name, g->level);
    return true;
}

void svt_gpu_me_free(SvtGpuMe* g) {
    if (!g) {
        return;
    }
    if (g->submitted) {
        SVT_INFO("GPU ME submitted %u frames\n", g->submitted);
    }
    if (g->kernel) {
        clReleaseKernel(g->kernel);
    }
    if (g->queue) {
        clReleaseCommandQueue(g->queue);
    }
    if (g->context) {
        clReleaseContext(g->context);
    }
    free(g);
}

void svt_gpu_frame_free(SvtGpuFrame** slot) {
    SvtGpuFrame* f = *slot;
    if (!f) {
        return;
    }
    if (f->ready) {
        // Also covers skipped pictures and shutdown before the first ME worker.
        clWaitForEvents(1, &f->ready);
        clReleaseEvent(f->ready);
    }
    if (f->trace) {
        SVT_INFO("GPU ME picture %llu refs %u window %ux%u checked %u changed %u mismatch %u\n",
                 (unsigned long long)f->picture,
                 f->refs,
                 f->search_w,
                 f->search_h,
                 f->tested,
                 f->changed,
                 f->mismatch);
    }
    free(f->best);
    free(f);
    *slot = NULL;
}

static cl_mem copy_y(SvtGpuMe* g, PictureBufferDesc* pic, const SvtGpuFrame* f) {
    if (!pic || !pic->y_buffer || pic->width != f->width || pic->height != f->height || pic->y_stride < f->width) {
        return NULL;
    }
    size_t size = (size_t)(f->height - 1) * pic->y_stride + f->width;
    return clCreateBuffer(g->context, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, size, pic->y_buffer, NULL);
}

static bool enqueue_search(SvtGpuMe* g, SvtGpuFrame* f, PictureParentControlSet* pcs) {
    PaReferenceObject* current = pcs->pa_ref_pic_wrapper->object_ptr;
    PictureBufferDesc* src     = current->input_padded_pic;
    const size_t       bytes   = f->blocks * f->refs * sizeof(*f->best);
    const size_t       local   = 128;
    const size_t       global  = local * f->blocks;
    cl_mem             a       = copy_y(g, src, f);
    cl_mem             out     = clCreateBuffer(g->context, CL_MEM_WRITE_ONLY, bytes, NULL, NULL);
    bool               ok      = a && out;
    for (unsigned r = 0; ok && r < f->refs; r++) {
        if (!pcs->ref_pa_pic_ptr_array[r]) {
            ok = false;
            break;
        }
        PaReferenceObject* obj = pcs->ref_pa_pic_ptr_array[r]->object_ptr;
        PictureBufferDesc* ref = obj->input_padded_pic;
        cl_mem             b   = copy_y(g, ref, f);
        if (!b) {
            ok = false;
            break;
        }
        const cl_int args[] = {
            src->y_stride, ref->y_stride, f->width, f->height, f->search_w, f->search_h, r * f->blocks};
        ok = clSetKernelArg(g->kernel, 0, sizeof(a), &a) == CL_SUCCESS &&
            clSetKernelArg(g->kernel, 1, sizeof(b), &b) == CL_SUCCESS &&
            clSetKernelArg(g->kernel, 2, sizeof(out), &out) == CL_SUCCESS;
        for (unsigned i = 0; ok && i < sizeof(args) / sizeof(*args); i++) {
            ok = clSetKernelArg(g->kernel, 3 + i, sizeof(args[i]), args + i) == CL_SUCCESS;
        }
        if (ok) {
            ok = clEnqueueNDRangeKernel(g->queue, g->kernel, 1, NULL, &global, &local, 0, NULL, NULL) == CL_SUCCESS;
        }
        clReleaseMemObject(b);
    }
    if (ok) {
        ok = clEnqueueReadBuffer(g->queue, out, CL_FALSE, 0, bytes, f->best, 0, NULL, &f->ready) == CL_SUCCESS &&
            clFlush(g->queue) == CL_SUCCESS;
    }
    if (a) {
        clReleaseMemObject(a);
    }
    if (out) {
        clReleaseMemObject(out);
    }
    return ok;
}

void svt_gpu_submit(SvtGpuMe** state, PictureParentControlSet* pcs) {
    svt_gpu_frame_free(&pcs->gpu_me_frame);
    if (!pcs->scs->static_config.rk3588_fast || pcs->slice_type == I_SLICE || pcs->frame_resize_enabled ||
        pcs->scs->static_config.resize_mode != RESIZE_NONE || pcs->scs->b64_size != 64 || !pcs->pa_ref_pic_wrapper ||
        !pcs->av2_cm->ref_frames_info.num_total_refs) {
        return;
    }
    if (!*state) {
        const char* level = getenv("SVT_AV2_RK3588_GPU");
        if (!level || (strcmp(level, "1") && strcmp(level, "2"))) {
            return;
        }
        *state = calloc(1, sizeof(**state));
        if (!*state) {
            return;
        }
        (*state)->level = level[0] - '0';
        (*state)->trace = getenv("SVT_AV2_RK3588_GPU_TRACE") != NULL;
        if (!init_gpu(*state)) {
            SVT_WARN("OpenCL ME unavailable, retaining CPU search\n");
            (*state)->level = 0;
        }
    }
    SvtGpuMe* g = *state;
    if (!g->level) {
        return;
    }

    PictureBufferDesc* pic = pcs->enhanced_pic;
    if (pic->width < 16 || pic->height < 16 || pic->width > 8192 || pic->height > 8192) {
        return;
    }
    SvtGpuFrame* f = calloc(1, sizeof(*f));
    if (!f) {
        return;
    }
    f->width    = pic->width;
    f->height   = pic->height;
    f->cols     = f->width / 16;
    f->blocks   = f->cols * (f->height / 16);
    f->refs     = pcs->av2_cm->ref_frames_info.num_total_refs > 1 ? 2 : 1;
    f->search_w = g->level == 1 ? 32 : 48;
    f->search_h = g->level == 1 ? 16 : 32;
    f->picture  = pcs->picture_number;
    f->best     = malloc(f->refs * f->blocks * sizeof(*f->best));
    if (!f->best || !enqueue_search(g, f, pcs)) {
        SVT_WARN("GPU ME submission failed, retaining CPU search\n");
        g->level = 0;
        svt_gpu_frame_free(&f);
        return;
    }
    f->trace = g->trace;
    g->submitted++;
    pcs->gpu_me_frame = f;
}

void svt_gpu_merge(SvtGpuFrame* f, MeContext* me, int ref, uint32_t x, uint32_t y) {
    if ((unsigned)ref >= f->refs || me->me_search_method != SUB_SAD_SEARCH) {
        return;
    }
    // Enqueue precedes the segment FIFO. Independent ME workers may all wait
    // for the same event. Publish completion only after the host read finishes.
    int status = __atomic_load_n(&f->status, __ATOMIC_ACQUIRE);
    if (!status) {
        status = clWaitForEvents(1, &f->ready) == CL_SUCCESS ? 1 : -1;
        __atomic_store_n(&f->status, status, __ATOMIC_RELEASE);
    }
    if (status < 0) {
        return;
    }

    const PictureBufferDesc* p  = me->me_ds_ref_array[ref].picture_ptr;
    const int                ss = me->b64_src_stride, rs = p->y_stride;
    unsigned                 tested = 0, changed = 0, mismatch = 0;
    // CPU stores the sixteen sub-blocks in quadrant order.
    static const uint8_t offset[16] = {0, 1, 4, 5, 2, 3, 6, 7, 8, 9, 12, 13, 10, 11, 14, 15};
    for (unsigned j = 0; j < 4 && y + j * 16 + 16 <= f->height; ++j) {
        for (unsigned i = 0; i < 4 && x + i * 16 + 16 <= f->width; ++i) {
            const unsigned k  = offset[4 * j + i];
            const int      bx = x + i * 16, by = y + j * 16;
            const uint32_t packed = f->best[ref * f->blocks + (by / 16) * f->cols + bx / 16];
            const int      dx     = (int)((packed & 4095) % f->search_w) - (int)f->search_w / 2;
            const int      dy     = (int)((packed & 4095) / f->search_w) - (int)f->search_h / 2;
            const uint32_t mv     = ((uint32_t)dy << 16) | (uint16_t)dx;
            const uint32_t old    = me->p_best_mv16x16[k];
            if (bx + dx < 0 || by + dy < 0 || bx + dx + 16 > (int)f->width || by + dy + 16 > (int)f->height) {
                continue;
            }
            const uint8_t* src       = me->b64_src_ptr + 16 * (j * ss + i);
            const uint8_t* origin    = p->y_buffer + by * rs + bx;
            const uint8_t* candidate = origin + dy * rs + dx;
            if (f->trace) {
                tested++;
                mismatch += svt_nxm_sad_kernel(src, ss, candidate, rs, 16, 16) != (packed >> 12);
            }
            if (old == mv || !me->p_best_sad_16x16[k]) {
                continue;
            }
            // Compare using the CPU's subsampled metric, then require an
            // improvement on all rows too. Keep the old MV on either tie.
            uint32_t sub = svt_nxm_sad_kernel(src, ss * 2, candidate, rs * 2, 8, 16) * 2;
            if (sub >= me->p_best_sad_16x16[k]) {
                continue;
            }
            const uint8_t* incumbent = origin + _MVYT(old) * rs + _MVXT(old);
            if ((packed >> 12) >= svt_nxm_sad_kernel(src, ss, incumbent, rs, 16, 16)) {
                continue;
            }
            me->p_best_sad_16x16[k] = sub;
            me->p_best_mv16x16[k]   = mv;
            changed++;
        }
    }
    if (f->trace) {
        __atomic_fetch_add(&f->tested, tested, __ATOMIC_RELAXED);
        __atomic_fetch_add(&f->changed, changed, __ATOMIC_RELAXED);
        __atomic_fetch_add(&f->mismatch, mismatch, __ATOMIC_RELAXED);
    }
}
