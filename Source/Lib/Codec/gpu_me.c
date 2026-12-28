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
#include "enc_mode_config.h"

// One in-order queue per picture-decision worker. Inputs are copied at enqueue
// time so neither the OpenCL implementation nor a recycled picture borrows a
// reference surface. Only the output and completion event live on the PCS.
enum { HME_CACHE_SIZE = 8 };

typedef struct HmePlane {
    const PictureBufferDesc* pic;
    cl_mem                   data;
} HmePlane;

typedef struct SvtGpuMe {
    cl_context       context;
    cl_command_queue queue;
    cl_kernel        kernel;
    unsigned         level;
    unsigned         submitted;
    bool             trace;
    MeContext*       settings;
    HmePlane         cache[HME_CACHE_SIZE];
    unsigned         next, hits, uploads, bypassed;
} SvtGpuMe;

typedef struct SvtGpuFrame {
    cl_event   ready;
    uint32_t*  best;
    unsigned   width, height, cols, blocks, refs;
    unsigned   search_w, search_h;
    unsigned   tested, changed, mismatch;
    uint64_t   picture;
    int        status;
    bool       trace;
    SvtGpuHme* hme;
    unsigned   taken[2], total[2], late[2];
    cl_event   done[INTER_REFS_PER_FRAME];
    int        complete[INTER_REFS_PER_FRAME];
    int16_t    window[INTER_REFS_PER_FRAME][2];
    bool       refine;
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

// 64 lanes per quadrant. Use the same alternate rows and raster-order tie break as the CPU.
static const char hme_source[] =
    "#pragma OPENCL EXTENSION cl_arm_integer_dot_product_int8 : enable\n"
    "#pragma OPENCL EXTENSION cl_arm_integer_dot_product_accumulate_int8 : enable\n"
    "\n"
    "inline uint4 sad16(uchar16 a, uchar16 b, uint4 sum) {\n"
    "    uchar16 d = abs_diff(a,b);\n"
    "    const uchar4 one = (uchar4)(1);\n"
    "    return (uint4)(arm_dot_acc(d.s0123,one,sum.x),arm_dot_acc(d.s4567,one,sum.y),\n"
    "                   arm_dot_acc(d.s89ab,one,sum.z),arm_dot_acc(d.scdef,one,sum.w));\n"
    "}\n"
    "inline uint reduce_min(uint v, __local uint *scratch, int lane) {\n"
    "    scratch[lane]=v;\n"
    "    barrier(CLK_LOCAL_MEM_FENCE);\n"
    "    if (lane<8) {\n"
    "        for (int j=1;j<8;j++) v=min(v,scratch[lane+8*j]);\n"
    "        scratch[lane]=v;\n"
    "    }\n"
    "    barrier(CLK_LOCAL_MEM_FENCE);\n"
    "    if (lane==0) {\n"
    "        for (int j=1;j<8;j++) v=min(v,scratch[j]);\n"
    "        scratch[0]=v;\n"
    "    }\n"
    "    barrier(CLK_LOCAL_MEM_FENCE);\n"
    "    return scratch[0];\n"
    "}\n"
    "inline uint mv(int x,int y) { return ((uint)y<<16) | ((uint)x & 65535u); }\n"
    "__kernel void hme(__global const uchar *src, __global const uchar *ref,\n"
    "                  __global const uchar *src1, __global const uchar *ref1,\n"
    "                  __global uint4 *output, int ss, int rs, int pad, int w, int h,\n"
    "                  int ss1, int rs1, int pad1, int cols, int sw, int sh, int base) {\n"
    "    int group=get_group_id(0), lane=get_local_id(0), q=group%4, sb=group/4;\n"
    "    int x=(sb%cols)*16, y=(sb/cols)*16;\n"
    "    int rx=max(1-pad,x-((q&1)?0:sw)), ry=max(1-pad,y-((q&2)?0:sh));\n"
    "    int nx=min(sw,w-rx)&~7, ny=min(sh,h-ry);\n"
    "    uint best=0xffffffffu;\n"
    "    for (int idx=lane;idx<nx*ny;idx+=64) {\n"
    "        int r=(ry+idx/nx+pad)*rs+pad+rx+idx%nx;\n"
    "        uint4 sum=(uint4)(0);\n"
    "        #pragma unroll\n"
    "        for (int j=0;j<16;j+=2)\n"
    "            sum=sad16(vload16(0,src+(y+j)*ss+x),vload16(0,ref+r+j*rs),sum);\n"
    "        uint sad=sum.x+sum.y+sum.z+sum.w;\n"
    "        best=min(best,(sad<<16)|(uint)idx);\n"
    "    }\n"
    "    __local uint scratch[64];\n"
    "    best=reduce_min(best,scratch,lane);\n"
    "    int idx=best&65535;\n"
    "    int dx=rx+idx%nx-x, dy=ry+idx/nx-y;\n"
    "    uint4 result=(uint4)(mv(dx*4,dy*4),(best>>16)*2,0,0xffffffffu);\n"
    "#if REFINE\n"
    "    int ax=clamp((x+dx)*2-4,1-pad1,2*w-1);\n"
    "    int ay=clamp((y+dy)*2-1,1-pad1,2*h-1);\n"
    "    int height=min(3,2*h-ay);\n"
    "    if (ax+8<=2*w) {\n"
    "        uint value=0xffffffffu;\n"
    "        if (lane<8*height) {\n"
    "            int r=(ay+lane/8+pad1)*rs1+pad1+ax+lane%8;\n"
    "            uint4 sum=(uint4)(0);\n"
    "            #pragma unroll 4\n"
    "            for (int j=0;j<32;j+=2) {\n"
    "                int s=(2*y+j)*ss1+2*x;\n"
    "                sum=sad16(vload16(0,src1+s),vload16(0,ref1+r+j*rs1),sum);\n"
    "                sum=sad16(vload16(1,src1+s),vload16(1,ref1+r+j*rs1),sum);\n"
    "            }\n"
    "            value=((sum.x+sum.y+sum.z+sum.w)<<8)|(uint)lane;\n"
    "        }\n"
    "        barrier(CLK_LOCAL_MEM_FENCE);\n"
    "        value=reduce_min(value,scratch,lane);\n"
    "        int offset=value&255;\n"
    "        result.z=mv(2*(ax+offset%8-2*x),2*(ay+offset/8-2*y));\n"
    "        result.w=(value>>8)*2;\n"
    "    }\n"
    "#endif\n"
    "    if (lane==0) output[base+group]=result;\n"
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

    const char* source  = g->level >= 3 ? hme_source : me_source;
    cl_program  program = clCreateProgramWithSource(g->context, 1, &source, NULL, NULL);
    if (!program) {
        return false;
    }
    if (clBuildProgram(program, 1, &device, g->level == 4 ? "-DREFINE=1" : "-DREFINE=0", NULL, NULL) == CL_SUCCESS) {
        g->kernel = clCreateKernel(program, g->level >= 3 ? "hme" : "search", NULL);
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

// Picture objects can be recycled at the next mini-GOP. Drop our retained
// handles there. Enqueued commands hold their own OpenCL references.
void svt_gpu_hme_clear(SvtGpuMe* g) {
    if (!g) {
        return;
    }
    for (unsigned i = 0; i < HME_CACHE_SIZE; ++i) {
        if (g->cache[i].data) {
            clReleaseMemObject(g->cache[i].data);
        }
        g->cache[i] = (HmePlane){0};
    }
    g->next = 0;
}

void svt_gpu_me_free(SvtGpuMe* g) {
    if (!g) {
        return;
    }
    svt_gpu_hme_clear(g);
    if (g->trace && g->level >= 3) {
        SVT_INFO("GPU HME low motion %u ref uploads %u reused %u\n", g->bypassed, g->uploads, g->hits);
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
    free(g->settings);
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
    for (unsigned r = 0; r < INTER_REFS_PER_FRAME; ++r) {
        if (f->done[r]) {
            clWaitForEvents(1, &f->done[r]);
            clReleaseEvent(f->done[r]);
        }
    }
    if (f->trace && f->hme) {
        SVT_INFO("GPU HME picture %llu refs %u L0 %u L1 %u total %u %u late %u %u\n",
                 (unsigned long long)f->picture,
                 f->refs,
                 f->taken[0],
                 f->taken[1],
                 f->total[0],
                 f->total[1],
                 f->late[0],
                 f->late[1]);
    } else if (f->trace) {
        SVT_INFO("GPU ME picture %llu refs %u window %ux%u checked %u changed %u mismatch %u\n",
                 (unsigned long long)f->picture,
                 f->refs,
                 f->search_w,
                 f->search_h,
                 f->tested,
                 f->changed,
                 f->mismatch);
    }
    free(f->hme);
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

// For HME use the padded downsampled images that the CPU reads, including the
// exact replicated borders. A complete 64x64 SB maps to 16x16 and 32x32.
static cl_mem copy_plane(SvtGpuMe* g, const PictureBufferDesc* p, unsigned w, unsigned h, unsigned border) {
    if (!p || !p->y_buffer || p->width != w || p->height != h || p->border < border || p->y_stride < w + 2 * border) {
        return NULL;
    }
    size_t size = (size_t)(h + 2 * border - 1) * p->y_stride + w + 2 * border;
    return clCreateBuffer(
        g->context, CL_MEM_READ_ONLY | CL_MEM_COPY_HOST_PTR, size, p->y_buffer - border * (p->y_stride + 1), NULL);
}

// Only cache references, whose last possible TF writer was checked in
// process_pics(). The current source is copied once per submitted picture.
static cl_mem reference_plane(SvtGpuMe* g, const PictureBufferDesc* p, unsigned w, unsigned h) {
    if (!p || p->width != w || p->height != h) {
        return NULL;
    }
    for (unsigned i = 0; i < HME_CACHE_SIZE; ++i) {
        if (g->cache[i].pic == p && clRetainMemObject(g->cache[i].data) == CL_SUCCESS) {
            ++g->hits;
            return g->cache[i].data;
        }
    }
    cl_mem data = copy_plane(g, p, w, h, p->border);
    if (data && clRetainMemObject(data) == CL_SUCCESS) {
        HmePlane* slot = &g->cache[g->next++ % HME_CACHE_SIZE];
        if (slot->data) {
            clReleaseMemObject(slot->data);
        }
        *slot = (HmePlane){p, data};
        ++g->uploads;
    }
    return data;
}

// Sample one luma value per 16x16 full-resolution tile. When both references
// differ by less than one code value on average, let the CPU apply its usual
// zero-motion early exits. This test only routes work and never changes MVs.
static bool low_motion(const PictureParentControlSet* pcs) {
    const PaReferenceObject* obj = pcs->pa_ref_pic_wrapper->object_ptr;
    const PictureBufferDesc* src = obj->sixteenth_downsampled_picture_ptr;
    if (!src || !src->y_buffer || !src->width || !src->height) {
        return true;
    }
    const unsigned threshold = ((src->width + 3u) / 4) * ((src->height + 3u) / 4);
    for (int r = 0; r < 2 && r < pcs->av2_cm->ref_frames_info.num_total_refs; ++r) {
        if (!pcs->ref_pa_pic_ptr_array[r]) {
            return true;
        }
        const PaReferenceObject* refobj = pcs->ref_pa_pic_ptr_array[r]->object_ptr;
        const PictureBufferDesc* ref    = refobj->sixteenth_downsampled_picture_ptr;
        if (!ref || !ref->y_buffer || ref->width != src->width || ref->height != src->height) {
            return true;
        }
        unsigned sum = 0;
        for (unsigned y = 0; y < src->height; y += 4) {
            const uint8_t* a = src->y_buffer + y * src->y_stride;
            const uint8_t* b = ref->y_buffer + y * ref->y_stride;
            for (unsigned x = 0; x < src->width; x += 4) {
                sum += abs((int)a[x] - b[x]);
            }
            if (sum >= threshold) {
                return false;
            }
        }
    }
    return true;
}

static bool enqueue_hme(SvtGpuMe* g, SvtGpuFrame* f, PictureParentControlSet* pcs) {
    const bool         refine = g->level == 4;
    const unsigned     w = f->width / 4, h = f->height / 4;
    const size_t       bytes = (size_t)f->blocks * 4 * f->refs * sizeof(*f->hme);
    const size_t       local = 64, global = f->blocks * 4 * local;
    PaReferenceObject* cur  = pcs->pa_ref_pic_wrapper->object_ptr;
    PictureBufferDesc* src  = cur->sixteenth_downsampled_picture_ptr;
    PictureBufferDesc* src1 = cur->quarter_downsampled_picture_ptr;
    cl_mem             a    = copy_plane(g, src, w, h, 0);
    cl_mem             a1   = refine ? copy_plane(g, src1, w * 2, h * 2, 0) : NULL;
    cl_mem             out  = clCreateBuffer(g->context, CL_MEM_WRITE_ONLY, bytes, NULL, NULL);
    bool               ok   = a && out && (!refine || a1);
    for (unsigned r = 0; ok && r < f->refs; ++r) {
        if (!pcs->ref_pa_pic_ptr_array[r]) {
            ok = false;
            break;
        }
        PaReferenceObject* obj  = pcs->ref_pa_pic_ptr_array[r]->object_ptr;
        PictureBufferDesc* ref  = obj->sixteenth_downsampled_picture_ptr;
        PictureBufferDesc* ref1 = obj->quarter_downsampled_picture_ptr;
        const uint16_t     dist = (uint16_t)ABS((int64_t)pcs->picture_number - (int64_t)obj->picture_number);
        int16_t            sw, sh;
        svt_gpu_hme_window(g->settings, r, dist, &sw, &sh);
        if (sw <= 0 || sh <= 0 || (sw & 7) || (unsigned)sw * sh > 65535 || !ref || (refine && !ref1)) {
            ok = false;
            break;
        }
        f->window[r][0]       = sw;
        f->window[r][1]       = sh;
        cl_mem b              = reference_plane(g, ref, w, h);
        cl_mem b1             = refine ? reference_plane(g, ref1, w * 2, h * 2) : NULL;
        ok                    = b && ref->border >= 16 && (!refine || (b1 && ref1->border >= 32));
        const cl_mem inputs[] = {a, b, refine ? a1 : a, refine ? b1 : b, out};
        const cl_int params[] = {src->y_stride,
                                 ref->y_stride,
                                 ref->border,
                                 w,
                                 h,
                                 refine ? src1->y_stride : 0,
                                 refine ? ref1->y_stride : 0,
                                 refine ? ref1->border : 0,
                                 f->cols,
                                 sw,
                                 sh,
                                 r * f->blocks * 4};
        for (unsigned i = 0; ok && i < 5; ++i) {
            ok = clSetKernelArg(g->kernel, i, sizeof(inputs[i]), inputs + i) == CL_SUCCESS;
        }
        for (unsigned i = 0; ok && i < sizeof(params) / sizeof(*params); ++i) {
            ok = clSetKernelArg(g->kernel, 5 + i, sizeof(params[i]), params + i) == CL_SUCCESS;
        }
        if (ok) {
            ok = clEnqueueNDRangeKernel(g->queue, g->kernel, 1, NULL, &global, &local, 0, NULL, NULL) == CL_SUCCESS;
        }
        if (ok) {
            const size_t chunk = bytes / f->refs;
            ok                 = clEnqueueReadBuffer(
                     g->queue, out, CL_FALSE, r * chunk, chunk, f->hme + r * f->blocks * 4, 0, NULL, &f->done[r]) ==
                CL_SUCCESS;
        }
        if (b) {
            clReleaseMemObject(b);
        }
        if (b1) {
            clReleaseMemObject(b1);
        }
    }
    if (ok) {
        ok = clFlush(g->queue) == CL_SUCCESS;
    }
    if (a) {
        clReleaseMemObject(a);
    }
    if (a1) {
        clReleaseMemObject(a1);
    }
    if (out) {
        clReleaseMemObject(out);
    }
    return ok;
}

static bool gpu_wait(SvtGpuFrame* f) {
    int status = __atomic_load_n(&f->status, __ATOMIC_ACQUIRE);
    if (!status) {
        status = clWaitForEvents(1, &f->ready) == CL_SUCCESS ? 1 : -1;
        __atomic_store_n(&f->status, status, __ATOMIC_RELEASE);
    }
    return status > 0;
}

static bool hme_ready(SvtGpuFrame* f, unsigned r) {
    // Do not hold an ME worker for an unfinished search. The wait below
    // synchronizes the host read only after the event reports completion.
    int state = __atomic_load_n(&f->complete[r], __ATOMIC_ACQUIRE);
    if (!state) {
        cl_int status;
        if (clGetEventInfo(f->done[r], CL_EVENT_COMMAND_EXECUTION_STATUS, sizeof(status), &status, NULL) !=
                CL_SUCCESS ||
            status != CL_COMPLETE) {
            return false;
        }
        if (clWaitForEvents(1, &f->done[r]) != CL_SUCCESS) {
            return false;
        }
        __atomic_store_n(&f->complete[r], 1, __ATOMIC_RELEASE);
    }
    return true;
}

const SvtGpuHme* svt_gpu_hme_get(SvtGpuFrame* f, MeContext* me, unsigned r, unsigned x, unsigned y, unsigned level,
                                 int sw, int sh) {
    if (f->trace && f->hme) {
        __atomic_fetch_add(&f->total[level], 4, __ATOMIC_RELAXED);
    }
    if (!f->hme || me->me_type != ME_OPEN_LOOP || r >= f->refs || me->hme_search_method != SUB_SAD_SEARCH ||
        me->b64_width != 64 || me->b64_height != 64 || me->num_hme_sa_w != 2 || me->num_hme_sa_h != 2 ||
        x / 64 >= f->cols || y / 64 >= f->height / 64) {
        return NULL;
    }
    if (!level && (sw != f->window[r][0] || sh != f->window[r][1])) {
        return NULL;
    }
    if (level && (!f->refine || sw != 8 || sh != 3)) {
        return NULL;
    }
    if (!hme_ready(f, r)) {
        if (f->trace) {
            __atomic_fetch_add(&f->late[level], 4, __ATOMIC_RELAXED);
        }
        return NULL;
    }
    return f->hme + 4 * (r * f->blocks + (y / 64) * f->cols + x / 64);
}

bool svt_gpu_hme_pick(SvtGpuFrame* f, const SvtGpuHme* result, MeContext* me, unsigned ref, unsigned ix, unsigned iy,
                      unsigned level) {
    const SvtGpuHme* b = result + iy * 2 + ix;
    // Pre-HME can replace the weakest coarse quadrant after L0. CPU must
    // refine it if the new centre differs from the GPU refinement seed.
    if (level &&
        (b->sad1 == UINT32_MAX || me->x_hme_level0_search_center[ref][ix][iy] != _MVXT(b->mv0) ||
         me->y_hme_level0_search_center[ref][ix][iy] != _MVYT(b->mv0))) {
        return false;
    }
    if (f->trace) {
        __atomic_fetch_add(&f->taken[level], 1, __ATOMIC_RELAXED);
    }
    if (level) {
        me->x_hme_level1_search_center[ref][ix][iy] = _MVXT(b->mv1);
        me->y_hme_level1_search_center[ref][ix][iy] = _MVYT(b->mv1);
        me->hme_level1_sad[ref][ix][iy]             = b->sad1;
    } else {
        me->x_hme_level0_search_center[ref][ix][iy] = _MVXT(b->mv0);
        me->y_hme_level0_search_center[ref][ix][iy] = _MVYT(b->mv0);
        me->hme_level0_sad[ref][ix][iy]             = b->sad0;
    }
    return true;
}

bool svt_gpu_hme_enabled(const SequenceControlSet* scs) {
    if (!scs->static_config.rk3588_fast) {
        return false;
    }
    const char* level = getenv("SVT_AV2_RK3588_GPU");
    return level && (!strcmp(level, "3") || !strcmp(level, "4"));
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
        if (!level || level[0] < '1' || level[0] > '4' || level[1]) {
            return;
        }
        *state = calloc(1, sizeof(**state));
        if (!*state) {
            return;
        }
        (*state)->level = level[0] - '0';
        (*state)->trace = getenv("SVT_AV2_RK3588_GPU_TRACE") != NULL;
    }
    SvtGpuMe* g = *state;
    if (!g->level) {
        return;
    }

    PictureBufferDesc* pic = pcs->enhanced_pic;
    if (pic->width < 16 || pic->height < 16 || pic->width > 8192 || pic->height > 8192) {
        return;
    }
    if (g->level >= 3 && low_motion(pcs)) {
        ++g->bypassed;
        return;
    }
    if (!g->kernel && !init_gpu(g)) {
        SVT_WARN("OpenCL ME unavailable, retaining CPU search\n");
        g->level = 0;
        return;
    }
    SvtGpuFrame* f = calloc(1, sizeof(*f));
    if (!f) {
        return;
    }
    f->width   = pic->width;
    f->height  = pic->height;
    f->picture = pcs->picture_number;
    bool ok;
    if (g->level >= 3) {
        if (!g->settings) {
            g->settings = calloc(1, sizeof(*g->settings));
        }
        if (!g->settings || !pcs->enable_hme_flag || !pcs->enable_hme_level0_flag || pic->width < 128 ||
            pic->height < 128 || (pic->width & 3) || (pic->height & 3)) {
            free(f);
            return;
        }
        svt_aom_sig_deriv_me(pcs->scs, pcs, g->settings);
        if (g->settings->reduce_hme_l0_sr_th_min || g->settings->reduce_hme_l0_sr_th_max ||
            g->settings->num_hme_sa_w != 2 || g->settings->num_hme_sa_h != 2 ||
            g->settings->hme_search_method != SUB_SAD_SEARCH) {
            free(f);
            return;
        }

        f->cols   = f->width / 64;
        f->blocks = f->cols * (f->height / 64);
        f->refs   = pcs->av2_cm->ref_frames_info.num_total_refs;
        if (f->refs > 2) {
            f->refs = 2;
        }
        f->refine = g->level == 4;
        f->hme    = calloc(f->blocks * f->refs * 4, sizeof(*f->hme));
        ok        = f->refs <= INTER_REFS_PER_FRAME && f->hme && enqueue_hme(g, f, pcs);
    } else {
        f->cols     = f->width / 16;
        f->blocks   = f->cols * (f->height / 16);
        f->refs     = pcs->av2_cm->ref_frames_info.num_total_refs > 1 ? 2 : 1;
        f->search_w = g->level == 1 ? 32 : 48;
        f->search_h = g->level == 1 ? 16 : 32;
        f->best     = malloc(f->refs * f->blocks * sizeof(*f->best));
        ok          = f->best && enqueue_search(g, f, pcs);
    }
    if (!ok) {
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
    if (f->hme || (unsigned)ref >= f->refs || me->me_search_method != SUB_SAD_SEARCH || !gpu_wait(f)) {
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
