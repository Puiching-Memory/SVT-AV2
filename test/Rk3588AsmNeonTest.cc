/*
 * Copyright (c) 2026, Alliance for Open Media. All rights reserved.
 *
 * This source code is subject to the terms of the BSD 2 Clause License and
 * the Alliance for Open Media Patent License 1.0. If the BSD 2 Clause License
 * was not distributed with this source code in the LICENSE file, you can
 * obtain it at https://www.aomedia.org/license/software-license. If the Alliance
 * for Open Media Patent License 1.0 was not distributed with this source code in
 * the PATENTS file, you can obtain it at https://www.aomedia.org/license/patent-license.
 */

#if HAVE_NEON
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <random>
#include <vector>

#include "gtest/gtest.h"

#include "aom_dsp_rtcd.h"
#include "av2/common/av2_txfm.h"
#include "av2/common/blockd.h"
#include "av2/common/common_data.h"
#include "av2/common/filter.h"
#include "av2/common/gdf_block.h"
#include "av2/common/scan.h"
#include "common_dsp_rtcd.h"
#include "compute_sad_c.h"
#include "config/av2_rtcd.h"
#include "config/avm_dsp_rtcd.h"
#include "inter_prediction.h"

namespace {

static bool is_valid_tx_combo(TX_SIZE tx_size, PRIMARY_TX_TYPE tx_type) {
    const int w = tx_size_wide[tx_size];
    const int h = tx_size_high[tx_size];
    const int row_1d = g_hor_tx_type[tx_type];
    const int col_1d = g_ver_tx_type[tx_type];
    if (w == 64 && row_1d != DCT2)
        return false;
    if (h == 64 && col_1d != DCT2)
        return false;
    if (w == 32 && row_1d != DCT2 && row_1d != IDT)
        return false;
    if (h == 32 && col_1d != DCT2 && col_1d != IDT)
        return false;
    return true;
}

TEST(Rk3588AsmNeonTest, InvTxfmLbdMatchesScalar) {
    svt_aom_setup_rtcd_internal(svt_aom_get_cpu_flags_to_use());
    std::mt19937 rng(358801);
    constexpr int kStride = 96;
    std::vector<int16_t> resi(MAX_TX_SIZE * MAX_TX_SIZE);
    std::vector<tran_low_t> coeff(MAX_TX_SQUARE);
    std::vector<uint8_t> dst_ref(MAX_TX_SIZE * kStride);
    std::vector<uint8_t> dst_tst(MAX_TX_SIZE * kStride);

    for (int tx_size = 0; tx_size < TX_SIZES_ALL; ++tx_size) {
        const int w = tx_size_wide[tx_size];
        const int h = tx_size_high[tx_size];
        const int max_eob = av2_get_max_eob((TX_SIZE)tx_size);
        for (int tx_type = 0; tx_type < PRIMARY_TX_TYPES; ++tx_type) {
            if (!is_valid_tx_combo((TX_SIZE)tx_size, (PRIMARY_TX_TYPE)tx_type))
                continue;
            for (int use_ddt = 0; use_ddt <= 1; ++use_ddt) {
                for (int trial = 0; trial < 2; ++trial) {
                    for (int i = 0; i < w * h; ++i) {
                        resi[i] = (trial == 0)
                            ? static_cast<int16_t>(static_cast<int>(rng() % 511) - 255)
                            : static_cast<int16_t>((rng() & 1) ? 255 : -255);
                    }
                    std::fill(coeff.begin(), coeff.end(), 0);
                    TxfmParam param = {};
                    param.tx_size = (TX_SIZE)tx_size;
                    param.primary_tx_type = (PRIMARY_TX_TYPE)tx_type;
                    param.bd = 8;
                    param.lossless = 0;
                    param.use_ddt = use_ddt;
                    param.is_inter = use_ddt;
                    param.eob = max_eob;

                    fwd_txfm_c(resi.data(), coeff.data(), w, &param);
                    for (auto &px : dst_ref)
                        px = static_cast<uint8_t>(rng() & 0xff);
                    dst_tst = dst_ref;

                    inv_txfm_lbd_c(coeff.data(), dst_ref.data(), kStride, &param);
                    inv_txfm_lbd_neon(coeff.data(), dst_tst.data(), kStride, &param);
                    ASSERT_EQ(dst_ref, dst_tst)
                        << "tx_size=" << tx_size << " tx_type=" << tx_type
                        << " use_ddt=" << use_ddt << " trial=" << trial;
                }
            }
        }
    }

    // Lossless 4x4 WHT path
    for (int trial = 0; trial < 8; ++trial) {
        for (int i = 0; i < 16; ++i)
            resi[i] = static_cast<int16_t>(static_cast<int>(rng() % 511) - 255);
        std::fill(coeff.begin(), coeff.end(), 0);
        TxfmParam param = {};
        param.tx_size = TX_4X4;
        param.primary_tx_type = DCT_DCT;
        param.bd = 8;
        param.lossless = 1;
        param.eob = 16;
        fwd_txfm_c(resi.data(), coeff.data(), 4, &param);
        for (auto &px : dst_ref)
            px = static_cast<uint8_t>(rng() & 0xff);
        dst_tst = dst_ref;
        inv_txfm_lbd_c(coeff.data(), dst_ref.data(), kStride, &param);
        inv_txfm_lbd_neon(coeff.data(), dst_tst.data(), kStride, &param);
        ASSERT_EQ(dst_ref, dst_tst) << "lossless trial=" << trial;
    }
}

TEST(Rk3588AsmNeonTest, InvTxfmBd8MatchesScalar) {
    svt_aom_setup_rtcd_internal(svt_aom_get_cpu_flags_to_use());
    std::mt19937 rng(358811);
    constexpr int kStride = 96;
    std::vector<int16_t> resi(MAX_TX_SIZE * MAX_TX_SIZE);
    std::vector<tran_low_t> coeff(MAX_TX_SQUARE);
    std::vector<uint16_t> dst_ref(MAX_TX_SIZE * kStride);
    std::vector<uint16_t> dst_tst(MAX_TX_SIZE * kStride);

    for (int tx_size = 0; tx_size < TX_SIZES_ALL; ++tx_size) {
        const int w = tx_size_wide[tx_size];
        const int h = tx_size_high[tx_size];
        const int max_eob = av2_get_max_eob((TX_SIZE)tx_size);
        for (int tx_type = 0; tx_type < PRIMARY_TX_TYPES; ++tx_type) {
            if (!is_valid_tx_combo((TX_SIZE)tx_size, (PRIMARY_TX_TYPE)tx_type))
                continue;
            for (int use_ddt = 0; use_ddt <= 1; ++use_ddt) {
                for (int trial = 0; trial < 2; ++trial) {
                    for (int i = 0; i < w * h; ++i) {
                        resi[i] = (trial == 0)
                            ? static_cast<int16_t>(static_cast<int>(rng() % 511) - 255)
                            : static_cast<int16_t>((rng() & 1) ? 255 : -255);
                    }
                    std::fill(coeff.begin(), coeff.end(), 0);
                    TxfmParam param = {};
                    param.tx_size = (TX_SIZE)tx_size;
                    param.primary_tx_type = (PRIMARY_TX_TYPE)tx_type;
                    param.bd = 8;
                    param.lossless = 0;
                    param.use_ddt = use_ddt;
                    param.is_inter = use_ddt;
                    param.eob = max_eob;

                    fwd_txfm_c(resi.data(), coeff.data(), w, &param);
                    for (auto &px : dst_ref)
                        px = static_cast<uint16_t>(rng() & 0xff);
                    dst_tst = dst_ref;

                    inv_txfm_c(coeff.data(), dst_ref.data(), kStride, &param);
                    inv_txfm_neon(coeff.data(), dst_tst.data(), kStride, &param);
                    ASSERT_EQ(dst_ref, dst_tst)
                        << "tx_size=" << tx_size << " tx_type=" << tx_type
                        << " use_ddt=" << use_ddt << " trial=" << trial;
                }
            }
        }
    }

    // 10-bit and lossless fallback paths
    for (int bd : {8, 10}) {
        for (int lossless : {0, 1}) {
            if (bd == 8 && lossless == 0)
                continue;
            for (int i = 0; i < 16; ++i)
                resi[i] = static_cast<int16_t>(static_cast<int>(rng() % 511) - 255);
            std::fill(coeff.begin(), coeff.end(), 0);
            TxfmParam param = {};
            param.tx_size = TX_4X4;
            param.primary_tx_type = DCT_DCT;
            param.bd = bd;
            param.lossless = lossless;
            param.eob = 16;
            fwd_txfm_c(resi.data(), coeff.data(), 4, &param);
            const uint16_t mask = static_cast<uint16_t>((1 << bd) - 1);
            for (auto &px : dst_ref)
                px = static_cast<uint16_t>(rng() & mask);
            dst_tst = dst_ref;
            inv_txfm_c(coeff.data(), dst_ref.data(), kStride, &param);
            inv_txfm_neon(coeff.data(), dst_tst.data(), kStride, &param);
            ASSERT_EQ(dst_ref, dst_tst) << "bd=" << bd << " lossless=" << lossless;
        }
    }
}

TEST(Rk3588AsmNeonTest, CrossChromaTxMatchesScalar) {
    std::mt19937 rng(358802);
    for (int bd : {8, 10}) {
        for (TX_SIZE tx_size : {TX_4X4, TX_8X8, TX_16X16, TX_32X32, TX_4X8, TX_16X32}) {
            const int n = av2_get_max_eob(tx_size);
            for (int ct = 0; ct < CCTX_TYPES; ++ct) {
                std::vector<tran_low_t> c1_ref(n), c2_ref(n);
                for (int i = 0; i < n; ++i) {
                    c1_ref[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 40001) - 20000);
                    c2_ref[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 40001) - 20000);
                }
                auto c1_tst = c1_ref;
                auto c2_tst = c2_ref;
                av2_fwd_cross_chroma_tx_block_c(c1_ref.data(), c2_ref.data(), tx_size, (CctxType)ct, bd);
                av2_fwd_cross_chroma_tx_block_neon(c1_tst.data(), c2_tst.data(), tx_size, (CctxType)ct, bd);
                ASSERT_EQ(c1_ref, c1_tst) << "fwd c1 bd=" << bd << " tx=" << tx_size << " ct=" << ct;
                ASSERT_EQ(c2_ref, c2_tst) << "fwd c2 bd=" << bd << " tx=" << tx_size << " ct=" << ct;

                av2_inv_cross_chroma_tx_block_c(c1_ref.data(), c2_ref.data(), tx_size, (CctxType)ct, bd);
                av2_inv_cross_chroma_tx_block_neon(c1_tst.data(), c2_tst.data(), tx_size, (CctxType)ct, bd);
                ASSERT_EQ(c1_ref, c1_tst) << "inv c1 bd=" << bd << " tx=" << tx_size << " ct=" << ct;
                ASSERT_EQ(c2_ref, c2_tst) << "inv c2 bd=" << bd << " tx=" << tx_size << " ct=" << ct;
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, HighbdQuantizeFpMatchesScalar) {
    std::mt19937 rng(358803);
    for (int n : {16, 64, 256, 1024}) {
        std::vector<int16_t> scan(n), iscan(n);
        for (int i = 0; i < n; ++i) {
            scan[i] = static_cast<int16_t>(i);
        }
        std::shuffle(scan.begin() + 1, scan.end(), rng);
        for (int i = 0; i < n; ++i) {
            iscan[scan[i]] = static_cast<int16_t>(i);
        }

        for (int log_scale : {0, 1, 2}) {
            for (int boost : {0, 1}) {
                for (int mode = 0; mode < 4; ++mode) {
                    std::vector<tran_low_t> coeff(n, 0);
                    if (mode == 1) {
                        for (int i = 0; i < n; ++i)
                            coeff[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 11) - 5);
                    } else if (mode == 2) {
                        for (int i = 0; i < n; ++i)
                            coeff[i] = (rng() % 5 == 0)
                                ? static_cast<tran_low_t>(static_cast<int>(rng() % 80001) - 40000)
                                : 0;
                    } else if (mode == 3) {
                        for (int i = 0; i < n; ++i)
                            coeff[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 400001) - 200000);
                    }
                    int32_t zbin[2] = {100, 120};
                    int32_t round[2] = {static_cast<int32_t>(rng() % 400 + 1),
                                        static_cast<int32_t>(rng() % 400 + 1)};
                    int32_t quant[2] = {static_cast<int32_t>(rng() % 200000 + 100),
                                        static_cast<int32_t>(rng() % 200000 + 100)};
                    int32_t quant_shift[2] = {1024, 1024};
                    int32_t dequant[2] = {static_cast<int32_t>(rng() % 1600 + 8),
                                          static_cast<int32_t>(rng() % 1600 + 8)};

                    std::vector<tran_low_t> q_ref(n, -1), dq_ref(n, -1);
                    std::vector<tran_low_t> q_tst(n, -2), dq_tst(n, -2);
                    uint16_t eob_ref = 999, eob_tst = 888;

                    av2_highbd_quantize_fp_c(coeff.data(), n, zbin, round, quant, quant_shift,
                                             q_ref.data(), dq_ref.data(), dequant, &eob_ref,
                                             scan.data(), iscan.data(), static_cast<int16_t>(log_scale), boost);
                    av2_highbd_quantize_fp_neon(coeff.data(), n, zbin, round, quant, quant_shift,
                                                q_tst.data(), dq_tst.data(), dequant, &eob_tst,
                                                scan.data(), iscan.data(), static_cast<int16_t>(log_scale), boost);
                    ASSERT_EQ(eob_ref, eob_tst) << "n=" << n << " ls=" << log_scale << " boost=" << boost << " m=" << mode;
                    ASSERT_EQ(q_ref, q_tst) << "n=" << n << " ls=" << log_scale << " boost=" << boost << " m=" << mode;
                    ASSERT_EQ(dq_ref, dq_tst) << "n=" << n << " ls=" << log_scale << " boost=" << boost << " m=" << mode;
                }
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, HighbdQuantizeBMatchesScalar) {
    std::mt19937 rng(358804);
    for (int n : {16, 64, 256, 1024}) {
        std::vector<int16_t> scan(n), iscan(n);
        for (int i = 0; i < n; ++i)
            scan[i] = static_cast<int16_t>(i);
        std::shuffle(scan.begin() + 1, scan.end(), rng);
        for (int i = 0; i < n; ++i)
            iscan[scan[i]] = static_cast<int16_t>(i);

        for (int log_scale : {0, 1, 2}) {
            for (int mode = 0; mode < 5; ++mode) {
                std::vector<tran_low_t> coeff(n, 0);
                if (mode == 1) {
                    for (int i = 0; i < n; ++i)
                        coeff[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 15) - 7);
                } else if (mode == 2) {
                    for (int i = 0; i < n; ++i)
                        coeff[i] = (rng() % 4 == 0)
                            ? static_cast<tran_low_t>(static_cast<int>(rng() % 60001) - 30000)
                            : 0;
                } else if (mode >= 3) {
                    for (int i = 0; i < n; ++i)
                        coeff[i] = static_cast<tran_low_t>(static_cast<int>(rng() % 300001) - 150000);
                }

                // Include negative quant_ptr (used by AV2 quant tables) and zbin==0 fallback check
                int32_t zbin[2] = {mode == 4 ? 0 : static_cast<int32_t>(rng() % 120 + 2),
                                   static_cast<int32_t>(rng() % 120 + 2)};
                int32_t round[2] = {static_cast<int32_t>(rng() % 300 + 1),
                                    static_cast<int32_t>(rng() % 300 + 1)};
                int32_t quant[2] = {static_cast<int32_t>(static_cast<int>(rng() % 65535) - 32767),
                                    static_cast<int32_t>(static_cast<int>(rng() % 65535) - 32767)};
                int32_t quant_shift[2] = {static_cast<int32_t>(rng() % 32767 + 1),
                                          static_cast<int32_t>(rng() % 32767 + 1)};
                int32_t dequant[2] = {static_cast<int32_t>(rng() % 1600 + 8),
                                      static_cast<int32_t>(rng() % 1600 + 8)};

                std::vector<tran_low_t> q_ref(n, -1), dq_ref(n, -1);
                std::vector<tran_low_t> q_tst(n, -2), dq_tst(n, -2);
                uint16_t eob_ref = 999, eob_tst = 888;

                avm_highbd_quantize_b_c(0, coeff.data(), n, zbin, round, quant, quant_shift,
                                        q_ref.data(), dq_ref.data(), dequant, &eob_ref,
                                        scan.data(), iscan.data(), log_scale);
                avm_highbd_quantize_b_neon(0, coeff.data(), n, zbin, round, quant, quant_shift,
                                           q_tst.data(), dq_tst.data(), dequant, &eob_tst,
                                           scan.data(), iscan.data(), log_scale);
                ASSERT_EQ(eob_ref, eob_tst) << "n=" << n << " ls=" << log_scale << " m=" << mode;
                ASSERT_EQ(q_ref, q_tst) << "n=" << n << " ls=" << log_scale << " m=" << mode;
                ASSERT_EQ(dq_ref, dq_tst) << "n=" << n << " ls=" << log_scale << " m=" << mode;
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, HighbdMse16x16MatchesScalar) {
    std::mt19937 rng(358805);
    for (int bd : {8, 10, 12}) {
        const uint16_t mask = static_cast<uint16_t>((1 << bd) - 1);
        for (int stride_s : {16, 23, 64}) {
            for (int stride_r : {16, 31, 48}) {
                std::vector<uint16_t> src(16 * stride_s), ref(16 * stride_r);
                for (int trial = 0; trial < 8; ++trial) {
                    for (auto &x : src)
                        x = static_cast<uint16_t>(rng() & mask);
                    for (auto &x : ref)
                        x = static_cast<uint16_t>(rng() & mask);
                    if (trial == 0) {
                        std::fill(src.begin(), src.end(), mask);
                        std::fill(ref.begin(), ref.end(), 0);
                    }
                    uint32_t sse_ref = 0, sse_tst = 0;
                    const uint32_t mse_ref =
                        avm_highbd_8_mse16x16_c(src.data(), stride_s, ref.data(), stride_r, &sse_ref);
                    const uint32_t mse_tst =
                        avm_highbd_8_mse16x16_neon(src.data(), stride_s, ref.data(), stride_r, &sse_tst);
                    ASSERT_EQ(sse_ref, sse_tst) << "bd=" << bd << " trial=" << trial;
                    ASSERT_EQ(mse_ref, mse_tst) << "bd=" << bd << " trial=" << trial;
                }
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, GdfRdoErrorUnitMatchesScalar) {
    std::mt19937 rng(358806);
    constexpr int kRecStride = 137;
    constexpr int kOrgStride = 141;
    constexpr int kErrStride = 133;
    constexpr int kMaxH = 19;
    std::vector<uint16_t> rec(kMaxH * kRecStride);
    std::vector<uint16_t> org(kMaxH * kOrgStride);
    std::vector<int16_t> err(kMaxH * kErrStride);

    for (int pxl_max : {255, 1023, 4095}) {
        for (int err_shift : {0, 1, 4, 7}) {
            for (int w : {1, 4, 7, 8, 9, 15, 16, 23, 64, 128}) {
                for (int h : {1, 4, 13}) {
                    for (int with_rec : {0, 1}) {
                        for (auto &x : rec)
                            x = static_cast<uint16_t>(rng() % (pxl_max + 1));
                        for (auto &x : org)
                            x = static_cast<uint16_t>(rng() % (pxl_max + 1));
                        for (auto &x : err)
                            x = static_cast<int16_t>(static_cast<int>(rng() % 65535) - 32767);
                        err[0] = 0;
                        err[1] = 32767;
                        err[2] = -32767;

                        int64_t rec_ref = 12345, rec_tst = 12345;
                        int64_t flg_ref[GDF_RDO_SCALE_NUM] = {10, 20, 30, 40};
                        int64_t flg_tst[GDF_RDO_SCALE_NUM] = {10, 20, 30, 40};

                        gdf_rdo_error_unit_c(rec.data(), kRecStride, org.data(), kOrgStride,
                                             err.data(), kErrStride, err_shift, pxl_max, h, w,
                                             with_rec ? &rec_ref : nullptr, flg_ref);
                        gdf_rdo_error_unit_neon(rec.data(), kRecStride, org.data(), kOrgStride,
                                                err.data(), kErrStride, err_shift, pxl_max, h, w,
                                                with_rec ? &rec_tst : nullptr, flg_tst);
                        ASSERT_EQ(rec_ref, rec_tst) << "pxl_max=" << pxl_max << " shift=" << err_shift << " w=" << w << " h=" << h;
                        for (int s = 0; s < GDF_RDO_SCALE_NUM; ++s) {
                            ASSERT_EQ(flg_ref[s], flg_tst[s])
                                << "s=" << s << " pxl_max=" << pxl_max << " shift=" << err_shift << " w=" << w << " h=" << h;
                        }
                    }
                }
            }
        }
    }
}

#if HAVE_NEON_DOTPROD
TEST(Rk3588AsmNeonTest, AomConvolve8DotprodMatchesScalar) {
    std::mt19937 rng(358807);
    constexpr int kSrcStride = 112;
    constexpr int kDstStride = 96;
    constexpr int kPad       = 16;
    std::vector<uint8_t> src((64 + 2 * kPad) * kSrcStride);
    std::vector<uint8_t> dst_ref(64 * kDstStride);
    std::vector<uint8_t> dst_tst(64 * kDstStride);
    const uint8_t* const src_origin = src.data() + kPad * kSrcStride + kPad;

    const InterpFilter filters[] = {EIGHTTAP_REGULAR, EIGHTTAP_SMOOTH, MULTITAP_SHARP, BILINEAR};
    for (int trial = 0; trial < 3; ++trial) {
        for (auto& px : src) {
            if (trial == 0)
                px = static_cast<uint8_t>(rng() & 0xff);
            else if (trial == 1)
                px = (rng() & 1) ? 255 : 0;
            else
                px = static_cast<uint8_t>((rng() % 5) * 63);
        }
        for (InterpFilter flt : filters) {
            for (int w : {4, 8, 16, 24, 32, 64}) {
                if (flt == BILINEAR && w == 24)
                    continue; // upstream convolve8_horiz_2tap_neon requires w in {4, 8} or multiple of 16
                const InterpFilterParams* fp = av2_get_interp_filter_params_with_block_size(flt, w);
                for (int subpel : {1, 4, 8, 11, 15}) {
                    const int16_t* k = av2_get_interp_filter_subpel_kernel(fp, subpel);
                    for (int h : {4, 7, 8, 11, 16, 32}) {
                        std::fill(dst_ref.begin(), dst_ref.end(), 0x5a);
                        std::fill(dst_tst.begin(), dst_tst.end(), 0x5a);
                        svt_aom_convolve8_horiz_c(src_origin, kSrcStride, dst_ref.data(), kDstStride, k, 16, nullptr, -1, w, h);
                        svt_aom_convolve8_horiz_neon_dotprod(
                            src_origin, kSrcStride, dst_tst.data(), kDstStride, k, 16, nullptr, -1, w, h);
                        // Upstream 2-tap horiz writes 4-row tiles; check all h valid rows (and full buffer for 4/6/8-tap).
                        if (flt == BILINEAR) {
                            for (int r = 0; r < h; ++r) {
                                ASSERT_EQ(0, std::memcmp(dst_ref.data() + r * kDstStride, dst_tst.data() + r * kDstStride, w))
                                    << "horiz 2tap trial=" << trial << " sub=" << subpel << " w=" << w << " h=" << h << " r=" << r;
                            }
                        } else {
                            ASSERT_EQ(dst_ref, dst_tst)
                                << "horiz trial=" << trial << " flt=" << flt << " sub=" << subpel << " w=" << w << " h=" << h;
                        }
                    }
                    for (int h : {4, 8, 16, 32}) {
                        std::fill(dst_ref.begin(), dst_ref.end(), 0xa5);
                        std::fill(dst_tst.begin(), dst_tst.end(), 0xa5);
                        svt_aom_convolve8_vert_c(src_origin, kSrcStride, dst_ref.data(), kDstStride, nullptr, -1, k, 16, w, h);
                        svt_aom_convolve8_vert_neon_dotprod(
                            src_origin, kSrcStride, dst_tst.data(), kDstStride, nullptr, -1, k, 16, w, h);
                        ASSERT_EQ(dst_ref, dst_tst)
                            << "vert trial=" << trial << " flt=" << flt << " sub=" << subpel << " w=" << w << " h=" << h;
                    }
                }
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, FwdTxfmAllSizesMatchScalar) {
    svt_aom_setup_rtcd_internal(svt_aom_get_cpu_flags_to_use());
    std::mt19937 rng(358808);
    std::vector<int16_t> resi(MAX_TX_SIZE * MAX_TX_SIZE);
    std::vector<tran_low_t> c_ref(MAX_TX_SQUARE), c_tst(MAX_TX_SQUARE);

    for (TX_SIZE tx_size : {TX_16X16, TX_16X8, TX_8X16, TX_16X32, TX_32X16, TX_16X4, TX_4X16, TX_16X64, TX_64X16, TX_32X32}) {
        const int w = tx_size_wide[tx_size];
        const int h = tx_size_high[tx_size];
        for (PRIMARY_TX_TYPE tx_type : {DCT_DCT, ADST_DCT, DCT_ADST, IDTX}) {
            if (!is_valid_tx_combo(tx_size, tx_type))
                continue;
            for (int trial = 0; trial < 3; ++trial) {
                for (int i = 0; i < w * h; ++i) {
                    resi[i] = (trial == 0)
                        ? static_cast<int16_t>(static_cast<int>(rng() % 511) - 255)
                        : (trial == 1 ? static_cast<int16_t>((rng() & 1) ? 255 : -255)
                                      : static_cast<int16_t>(static_cast<int>(rng() % 2047) - 1023));
                }
                std::fill(c_ref.begin(), c_ref.end(), 0);
                std::fill(c_tst.begin(), c_tst.end(), 0);
                TxfmParam param = {};
                param.tx_size = tx_size;
                param.primary_tx_type = tx_type;
                param.bd = (trial == 2) ? 10 : 8;
                param.lossless = 0;
                param.use_ddt = 0;
                fwd_txfm_c(resi.data(), c_ref.data(), w, &param);
                fwd_txfm_neon(resi.data(), c_tst.data(), w, &param);
                ASSERT_EQ(c_ref, c_tst) << "tx_size=" << tx_size << " tx_type=" << tx_type << " trial=" << trial;
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, Convolve1dLbdDotprodMatchesScalar) {
    svt_aom_setup_rtcd_internal(svt_aom_get_cpu_flags_to_use());
    std::mt19937 rng(358809);
    constexpr int kSrcStride = 160;
    constexpr int kDstStride = 144;
    constexpr int kPad       = 16;
    std::vector<uint8_t> src((64 + 2 * kPad) * kSrcStride);
    std::vector<uint8_t> dst_ref(64 * kDstStride), dst_tst(64 * kDstStride);
    std::vector<uint16_t> conv_ref(64 * kDstStride), conv_tst(64 * kDstStride);
    const uint8_t* const src_origin = src.data() + kPad * kSrcStride + kPad;

    const InterpFilter filters[] = {EIGHTTAP_REGULAR, EIGHTTAP_SMOOTH, MULTITAP_SHARP, BILINEAR};
    for (int trial = 0; trial < 2; ++trial) {
        for (auto& px : src)
            px = (trial == 0) ? static_cast<uint8_t>(rng() & 0xff) : static_cast<uint8_t>((rng() & 1) ? 255 : 0);
        for (InterpFilter flt : filters) {
            for (int w : {4, 8, 16, 24, 32, 64, 128}) {
                const SV1_InterpFilterParams fx = av1_get_interp_filter_params_with_block_size(flt, w);
                for (int h : {4, 8, 16, 32}) {
                    const SV1_InterpFilterParams fy = av1_get_interp_filter_params_with_block_size(flt, h);
                    for (int subpel : {1, 4, 8, 11, 15}) {
                        ConvolveParams cp = {};
                        cp.round_0 = ROUND0_BITS;
                        cp.round_1 = COMPOUND_ROUND1_BITS;
                        std::fill(dst_ref.begin(), dst_ref.end(), 0x55);
                        std::fill(dst_tst.begin(), dst_tst.end(), 0x55);
                        svt_av2_convolve_x_sr_c(src_origin, kSrcStride, dst_ref.data(), kDstStride, w, h, &fx, &fx, subpel, 0, &cp);
                        svt_av2_convolve_x_sr_neon_dotprod(src_origin, kSrcStride, dst_tst.data(), kDstStride, w, h, &fx, &fx, subpel, 0, &cp);
                        ASSERT_EQ(dst_ref, dst_tst) << "x_sr trial=" << trial << " flt=" << flt << " w=" << w << " h=" << h << " sub=" << subpel;

                        for (int mode = 0; mode < 3; ++mode) {
                            for (size_t i = 0; i < conv_ref.size(); ++i)
                                conv_ref[i] = conv_tst[i] = static_cast<uint16_t>(rng() % 10000 + 2000);
                            std::fill(dst_ref.begin(), dst_ref.end(), 0xaa);
                            std::fill(dst_tst.begin(), dst_tst.end(), 0xaa);
                            ConvolveParams cp_ref = {};
                            cp_ref.is_compound = 1;
                            cp_ref.round_0 = ROUND0_BITS;
                            cp_ref.round_1 = COMPOUND_ROUND1_BITS;
                            cp_ref.do_average = (mode > 0) ? 1 : 0;
                            cp_ref.use_jnt_comp_avg = (mode == 2) ? 1 : 0;
                            cp_ref.fwd_offset = 9;
                            cp_ref.bck_offset = 7;
                            cp_ref.dst = conv_ref.data();
                            cp_ref.dst_stride = kDstStride;
                            ConvolveParams cp_tst = cp_ref;
                            cp_tst.dst = conv_tst.data();

                            svt_av2_jnt_convolve_y_c(src_origin, kSrcStride, dst_ref.data(), kDstStride, w, h, &fy, &fy, 0, subpel, &cp_ref);
                            svt_av2_jnt_convolve_y_neon_dotprod(src_origin, kSrcStride, dst_tst.data(), kDstStride, w, h, &fy, &fy, 0, subpel, &cp_tst);
                            ASSERT_EQ(conv_ref, conv_tst) << "jnt_y conv mode=" << mode << " flt=" << flt << " w=" << w << " h=" << h << " sub=" << subpel;
                            ASSERT_EQ(dst_ref, dst_tst) << "jnt_y dst mode=" << mode << " flt=" << flt << " w=" << w << " h=" << h << " sub=" << subpel;
                        }
                    }
                }
            }
        }
    }
}

TEST(Rk3588AsmNeonTest, SadLoopKernelDotprodMatchesScalar) {
    svt_aom_setup_rtcd_internal(svt_aom_get_cpu_flags_to_use());
    std::mt19937 rng(358810);
    constexpr uint32_t kSrcStride = 128;
    constexpr uint32_t kRefStride = 192;
    std::vector<uint8_t> src(64 * kSrcStride);
    std::vector<uint8_t> ref(160 * kRefStride);
    for (auto& px : src) px = static_cast<uint8_t>(rng() & 0xff);
    for (auto& px : ref) px = static_cast<uint8_t>(rng() & 0xff);

    for (uint32_t bw : {8u, 16u, 32u, 48u, 64u}) {
        for (uint32_t bh : {8u, 16u, 32u, 64u}) {
            for (int16_t saw : {8, 12, 16, 20, 24, 32}) {
                for (int16_t sah : {5, 11}) {
                    for (uint8_t skip : {0u, 1u}) {
                        uint64_t best_ref = 0, best_tst = 0;
                        int16_t x_ref = -1, y_ref = -1, x_tst = -1, y_tst = -1;
                        svt_sad_loop_kernel_c(src.data(), kSrcStride, ref.data(), kRefStride,
                                              bh, bw, &best_ref, &x_ref, &y_ref, kRefStride, skip, saw, sah);
                        svt_sad_loop_kernel_neon_dotprod(src.data(), kSrcStride, ref.data(), kRefStride,
                                                         bh, bw, &best_tst, &x_tst, &y_tst, kRefStride, skip, saw, sah);
                        ASSERT_EQ(best_ref, best_tst) << "bw=" << bw << " bh=" << bh << " saw=" << saw << " skip=" << (int)skip;
                        ASSERT_EQ(x_ref, x_tst) << "bw=" << bw << " bh=" << bh << " saw=" << saw << " skip=" << (int)skip;
                        ASSERT_EQ(y_ref, y_tst) << "bw=" << bw << " bh=" << bh << " saw=" << saw << " skip=" << (int)skip;
                    }
                }
            }
        }
    }
}
#endif

} // namespace
#endif // HAVE_NEON
