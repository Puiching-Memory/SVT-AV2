/*
 * This source code is subject to the terms of the BSD 3-Clause Clear License
 * and the Alliance for Open Media Patent License 1.0. See the LICENSE and
 * PATENTS files in the root of the source tree.
 */

#if HAVE_NEON
#include <cstdint>
#include <cstring>
#include <random>
#include <vector>
#include "gtest/gtest.h"

#include "av2/common/gdf_block.h"
#include "common_dsp_rtcd.h"
#include "config/av2_rtcd.h"

namespace {
TEST(AvmRestorationNeonTest, GdfMatchesScalar) {
    std::mt19937 rng(941);
    constexpr int stride = 157, lap_stride = 137, cls_stride = 73,
                  dst_stride = 139;
    constexpr int height = 13;
    std::vector<uint16_t> rec(stride * (height + 12));
    std::vector<uint32_t> cls(cls_stride * ((height + 1) / 2));
    std::vector<uint16_t> gradients(GDF_NET_INP_GRD_NUM * lap_stride *
                                    ((height + 1) / 2));
    uint16_t *lap[GDF_NET_INP_GRD_NUM];
    for (int i = 0; i < GDF_NET_INP_GRD_NUM; ++i)
        lap[i] = gradients.data() + i * lap_stride * ((height + 1) / 2);

    for (int bd : {8, 10}) {
        for (int w : {4, 8, 14, 24, 120, 128}) {
            for (auto &x : rec)
                x = rng() & ((1 << bd) - 1);
            for (auto &x : gradients)
                x = rng() & 0xffff;
            for (auto &x : cls)
                x = rng() % GDF_TRAIN_CLS_NUM;
            for (int ref = 0; ref <= GDF_TRAIN_REFDST_NUM; ++ref) {
                for (int qp = 0; qp < GDF_TRAIN_QP_NUM; ++qp) {
                    std::vector<int16_t> want(dst_stride * (height + 1), -999);
                    auto got = want;
                    auto apply = [&](decltype(&gdf_inference_unit_c) fn,
                                     int16_t *out) {
                        fn(2,
                           2 + height,
                           6,
                           6 + w,
                           qp,
                           rec.data() + 6 * stride + 7,
                           stride,
                           lap,
                           lap_stride,
                           cls.data(),
                           cls_stride,
                           out + 1,
                           dst_stride,
                           10 - bd,
                           ref);
                    };
                    apply(gdf_inference_unit_c, want.data());
                    apply(gdf_inference_unit_neon, got.data());
                    ASSERT_EQ(want, got) << bd << " bit, width " << w << ", qp "
                                         << qp << ", ref " << ref;
                }
            }
        }
    }
}

TEST(AvmRestorationNeonTest, SymmetricConvolutionMatchesScalar) {
    std::mt19937 rng(915);
    constexpr int stride = 29, dst_stride = 19;
    std::vector<uint16_t> src(24 * stride);
    int cfg[49][3] = {};
    int16_t coeff[25];
    for (int k = 0; k < 24; ++k) {
        const int dy = k / 7 + 1, dx = k % 7 - 3;
        cfg[2 * k][0] = dy;
        cfg[2 * k][1] = dx;
        cfg[2 * k + 1][0] = -dy;
        cfg[2 * k + 1][1] = -dx;
        cfg[2 * k][2] = cfg[2 * k + 1][2] = 23 - k;
    }
    for (int bd : {8, 10, 12}) {
        for (int pairs : {6, 12, 16, 24}) {
            for (int center : {0, 1}) {
                for (int h : {4, 8}) {
                    for (int w : {4, 6, 8}) {
                        for (int n = 0; n < 32; ++n) {
                            for (auto &x : src)
                                x = rng() & ((1 << bd) - 1);
                            for (auto &x : coeff)
                                x = static_cast<int>(rng() % 255) - 127;
                            int taps[49][3];
                            std::memcpy(taps, cfg, sizeof(cfg));
                            taps[2 * pairs][0] = taps[2 * pairs][1] = 0;
                            taps[2 * pairs][2] = 24;
                            NonsepFilterConfig filter = {};
                            filter.prec_bits = 6 + n % 7;
                            filter.num_pixels = 2 * pairs + center;
                            filter.config = taps;
                            std::vector<uint16_t> want(16 * dst_stride, 0xffff);
                            auto got = want;
                            av2_convolve_symmetric_highbd_c(src.data(),
                                                            stride,
                                                            &filter,
                                                            coeff,
                                                            want.data(),
                                                            dst_stride,
                                                            bd,
                                                            6,
                                                            6 + h,
                                                            7,
                                                            7 + w);
                            av2_convolve_symmetric_highbd_neon(src.data(),
                                                               stride,
                                                               &filter,
                                                               coeff,
                                                               got.data(),
                                                               dst_stride,
                                                               bd,
                                                               6,
                                                               6 + h,
                                                               7,
                                                               7 + w);
                            ASSERT_EQ(want, got)
                                << bd << " bit, taps " << filter.num_pixels
                                << ", size " << w << "x" << h;
                        }
                    }
                }
            }
        }
    }
}
}  // namespace
#endif  // HAVE_NEON
