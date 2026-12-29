[Top level](../README.md)

# RK3588 AArch64 assembly, scheduling and encoder profile

## Build and run

This branch targets Rockchip RK3588 (4×Cortex-A76 + 4×Cortex-A55, ARMv8.2-A with
NEON, DotProd, RDM, CRC32, FP16 and LSE). All RK3588 build flags, big.LITTLE
worker placement, zero-loss pipeline optimizations, tuned M5 random-access
defaults and hand-written AArch64 assembly kernels are **enabled by default**
with no extra CLI switches or environment variables (`--rk3588-fast`,
`SVT_AV2_RK3588`, and the experimental OpenCL GPU ME path have been removed).

From the repository root, build on the board and run directly:

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DSVT_AV2_LTO=ON
cmake --build build --parallel 4 --target svtav2app
./Bin/Release/svtav2 \
    -i input.yuv -w 1280 -h 720 --fps-num 30 --fps-denom 1 --input-depth 8 \
    -n 100 --preset 5 --crf 140 -b output.ivf
```

For an additional **+3.5% to +6.5% zero-loss speedup** (100% bit-exact across
all presets) on RK3588's GCC 9.4.0, build with two-stage PGO + LTO:

```sh
# Stage 1: build instrumented encoder
cmake -S . -B build_pgo -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_TESTING=OFF -DSVT_AV2_LTO=ON -DSVT_AV2_PGO=ON \
    -DSVT_INTERNAL_PGO_GENERATE=ON -DSVT_INTERNAL_PGO_USE=OFF \
    -DSVT_AV2_PGO_DIR=/tmp/svtav2-pgo
cmake --build build_pgo --parallel 4 --target svtav2app

# Train on representative clips across target presets (e.g. M5, M8, M11, M12)
./Bin/Release/svtav2 -i train.yuv -w 1280 -h 720 --fps-num 30 --fps-denom 1 \
    --input-depth 8 -n 50 --preset 5 --crf 140 -b /tmp/train.ivf
./Bin/Release/svtav2 -i train.yuv -w 1280 -h 720 --fps-num 30 --fps-denom 1 \
    --input-depth 8 -n 50 --preset 11 --crf 140 -b /tmp/train.ivf

# Stage 2: rebuild using collected profile data
cmake -S . -B build_pgo -DSVT_INTERNAL_PGO_GENERATE=OFF -DSVT_INTERNAL_PGO_USE=ON
cmake --build build_pgo --parallel 4 --target svtav2app
```

Linux AArch64 builds automatically detect the 4+4 Cortex-A55/A76 topology via
scheduler CPU capacities (CPUs 0–7 present with four cores ≥ 75% peak capacity).
Picture analysis and motion estimation run across all 8 CPUs, while serial and
latency-sensitive stages (`InitialRC`, `SrcOps`, `TPL`, `PicMgr`, `RC`, `MDC`,
`EncDec`, `DLF`, `CDEF`, `Rest`, `EC`, `Packetization`) run on the four
Cortex-A76 cores. If topology detection fails or the process CPU mask is
restricted, normal OS scheduling is preserved.

For comparison builds without hand-written DotProd/CRC32 assembly, configure
with `-DSVT_AV2_DOTPROD_ASM=OFF -DENABLE_ARM_CRC32=OFF`.

## Architecture and pipeline optimizations

1. **Compiler & ABI tuning** (`CMakeLists.txt`):
   - Enables `-march=armv8.2-a+dotprod+crc+rcpc+fp16 -mtune=cortex-a76` (LSE
     atomics) and disables stack-protector overhead on AArch64 builds.
   - Guards GCC's `-fprofile-partial-training` flag to GCC ≥ 10 so
     `-DSVT_AV2_PGO=ON` works natively on RK3588's GCC 9.4.0.
   - Restores clean `SvtAv2EncConfiguration` padding (`uint8_t padding[128]`)
     after removing the legacy `rk3588_fast` API field.
2. **Zero-loss CPU waste eliminations**:
   - Skips redundant screen-content detection on non-I frames
     (`pic_analysis_process.c`, `pd_process.c`).
   - Replaces `O(N log N)` MV cost table setup with bit-exact `O(N)` construction
     (`encodemv.c`).
   - Caches non-adaptive `rate_est` tables across tiles/blocks
     (`pcs.h`, `enc_dec_process.*`, `md_config_process.c`).
   - Skips 16-bit GDF loop-restoration shadow buffer conversion when GDF is
     disabled (`rest_process.c`).
   - Accelerates CDEF dual strength search `search_one_dual` (`pickcdef.c`) via
     exact `O(sb*(n0+n1))` separation for `nb_strengths == 0`, exact
     `m0 >= best_mse - min_m1` row skipping, and 4-wide NEON `vminq_u32` +
     `vaddw_u32`/`vaddw_high_u32` accumulation (cutting `search_one_dual`
     samples from `2.07%` to `0.61%`, 100% bit-exact).
   - Dispatches `inv_txfm` (`uint16_t` recon buffers at 8-bit depth) to
     `inv_txfm_neon` (`inv_txfm_lbd_neon.c`), eliminating the scalar
     `inv_txfm_dct2_size32_c` fallback across all presets (100% bit-exact).
3. **Pipeline concurrency**:
   - Signals `frame_context_updated` early and enables opportunistic non-blocking
     `tip_first` scheduling (`pic_demux_results.h`, `rest_process.c`,
     `pic_manager_process.c`, `tip.c`).
4. **Unlocked native `--preset 5` .. `--preset 12` random-access ladder**
   (`svt_av2_enc.h`, `enc_handle.c`, `resource_coordination_process.c`,
   `enc_mode_config.c`):
   - Preserves `--preset 5` 100% bit-exact (64×64 SBs, 5-ref limit, tightened
     temporal-layer search windows and subpel refinement, faster TF/TIP).
   - Unlocks `--preset 6` through `--preset 12` natively (no custom switches)
     with Pareto-ordered tool pruning and sequence-header-consistent TCQ
     disabling (`TCQ_DISABLE` + parity hiding at M8+, matching `avmdec v1.0.0`):
     - `M6`: `wn=10`, `part=8`, disables DIP/FSC/FlexMV/CCTX/AvgCDF/RefMVBank.
     - `M7`: disables TIP, OPFL, RefineMV, WM, and IFS (`EIGHTTAP_REGULAR`),
       while keeping rect partitions (`part=8`), base-only Wiener/GDF/CCSO, CfL,
       CDEF, and TCQ/RDOQ.
     - `M8`: disables WienerNS, GDF, CCSO, MRLS, and TCQ (`TCQ_DISABLE`);
       `rdoq=is_ref`, `txt=6`, `tf=9`, `mrp=7`, keeps `part=8` and CfL.
     - `M9`: square-only partitions (`part=0`), `mrp=9`, disables 8×8 ME and PME.
     - `M10`: `mrp=11` (2 refs), `rdoq=is_base`, `cdef=is_base`, `dlf=non-top`,
       PD0 depth replay on highest disposable layer, keeps CfL & MFMV.
     - `M11`: disables TF, CfL, MFMV, HME L1, and 4×4 blocks on non-base;
       keeps `rdoq=is_base`, `cdef=is_base`, `txt=is_base?6:0`.
     - `M12`: disables TPL and CDEF (sequence + frame), `rdoq=is_islice`,
       `dlf=is_base`, `me_sa=8×1`, disallows `<16×16` on highest disposable
       layer, while retaining half-pel ME and `EIGHTTAP_REGULAR`.

## Hand-written AArch64 assembly kernels (100% bit-exact)

Every assembly kernel below is bit-for-bit identical to its scalar C reference
and verified by `SvtAv2UnitTests` and full-stream `cmp` checks on RK3588.

### Core NEON kernels (`Source/Lib/ASM_NEON/`)

| File | Symbols / Functions | Role & Key Optimization |
|---|---|---|
| `wienerns_neon.S` | `av2_wienerns_stats_batch_neon`, `svt_wienerns_gather_features_1x16_asm`, `svt_convolve_sym_dual_highbd_asm` | Non-separable Wiener restoration covariance stats, feature gathering, and dual symmetric high-BD convolution |
| `quantize_fp_neon.S` (+ `quantize_fp_neon.c`) | `svt_highbd_quantize_fp_qm_asm`, `svt_highbd_quantize_fp_asm`, `svt_highbd_quantize_b_asm` | 4-wide sequential quantization with exact 64-bit `umull`/`smull`, fast all-zero & deadzone skips (`av2_highbd_quantize_fp_neon`, QM path, `avm_highbd_quantize_b_neon`) |
| `refinemv_neon.S` | `avm_refinemv_sad24_lbd_neon`, `avm_sad_ds_lbd_neon`, `refinemv_pad_mc_border_lbd_neon`, `av2_copy_pred_array_lbd_neon` | RefineMV 24-pt & downsampled SAD, overlapping head+tail border padding for arbitrary widths, OPFL pred copy |
| `intra_dip_neon.S` | `resample_output_lbd_neon`, `av2_dip_matrix_multiplication_neon` | Data-driven intra prediction (DIP) matrix multiply and 8-bit output resampling |
| `inv_txfm_lbd_neon.S` (+ `inv_txfm_lbd_neon.c`) | `inv_txfm_lbd_neon`, `inv_txfm_neon` (`svt_itx_*_asm`), `svt_cctx_rotate_asm` | Full 8-bit inverse transforms for both 8-bit and 16-bit recon buffers across all 25 `TX_SIZE`s × 16 `PRIMARY_TX_TYPE`s + DDT + lossless, plus forward/inverse cross-chroma rotation (CCTX) |
| `highbd_mse_neon.S` | `avm_highbd_8_mse16x16_neon` | 16×16 high-bit-depth MSE/SSE |
| `fwd_txfm_neon.S` | `svt_fwd_txfm_dct2_size32_col_asm`, `svt_fwd_txfm_dct2_size32_row_asm` | 32-pt forward DCT-2 col/row passes (eliminates GCC 9.4's 18,510-insn / 2,579-spill expansion down to 976 insns / 54 stack ops) |
| `cdef_filter_neon.S` | `svt_cdef_filter_{8xh,4xh}_{pri_sec,pri}_asm` | Zero-spill 16-bit CDEF primary and primary+secondary block filters (`av2_cdef_filter_16_{0,1}_neon`) |
| `gdf_neon.S` | `svt_gdf_rdo_error_unit_8x_asm` | Zero-spill 64-bit `smlal` accumulation for `gdf_rdo_error_unit_neon` |
| `trellis_decide.S` | `svt_tcq_decide8` | Trellis-coded quantization (TCQ) 8-state decision step |
| `tx_cache_crc32.S` | `av2_tx_cache_hash_crc32` | Dual-chain `CRC32CX` transform cache hashing |

### NEON DotProd kernels (`Source/Lib/ASM_NEON_DOTPROD/`)

| File | Symbols / Functions | Role & Key Optimization |
|---|---|---|
| `convolve2d_dotprod.S` | `svt_convolve_2d_sr_{6,8}tap_dotprod_asm`, `svt_jnt_convolve_2d_{6,8}tap_dotprod_asm` | Fused 6-tap and zero-rotation 8-tap × 8-tap 2D DotProd interpolation (store/avg/dist-wtd compound modes) eliminating intermediate buffer round-trips |
| `dr_idif_dotprod.S` | `av2_dr_prediction_z{1,2,3}_idif_neon_dotprod` | Directional intra prediction with IDIF using `sdot` and zero over-read |
| `search_dotprod.S` | `svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod`, `svt_sad_loop_kernel_neon_dotprod` | 8-candidate horizontal full-pel motion search (`uabd` / `udot`) |
| `interp_dotprod.S` | `svt_convolve8_horiz_dotprod_asm`, `svt_convolve6_vert_asm` | Subpixel horizontal (`sdot`) and 6-tap vertical interpolation |
| `warp_dotprod.S` | `svt_warp_horiz_8x15_dotprod` | Affine warped motion horizontal filter |

## RK3588 board measurements

Measured on an idle RK3588 (4×Cortex-A76 @ 2.352/2.4 GHz + 4×Cortex-A55 @ 1.8 GHz,
Linux 5.10.226, GCC 9.4.0, static Release build with LTO, 1280×720 8-bit I420,
preset 5, random access). Every output bitstream was verified with the official
AV2 reference decoder (`avmdec v1.0.0`, 0 errors, exact displayed frame count).

### Incremental assembly progression (50 frames, CRF 140, idle RK3588)

All assembly milestones (`M1` through `M6`) produce **100% byte-identical** IVF
bitstreams relative to the Step-4 baseline (`motion_720p`: `183,128 B`, Y-PSNR
`43.36 dB`; `detail_720p`: `221,642 B`, Y-PSNR `41.97 dB`):

| Stage | Description | `motion_720p` 50f FPS | `detail_720p` 50f FPS | Bitstream vs Step 4 |
|---|---|---:|---:|---|
| Base M5 (`svtav2-base`) | Original M5 + `SVT_AV2_RK3588=1` | ~2.07 (4-CRF avg) | — | Reference M5 |
| Old Fast (`--rk3588-fast 1`) | Original fast flag + `SVT_AV2_RK3588=1` | ~3.10 (4-CRF avg) | — | Reference Fast |
| Step 4 (`svtav2-v2b`) | Zero-loss pipeline + LSE/A76 flags + always-on M5 | 3.516 | 3.522 | Baseline (`183,128 B`) |
| Module 1 (`svtav2-m1`) | + `wienerns_neon.S` | 3.609 | — | 100% byte-identical |
| Module 2 (`svtav2-m2`) | + `quantize_fp_neon.S` (QM), `refinemv_neon.S`, `intra_dip_neon.S` | 3.827 | — | 100% byte-identical |
| Module 3 (`svtav2-m3`) | + `inv_txfm_lbd_neon.S`, no-QM `quantize_fp_neon.S` | 4.118 | 4.088 | 100% byte-identical |
| Module 4 (`svtav2-m4`) | + `dr_idif_dotprod.S`, `highbd_mse_neon.S`, `convolve2d_dotprod.S` (6-tap), DIP matmul | 4.250 | 4.224 | 100% byte-identical |
| Module 5 (`svtav2-m5`) | + 8-tap fused 2D DotProd, CCTX rotation | 4.299 (100f: **6.40–6.43**) | 4.266 | 100% byte-identical |
| Module 6 (`svtav2-m6`) | + `fwd_txfm_neon.S`, `cdef_filter_neon.S`, `gdf_neon.S`, `quantize_b` ASM | **+1.4% wall / −41% CDEF samples vs M5** | **100% identical** | **100% byte-identical** |

*(Note: Module 6's `M5` vs `M6` back-to-back comparison was measured on the live
board without stopping system services: `motion_720p` 50f wall time dropped
`12.375 s -> 12.204 s`, CDEF filter samples fell from `2.99%` to `1.70%`, and
`avm_highbd_quantize_b_helper_c` + `gdf_rdo_error_unit_c` disappeared completely
from the top-40 hotspot profile, leaving zero scalar C DSP kernels in the top 40.)*

### 4-point CRF rate-distortion summary (`motion_720p`, 50f, CRF 120/140/160/180, idle board)

| Configuration | Mean FPS (4-CRF) | Speedup vs Base M5 | Speedup vs Old Fast | Y BD-rate vs Old Fast | AVG BD-rate vs Old Fast |
|---|---:|---:|---:|---:|---:|
| Base M5 (`SVT_AV2_RK3588=1`) | 2.070 | 1.00× | 0.67× | — | — |
| Old Fast (`--rk3588-fast 1`) | 3.098 | 1.50× | 1.00× | 0.00% | 0.00% |
| Default RK3588 profile (M3+, identical bitstream through M6 + PGO) | **4.387+** | **2.12×+** | **1.42×+** | +3.94% | +3.52% |

### GCC 9.4 PGO + LTO zero-loss uplift (1280×720, 100f, CRF 140, live board)

Head-to-head comparison of Release LTO vs two-stage GCC 9.4 PGO + LTO on the
live RK3588 (100% byte-identical bitstreams on every tested preset):

| Preset | `motion_720p` LTO | `motion_720p` PGO+LTO | Uplift | `detail_720p` LTO | `detail_720p` PGO+LTO | Uplift | Bitstream |
|---|---:|---:|---:|---:|---:|---:|---|
| M5 | 6.10 fps | **6.41 fps** | +5.1% | 4.42 fps | **4.70 fps** | +6.1% | 100% identical |
| M8 | 16.65 fps | **17.24 fps** | +3.5% | 14.40 fps | **14.96 fps** | +3.9% | 100% identical |
| M10 | 24.45 fps | **25.34 fps** | +3.7% | 23.59 fps | **24.85 fps** | +5.3% | 100% identical |
| M11 | 28.38 fps | **30.23 fps** | +6.5% | 28.10 fps | **29.74 fps** | +5.9% | 100% identical |
| M12 | 31.65 fps | **33.19 fps** | +4.9% | 31.34 fps | **32.91 fps** | +5.0% | 100% identical |

### Native `--preset 5` .. `--preset 12` Pareto curve (1280×720, PGO+LTO, live board)

Measured on the live RK3588 (`nice -n 10`, with background services active).
Speed is clean 100-frame CRF 140 throughput; BD-rate is 4-point CRF
(120/140/160/180, 65 frames = 2 full 32-frame mini-GOPs + keyframe) computed
from decoded YUV pixels vs M5. **All 64/64 720p bitstreams + 8/8 `640×360`
non-16-aligned edge bitstreams decoded with 0 errors and exact frame counts on
official `avmdec v1.0.0`.**

| Preset | `motion` FPS | vs M5 | `motion` Y / YUV BD-rate | `detail` FPS | vs M5 | `detail` Y / YUV BD-rate | `avmdec v1.0.0` |
|---|---:|---:|---:|---:|---:|---:|---|
| **M5** | **6.34** | 1.00× | 0.00% / 0.00% | **4.70** | 1.00× | 0.00% / 0.00% | 100% PASS (bit-exact) |
| **M6** | **7.33** | 1.16× | +4.52% / +4.51% | **5.36** | 1.14× | +4.34% / +4.13% | 100% PASS |
| **M7** | **10.46** | 1.65× | +22.19% / +22.11% | **10.19** | 2.17× | +29.49% / +29.93% | 100% PASS |
| **M8** | **14.70** | 2.32× | +37.61% / +35.82% | **13.21** | 2.81× | +48.77% / +47.85% | 100% PASS |
| **M9** | **19.78** | 3.12× | +59.21% / +56.91% | **18.94** | 4.03× | +77.80% / +75.92% | 100% PASS |
| **M10** | **23.81** | 3.75× | +83.72% / +81.21% | **23.19** | 4.93× | +114.69% / +112.95% | 100% PASS |
| **M11** | **27.95** | 4.41× | +110.26% / +113.00% | **27.61** | 5.87× | +142.48% / +144.06% | 100% PASS |
| **M12** | **32.66** | 5.15× | +148.30% / +150.82% | **32.35** | 6.88× | +185.10% / +187.55% | 100% PASS |

## Unit test verification

Build `SvtAv2UnitTests` with `-DBUILD_TESTING=ON` on RK3588 and run both the
dedicated RK3588 assembly verification suite (`test/Rk3588AsmNeonTest.cc`) and
upstream NEON/DotProd suites:

```sh
cmake -S . -B build_test -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=ON -DSVT_AV2_LTO=OFF
cmake --build build_test --parallel 4 --target SvtAv2UnitTests
./Bin/Release/SvtAv2UnitTests \
    --gtest_filter='Rk3588AsmNeonTest.*:AvmRestorationNeonTest.*:*AvmFwdTxfm2dTest.*:NEON/CDEFBlockTest.*:*AvmLbdConvolveTest.*:*AvmLbdDrPredTest.*:*AvmIntraDipTest.*:*AvmRefinemvPadMcBorderTest.*:*AvmOptflowRefineTest.*:*AvmLbdMotionSearchTest.*:ArmTxCache.*'
```

All suites pass 100% bit-exact against scalar C references on RK3588, including:
- `Rk3588AsmNeonTest` (7/7): `inv_txfm_lbd_neon` and `inv_txfm_neon` (all 25 `TX_SIZE`s × 16 `PRIMARY_TX_TYPE`s × DDT + 10-bit/lossless fallbacks), `av2_{fwd,inv}_cross_chroma_tx_block_neon`, `av2_highbd_quantize_fp_neon`, `avm_highbd_quantize_b_neon`, `avm_highbd_8_mse16x16_neon`, `gdf_rdo_error_unit_neon`.
- `AvmRestorationNeonTest` (5/5): `gdf_inference_unit_neon`, `av2_convolve_symmetric{,_dual}_highbd_neon`, `av2_wienerns_stats_batch_neon`, `av2_wienerns_gather_features_1x16_neon`.
- `NEON/AvmFwdTxfm2dTest` & `NEON_RDM/AvmFwdTxfm2dTest` (8/8): full forward transform match & lossless verification covering `svt_fwd_txfm_dct2_size32_{col,row}_asm`.
- `NEON/CDEFBlockTest` (192/192): full CDEF block filter verification covering `svt_cdef_filter_{8xh,4xh}_{pri_sec,pri}_asm`.
- `AvmLbdConvolveTest`, `AvmLbdDrPredTest`, `AvmIntraDipTest`, `AvmRefinemvPadMcBorderTest`, `AvmOptflowRefineTest`, `AvmLbdMotionSearchTest`, `ArmTxCache`.

## Optional offline GOP parallelism

The [offline helper](../Tools/rk3588_parallel.py) splits seekable 8-bit I420
input into independent closed GOPs and runs multiple encoder processes in
parallel (using the default RK3588 encoder configuration with no extra flags):

```sh
python3 Tools/rk3588_parallel.py --encoder ./Bin/Release/svtav2 \
    -i input.yuv --width 1280 --height 720 --fps 25 -n 150 \
    --preset 5 --crf 140 --keyint 50 --jobs 3 -o parallel.ivf
python3 Tools/test_rk3588_parallel.py
```
