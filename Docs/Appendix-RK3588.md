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
cmake --build build --parallel 6
./Bin/Release/svtav2 \
    -i input.yuv -w 1280 -h 720 --fps-num 30 --fps-denom 1 --input-depth 8 \
    -n 100 --preset 5 --crf 140 -b output.ivf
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
3. **Pipeline concurrency**:
   - Signals `frame_context_updated` early and enables opportunistic non-blocking
     `tip_first` scheduling (`pic_demux_results.h`, `rest_process.c`,
     `pic_manager_process.c`, `tip.c`).
4. **Always-on RK3588 M5 profile** (`enc_handle.c`, `enc_mode_config.c`):
   - Uses 64×64 superblocks, 5-reference limit, tightened temporal-layer motion
     search windows and subpel refinement, and faster TF/TIP search settings by
     default on M5 random access.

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
| `inv_txfm_lbd_neon.S` (+ `inv_txfm_lbd_neon.c`) | `inv_txfm_lbd_neon` (`svt_itx_*_asm`), `svt_cctx_rotate_asm` | Full 8-bit inverse transforms across all 25 `TX_SIZE`s × 16 `PRIMARY_TX_TYPE`s + DDT + lossless, plus forward/inverse cross-chroma rotation (CCTX) |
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
| Default RK3588 profile (M3+, identical bitstream through M6) | **4.387+** | **2.12×+** | **1.42×+** | +3.94% | +3.52% |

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
- `Rk3588AsmNeonTest` (6/6): `inv_txfm_lbd_neon` (all 25 `TX_SIZE`s × 16 `PRIMARY_TX_TYPE`s × DDT + lossless), `av2_{fwd,inv}_cross_chroma_tx_block_neon`, `av2_highbd_quantize_fp_neon`, `avm_highbd_quantize_b_neon`, `avm_highbd_8_mse16x16_neon`, `gdf_rdo_error_unit_neon`.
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
