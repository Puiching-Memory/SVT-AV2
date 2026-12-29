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
#include "av2/encoder/pickrst.h"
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
    constexpr int stride = 41, dst_stride = 35;
    std::vector<uint16_t> src(32 * stride);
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
                for (int h : {1, 3, 4, 7, 8, 13}) {
                    for (int w : {1, 3, 4, 6, 8, 11, 16, 21}) {
                        for (int n = 0; n < 8; ++n) {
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
                            std::vector<uint16_t> want(28 * dst_stride, 0xffff);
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

TEST(AvmRestorationNeonTest, SymmetricDualConvolutionMatchesScalar) {
    std::mt19937 rng(916);
    constexpr int stride = 45, dual_stride = 47, dst_stride = 43;
    std::vector<uint16_t> src(36 * stride);
    std::vector<uint16_t> dual(36 * dual_stride);
    int cfg[49][3] = {};
    int cfg2[25][3] = {};
    int16_t coeff[49];
    for (int k = 0; k < 24; ++k) {
        const int dy = k / 7 + 1, dx = k % 7 - 3;
        cfg[2 * k][0] = dy;
        cfg[2 * k][1] = dx;
        cfg[2 * k + 1][0] = -dy;
        cfg[2 * k + 1][1] = -dx;
        cfg[2 * k][2] = cfg[2 * k + 1][2] = k;
    }
    for (int k = 0; k < 24; ++k) {
        cfg2[k][0] = (k % 5) - 2;
        cfg2[k][1] = (k / 5) - 2;
        cfg2[k][2] = 24 + k;
    }
    for (int bd : {8, 10, 12}) {
        for (int pairs : {0, 6, 12, 24}) {
            for (int dual_taps : {0, 4, 12, 24}) {
                for (int center : {0, 1}) {
                    for (int dual_center : {0, 1}) {
                        for (int h : {1, 3, 4, 7, 16}) {
                            for (int w : {1, 3, 4, 7, 8, 15, 24}) {
                                for (auto &x : src)
                                    x = rng() & ((1 << bd) - 1);
                                for (auto &x : dual)
                                    x = rng() & ((1 << bd) - 1);
                                for (auto &x : coeff)
                                    x = static_cast<int>(rng() % 255) - 127;
                                int taps[49][3];
                                int taps2[25][3];
                                std::memcpy(taps, cfg, sizeof(cfg));
                                std::memcpy(taps2, cfg2, sizeof(cfg2));
                                taps[2 * pairs][0] = taps[2 * pairs][1] = 0;
                                taps[2 * pairs][2] = 48;
                                taps2[dual_taps][0] = taps2[dual_taps][1] = 0;
                                taps2[dual_taps][2] = 47;
                                NonsepFilterConfig filter = {};
                                filter.prec_bits = 7 + (pairs + dual_taps) % 5;
                                filter.num_pixels = 2 * pairs + center;
                                filter.num_pixels2 = dual_taps + dual_center;
                                filter.config = taps;
                                filter.config2 = taps2;
                                std::vector<uint16_t> want(28 * dst_stride, 0xffff);
                                auto got = want;
                                av2_convolve_symmetric_dual_highbd_c(
                                    src.data(), stride, dual.data(), dual_stride,
                                    &filter, coeff, want.data(), dst_stride, bd,
                                    6, 6 + h, 7, 7 + w);
                                av2_convolve_symmetric_dual_highbd_neon(
                                    src.data(), stride, dual.data(), dual_stride,
                                    &filter, coeff, got.data(), dst_stride, bd,
                                    6, 6 + h, 7, 7 + w);
                                ASSERT_EQ(want, got)
                                    << bd << " bit, sym " << filter.num_pixels
                                    << ", dual " << filter.num_pixels2
                                    << ", size " << w << "x" << h;
                            }
                        }
                    }
                }
            }
        }
    }
}

TEST(AvmRestorationNeonTest, WienernsStatsBatchMatchesScalar) {
    std::mt19937 rng(917);
    for (int dim : {1, 2, 3, 4, 5, 8, 13, 21, 22, 25}) {
        for (int n : {1, 7, 8, 15, 16, 32, 64, 71}) {
            const int stride = ((n + 15) & ~15) + 8;
            std::vector<int16_t> feat(dim * stride);
            for (auto &x : feat)
                x = static_cast<int16_t>(rng() & 0xffff);
            feat[0] = -32768;
            feat[stride - 1] = 32767;
            std::vector<int64_t> want(dim * dim), got(dim * dim);
            for (int i = 0; i < dim * dim; ++i)
                want[i] = got[i] = static_cast<int64_t>(rng()) - (1LL << 30);
            av2_wienerns_stats_batch_c(want.data(), feat.data(), stride, n, dim);
            av2_wienerns_stats_batch_neon(got.data(), feat.data(), stride, n, dim);
            ASSERT_EQ(want, got) << "dim=" << dim << " n=" << n;
        }
    }
}

TEST(AvmRestorationNeonTest, WienernsGatherFeaturesMatchesScalar) {
    std::mt19937 rng(918);
    constexpr int stride = 40;
    std::vector<uint16_t> dgd(20 * stride), luma(20 * stride);
    for (int trial = 0; trial < 32; ++trial) {
        for (auto &x : dgd) x = rng() & 0xfff;
        for (auto &x : luma) x = rng() & 0xfff;
        WienernsGatherTaps g = {};
        g.num_feat = 1 + (rng() % WIENERNS_TAPS_MAX);
        int off_idx = 0;
        for (int k = 0; k < g.num_feat; ++k) {
            g.num_center[k] = rng() % 4;
            int nd = rng() % 3;
            int nl = (trial & 1) ? (rng() % 3) : 0;
            if (off_idx + nd + nl > WIENERNS_GATHER_MAX_TAPS) {
                nd = nl = 0;
            }
            g.num_dgd[k] = nd;
            g.num_luma[k] = nl;
            for (int t = 0; t < nd + nl; ++t) {
                int r = static_cast<int>(rng() % 7) - 3;
                int c = static_cast<int>(rng() % 7) - 3;
                g.offsets[off_idx++] = r * stride + c;
            }
        }
        const int feat_stride = 24;
        std::vector<int16_t> want(g.num_feat * feat_stride, -12345);
        auto got = want;
        const uint16_t *dgd_p = dgd.data() + 6 * stride + 8;
        const uint16_t *luma_p = (trial & 1) ? (luma.data() + 6 * stride + 8) : nullptr;
        av2_wienerns_gather_features_1x16_c(want.data(), feat_stride, dgd_p, luma_p, &g);
        av2_wienerns_gather_features_1x16_neon(got.data(), feat_stride, dgd_p, luma_p, &g);
        ASSERT_EQ(want, got) << "trial=" << trial;
    }
}
}  // namespace
#endif  // HAVE_NEON
