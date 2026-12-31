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

### Cross-compiling on an x86_64 host (recommended: Clang 18 + LLD + Full-LTO + PGO)

Because RK3588's Ubuntu 20.04 ships GCC 9.4.0 (`glibc 2.31`), cross-compiling a
standalone `-static` ARM64 binary on a modern x86_64 host (Ubuntu 24.04) avoids
`glibc` version mismatches and yields an **additional +4.0% to +6.1% zero-loss
speedup** (100% byte-identical bitstreams) over native GCC 9.4 PGO+LTO, while
slashing build time to seconds. Pass `-DSVT_AV2_LOCALIZE_SYMBOLS=OFF` so
static LTO stays enabled for Clang and host `objcopy` is not invoked on ARM64
archives.

**Clang 18 + LLD + Full-LTO + PGO** (fastest overall; install `clang-18 lld-18
llvm-18 gcc-aarch64-linux-gnu g++-aarch64-linux-gnu` plus
`libclang-rt-18-dev:arm64` from Ubuntu Ports inside an `ubuntu:24.04`
container):

```sh
cat > aarch64-clang18.cmake << 'EOF'
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER /usr/bin/clang-18)
set(CMAKE_CXX_COMPILER /usr/bin/clang++-18)
set(CMAKE_ASM_COMPILER /usr/bin/clang-18)
set(CMAKE_C_COMPILER_TARGET aarch64-linux-gnu)
set(CMAKE_CXX_COMPILER_TARGET aarch64-linux-gnu)
set(CMAKE_ASM_COMPILER_TARGET aarch64-linux-gnu)
set(CMAKE_AR /usr/bin/llvm-ar-18)
set(CMAKE_RANLIB /usr/bin/llvm-ranlib-18)
set(CMAKE_EXE_LINKER_FLAGS_INIT "-fuse-ld=lld-18 -static")
set(CMAKE_FIND_ROOT_PATH /usr/aarch64-linux-gnu)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
EOF

# Stage 1 (on x86_64 host): build instrumented Full-LTO static ARM64 encoder
cmake -G Ninja -S . -B build_clang18_pgo \
    -DCMAKE_TOOLCHAIN_FILE=aarch64-clang18.cmake \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF \
    -DSVT_AV2_LTO=OFF -DSVT_AV2_LOCALIZE_SYMBOLS=OFF \
    -DSVT_AV2_PGO=ON -DSVT_INTERNAL_PGO_GENERATE=ON -DSVT_INTERNAL_PGO_USE=OFF \
    -DSVT_AV2_PGO_DIR=/tmp/pgo-clang18 \
    -DCMAKE_C_FLAGS="-flto" -DCMAKE_CXX_FLAGS="-flto" \
    -DCMAKE_EXE_LINKER_FLAGS="-fuse-ld=lld-18 -flto -static"
cmake --build build_clang18_pgo --target svtav2app -j

# On RK3588: run representative training clips across target presets
#   LLVM_PROFILE_FILE="/tmp/pgo-clang18/svt-%p-%m.profraw" ./svtav2 ...
# Copy /tmp/pgo-clang18/*.profraw back to the x86_64 host, merge, and rebuild:
llvm-profdata-18 merge --sparse=true /tmp/pgo-clang18/*.profraw \
    -o /tmp/pgo-clang18/default.profdata
cmake -G Ninja -S . -B build_clang18_pgo \
    -DSVT_INTERNAL_PGO_GENERATE=OFF -DSVT_INTERNAL_PGO_USE=ON
cmake --build build_clang18_pgo --clean-first --target svtav2app -j
```

*(For a simpler no-container cross build on Ubuntu 24.04 using the host's
`aarch64-linux-gnu-gcc-13`, swap the toolchain to `aarch64-linux-gnu-gcc-13` /
`g++-13` / `gcc-ar-13` / `gcc-ranlib-13`, keep `-DSVT_AV2_LTO=ON
-DSVT_AV2_LOCALIZE_SYMBOLS=OFF -DCMAKE_EXE_LINKER_FLAGS="-static"`, and copy
the RK3588 `/tmp/pgo-gcc13` `.gcda` directory back to the identical path on the
build host for Stage 2.)*

Linux AArch64 builds automatically detect the 4+4 Cortex-A55/A76 topology via
scheduler CPU capacities (CPUs 0–7 present with four cores ≥ 75% peak capacity).
For random-access `<= 1080p` encodes with unrestricted 8-core affinity, the
encoder automatically enables **8-core asymmetric big.LITTLE scheduling**:
- Critical serial/control stages (`SrcOps`, `TPL`, `PicMgr`, `RC`, `MDC`,
  `Packetization`) and all reference-frame filters stay pinned to the four
  Cortex-A76 cores (`4×A76`), while light open-loop control (`ResCoord`, `PA`,
  `PD`, `InitRC`) runs on `4×A55`.
- `EncDec` runs as an **8-worker hybrid pool (`4×A76 + 4×A55`)** backed by a
  **Big-First priority `MuxingQueue`** with critical-path protection
  (`SVT_SCHED_BIG_ONLY`), soft A55 frame affinity (`SVT_SCHED_LITTLE_PREF`),
  and lock-free **cooperative A55 wavefront yield** (`idle_high_prio_count > 0`)
  so an A55 core never steals work from an idle A76 core or stalls a wavefront
  tail. On heavy presets (`M5–M8`), A55 processes non-reference (`L5`, 50% of
  GOP) frames and non-ref filters when LR is active (`M5–M6`), while `MDC`
  scales to `3` A76 workers whenever `TIP` is enabled (`M5`) so `TIP` frame
  construction never bottlenecks the closed loop; on real-time presets
  (`M9–M12`), wide mid-wavefront reference rows also offload to A55 with a
  row/bottom tail guard.
- Open-loop `ME` runs as a dynamic `4×A76 + 4×A55` pool that uses all 8 cores
  during startup/bubbles and strictly `4×A55` whenever `EncDec` saturates
  `4×A76`, while `PicMgr` dispatches lower-layer reference frames ahead of L5
  non-ref frames to overlap consecutive mini-GOPs across both clusters.
If topology detection fails, `--lp 1` is requested, or the process CPU mask is
restricted, normal OS scheduling is preserved.

For comparison builds without hand-written DotProd/CRC32 assembly, configure
with `-DSVT_AV2_DOTPROD_ASM=OFF -DENABLE_ARM_CRC32=OFF`.

## Architecture and pipeline optimizations

1. **Compiler & ABI tuning** (`CMakeLists.txt`):
   - Enables `-march=armv8.2-a+dotprod+crc+rcpc+fp16 -mtune=cortex-a76` (LSE
     atomics) and explicitly passes `-fno-stack-protector` by default
     (overriding Ubuntu GCC's built-in `-fstack-protector-strong`).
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
   - Streamlines 8-bit inter-prediction dispatch (`convolve2.c`, `reconinter.c`,
     `tip.c`, `variance.c`): splits heavy RefineMV/BACP/Warp stack buffers into
     `NOINLINE` cold helpers (shrinking `build_inter_predictors_8x8_and_bigger_lbd`
     to a 320-byte stack frame on simple translation), bypasses `convolve_lbd_split`
     for power-of-2 widths `<= 128`, trims horizontal work in `avm_upsampled_pred_c`
     to active vertical taps (`height + 1/3/5/7`), and vectorizes
     `avm_comp_avg_upsampled_pred_c` with `vrhaddq_u8`/`vrhadd_u8`.
   - **Zero-copy read-only rate tables & `FRAME_CONTEXT` sharing** (Memory-Wall
     Phase 1 — `block.h`, `mcomp2.h`, `mcomp2.c`, `product_coding_loop.c`,
     `enc_dec_process.c`, `coding_loop.c`, `enc_mode_config.c`, `mode_decision.c`,
     `tx_search.c`):
     - Moves the two per-block mutable search scalars (`errorperbit`, `sadperbit`,
       8 B) off the 3.50 MB `MvCosts` struct onto `MACROBLOCK` / `MV_COST_PARAMS`,
       making the entire 3.84 MB `pcs->md_rate_est_ctx` strictly read-only when
       `!pcs->cdf_ctrl.enabled` (all 720p/1080p frames on M5–M12) and eliminating
       **3.84 MB × 4 workers = 30.7 MB/frame** of redundant `svt_memcpy_neon`
       read+write DRAM traffic.
     - Skips allocating `pcs->ec_ctx_array` (8.2 MB) and per-SB 34.2 KB
       `FRAME_CONTEXT` copies when `!pcs->cdf_ctrl.enabled`, wiring `xd->tile_ctx`
       directly to one shared L2-resident `&pcs->md_frame_context` (eliminating
       another **16.4 MB/frame** of DRAM traffic).
     - Evaluates `svt_skip_rot` in `search_cctx_type` (`tx_search.c`) before
       scratch copies (eliminating 10 `memcpy`s on skipped chroma blocks and 8
       `memcpy`s on `CCTX_NONE` winners) and drops dead double-write `memset`/init
       loops in `md_encode_block` (`mode_decision.c`).
   - **Giant stack-frame & L1I bloat cleanup** (`convolve_neon_dotprod.c`,
     `jnt_convolve_neon_dotprod.c`, `convolve2.c`, `variance.c`,
     `trellis_quant.c`, `tip.c`, `coding_loop.c`):
     - Splits `>64×64` `im_block` / `temp` / `trellis` / `txbs` / `bacp_block_data`
       and non-power-of-2 split fallbacks into `NOINLINE` cold helpers, shrinking
       hot stack frames across all major 8-bit kernels:
       `av2_convolve_2d_facade_lbd` (`132.4 KB -> 0.3 KB`, code `55.2 KB -> 24.0 KB`),
       `svt_av2_{convolve_2d_sr,jnt_convolve_2d}_neon_dotprod` (`131.5 KB -> 0.2/0.1 KB`),
       `av2_trellis_quant` (`132.1 KB -> 8.5 KB` for `eob <= 64`),
       `av2_find_best_sub_pixel_tree_lbd` / `avm_upsampled_pred_c` (`72.2 KB -> 6.2/6.0 KB`,
       `stride=64`), `update_b` (`68.0 KB -> 14.0 KB`), and
       `tip_build_inter_predictors_8x8_and_bigger_lbd` (`36.5 KB -> 4.2 KB`),
       reducing L2 refills by **−3.6% (M5)** / **−4.6% (M11)** and M11 CPU cycles
       by **−1.1%** (100% bit-exact).
   - **Persistent loop-filter shadow buffers & shortcut skips** (Route D —
     `deblocking_filter.h/.c`, `dlf_process.h/.c`, `enc_cdef.h/.c`,
     `cdef_process.c`, `enc_ccso.c`, `enc_rest.h/.c`, `rest_process.c`,
     `pcs.h/.c`):
     - Replaces per-frame `SVT_CALLOC`/`SVT_MALLOC` + `SVT_FREE` of ~25.5 MB/frame
       16-bit filter shadow buffers (DLF 8.5 MB, CDEF 5.6 MB + 7 frame scratch
       buffers, LR/GDF 10.4 MB, CCSO 1–2 MB — which previously triggered
       glibc `mmap()`/`munmap()` page faults and cross-core TLB shootdowns on
       every frame) with persistent per-thread (`DlfContext`, `CdefContext`,
       `RestContext`) and pooled-PCS (`PictureControlSet`) buffers grown on
       demand and freed in destructors.
     - Cuts kernel `sys` time across the entire encoder by **−33% to −63%** and
       cuts `DLF_Big` kernel time by **−97% to −100%** (e.g. M8 `0.67s -> 0.01s`).
     - Adds exact zero-loss fast paths: runs `pick_from_q` DLF before shadow
       loading (loading only the single `bak` plane when DLF applies, −67%
       traffic), skips `cdef_shadow_src`/`recon` conversions when CDEF search
       or apply is bypassed, skips chroma LR shadows when only luma GDF runs,
       and zeroes only border padding strips on reused shadows.
3. **Pipeline concurrency & 8-core asymmetric big.LITTLE scheduling**
   (`sys_resource_manager.h/.c`, `enc_handle.c`, `pic_manager_process.c`,
   `enc_dec_process.c`, `md_config_process.c`, `dlf_process.c`,
   `cdef_process.c`, `rest_process.c`, `pcs.h`, `sequence_control_set.h`):
   - Signals `frame_context_updated` early and enables opportunistic non-blocking
     `tip_first` scheduling (`pic_demux_results.h`, `rest_process.c`,
     `pic_manager_process.c`, `tip.c`).
   - Replaces the previous 4-worker A76-only `EncDec` bottleneck (which left
     the 4×Cortex-A55 cluster ~93% idle) with an **8-worker `4×A76 + 4×A55`
     hybrid `EncDec` pool**, Big-First priority `MuxingQueue`, cooperative A55
     wavefront hand-off when any A76 worker goes idle, dynamic open-loop `ME`
     offload, Ref-First `PicMgr` dispatch with non-starving demux drain,
     adaptive closed-loop `child_pcs` depth (`10` on M5–M9, `8` on M10–M11, `6`
     on M12), and preset-aware thread slimming (`47 -> 39` on M8–M11,
     `42 -> 33` on M12). Wakes `4×A55` from `0.15–0.46` up to **`1.53–2.81`
     active cores** for **+4.1% to +10.3% zero-loss speedup** across all M5–M12
     presets (100% bit-exact).
4. **Pareto-rearchitected native `--preset 5` .. `--preset 12` random-access
   ladder (Route B)** (`enc_handle.c`, `resource_coordination_process.c`,
   `initial_rc_process.c`, `md_config_process.c`, `enc_mode_config.c`):
   - Eliminates six major RD cliffs in the legacy M5–M12 preset tables (no
     extra CLI flags or environment variables):
     1. **Closed-loop PD0 pruning instead of open-loop ME depth removal**:
        replaces aggressive `pic_depth_removal_level` (`8/15` on old M5,
        `11..15` on old M6–M12) with `drem=0` on M5–M6, `6/8` on M7–M9,
        `10/12` on M10–M11, and `14/15` on M12, paired with PD0 depth replay
        (`depth_refinement_level=13` on M5, `0` on M6–M12).
     2. **Full 5-level mini-GOP (`hierarchical_levels=5`) across all RA CRF
        presets M5–M12** (fixes the legacy M9+ drop to 4 levels that cost
        +6.4% Avg / +12.9% surveillance BD-rate for ~1% speed).
     3. **Clean TCQ/RDOQ/Parity-Hiding boundary**: keeps `TCQ_8ST + RDOQ` on
        all frames through **M10**, then switches cleanly to `TCQ_DISABLE` +
        `RDOQ=0` + `enable_parity_hiding=0` at **M11–M12** (avoiding the
        negative-ROI Parity Hiding trap that degraded old M8–M10).
     4. **Sequence-level IST pruning & `DIAMOND` MV search fix**: disables
        `enable_inter_ist` at M5+ and `enable_ist` at M6+ (6.5× ROI), and
        extends `av2_cm->fast_mv_search` (`DIAMOND`) across M6–M12 (fixing
        the upstream fallback to slower `NSTEP`).
     5. **Clean square-only `case 0` partitions & preserved cheap wins**:
        restores `reuse_prev_partition=1`, `pd0_leaf_zero_res=1`,
        `skip_breakout_split=1`, `dist_exit_th=300` on `set_partition_ctrls
        case 0`, keeps `max_can_count >= 576`, `cdef_recon_level=0`,
        `avg_cdf=1`, `refmvbank=1` (through M10), `me_static_b64_th=4096`
        (M5+), and skips the dead `derive_inter_coeff_level()` full-frame
        Sobel/Laplacian noise scan in `MDC` on M5+.
     6. **High-ROI tool shedding from M5 upward**: `mrp=11` (2+2 refs on
        8-bit RA), 32×32 TPL synth blocks (`tpl_params=5`), `pd0_subpel=0`,
        `skip_intra` on disposable frames, `txt_level=6` with
        `eob_adapt_skip_tx_search=0`, and disabling low-ROI tools (`WM`,
        `MRLS`, `GDF`, `CCSO`, `FSC`, `IFS`/`EIGHTTAP_REGULAR`) from M5+.
   - Resulting monotonic 8-tier progression (all 32/32 streams verified with
     `avmdec v1.0.0`):
     - `M5`: flagship quality (`-1.05%` Avg Y BD-rate **better** than old M5
       while **+35% faster**); retains TIP (with 3×A76 `MDC` workers), OPFL,
       RefineMV, TF=5, WienerNS=7, IST, DIP, base CCTX, PME, `dr=13`, `drem=0`.
     - `M6`: disables TIP/OPFL/RefineMV/IST/DIP/CCTX/PME and switches to
       `dr=0`, `part=8`, base-only WienerNS (`wn=10`), retaining TF=5, CfL=1,
       CDEF=2/5, 8×8 ME, `drem=0`.
     - `M7`: disables WienerNS, TF, 8×8 ME, and `<8×8` blocks on non-base;
       `cfl=5`, `cdef=!top?7:0`, `txt=base?6:0`, `subpel=4/5/6`, `drem=6/8`.
     - `M8`: disables MFMV, TXT, and `<16×16` on L5; `part=8` on base anchors
       only (`0` square-only on non-base), `nic_m0` on non-base, `dlf=!top?4:0`,
       `tpl_group=4`.
     - `M9`: square-only partitions (`part=0`) on all frames, `nic=11`,
       `approx_inter_rate=1`, `rate_est=3`, `tx_shortcut=1/2`, `mds0=I?1:2`,
       `rk3588_ed_mid_wavefront=1`, retaining `md_me_refinement=3`, HME L1,
       `cfl=5`, `drem=6/8`, and `TCQ_8ST + RDOQ` (~30 fps real-time).
     - `M10`: disables CfL, `md_me_refinement`, and HME L1; `drem=10/12`,
       tight ME/HME search windows, still keeping `TCQ_8ST + RDOQ` and
       `cdef=!top?7:0` (34–35.5 fps real-time, −35% BD-rate vs old M10).
     - `M11`: disables `TCQ + RDOQ + Parity Hiding` cleanly together,
       `cdef=base?7:0`, `nic_m0` on all inter, `subpel=6`, `rate_est=4`.
     - `M12`: disables TPL and CDEF, `dlf=base?4:0`, `me_sa=8×1`, `drem=14/15`
       (47.5–48.4 fps motion/detail, 90 fps surveillance).

5. **MD/TX Engine Hot-Path Optimization, NEON Half-Pel Bilinear MDS0 &
   Real-Time Pareto Upgrade** (`product_coding_loop.c`, `mode_decision.h/.c`,
   `tx_loop.c`, `enc_inter_prediction.c`, `enc_mode_config.c`, `coding_loop.c`,
   `md_process.h`, `avm_compat/av2/common/convolve2.c`,
   `avm_compat/av2/encoder/{block.h,encodemb.c,encodetxb.h,encodetxb.c}`):
   - **Zero-loss C MD/TX engine cleanup**:
     - Skips scratch neighbor-array copy & bank snapshot on forced partitions,
       tracks `last_dirty_partition`, guards `svt_aom_intra_win_stage_luma*`
       on `enable_intra || inter_intra_comp_ctrls.enabled`, skips
       `save_recon_to_blk_na` and 16 KB `coeff_tmp` + 4 KB `recon_tmp`
       `memcpy`s in `PD_PASS_0` when no recon-reading tool is active, skips
       `warp_param_stack` copy when `!wm_ctrls.enabled`, and reuses
       `cand_bf->pred` directly for zero-coeff inter recon (CCTX-guarded) and
       `pred_sse` for zero-coeff `no_tx_split` planes.
     - Removes `SVT_FACADE_COLD` and adds `w == 24` (`16+8`) and `w == 12`
       (`8+4`) split fast paths in `convolve2.c`.
     - **Parseval Zero-ITX in `PD_PASS_0`**: for interior inter blocks with no
       recon-reading tools (`!enable_intra && !md_allow_intrabc && !bawp &&
       !inter_intra`), runs `av2_encode_sb` with `DRY_RUN_NORMAL` (skipping
       `av2_inverse_transform_block_px` and `copy_cand_pred_to_cand_recon`),
       accumulates NEON `svt_av2_block_error` `(ssz - err)` into
       `svt_tx_dist_delta_q4` using exact `MAX_TX_SCALE - av2_get_tx_scale`,
       and bypasses spatial `md_full_dist(src, recon)`.
     - **UV-only `MDS3` inter prediction**: reuses exact integer-pel luma
       prediction already computed in `MDS0` so `MDS3` only predicts chroma
       (or skips prediction altogether when `!xd->is_chroma_ref`).
     - **ARM64 NEON 2-tap bilinear `MDS0` inter predictor**
       (`enc_inter_prediction.c`): fast 2-tap NEON `mds0_bilinear_plane_lbd`
       with dedicated single-instruction `vrhaddq_u8` half-pel fast paths
       (`sx==8,sy==0`, `sx==0,sy==8`, `sx==8,sy==8`) and 32 B-unrolled
       integer-pel copies.
   - **Targeted RD-break-even pruning & fast-tier retuning (`M6–M12`)**:
     - Wires the previously unused `tx_shortcut` RD-break-even zero-block skip
       and `MDS0` low-residual early exit (`early_bits = 2` on `M6–M10`, `3`
       on `M11–M12`), plus an accurate 1-register context `av2_cost_coeffs_txb_fast`
       estimator for `coeff_rate_est_lvl >= 2`.
     - Enables single-pass MD (`MULTI_PASS_PD_OFF`) on non-base frames for
       `M8–M10` and all inter frames for `M11–M12` (improving BD-rate by
       `−2%` to `−3%` while adding `+4%–7%` speed), paired with `USE_2_TAPS`
       subpel ME (`M7–M12`), edge-guarded `NO_8X8` (`M8–M10` non-base,
       `M11–M12` all inter) and `NO_16X16` (`M12` non-ref), tightened
       `set_partition_ctrls case 0` breakout thresholds, and **56-angle
       directional intra pruning** (`MAX_INTRA_LEVEL 7`, `case 4` 8-angle
       keyframes on `M10–M12`, `case 5` DC+SMOOTH inter base on `M11–M12`,
       eliminating `dr_idif_dotprod` from top `M12` hotspots).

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
| `fwd_txfm_neon.S` | `svt_fwd_txfm_dct2_size16_{col,row}_asm`, `svt_fwd_txfm_dct2_size32_{col,row}_asm` | Zero-spill 16-pt and 32-pt forward DCT-2 col/row passes (eliminates Clang 18's 256-`dup`/135-`stp` spill expansion in 16-pt DCT-2 and GCC 9.4's 2,579-spill expansion in 32-pt DCT-2) |
| `cdef_filter_neon.S` | `svt_cdef_filter_{8xh,4xh}_{pri_sec,pri}_asm` | Zero-spill 16-bit CDEF primary and primary+secondary block filters (`av2_cdef_filter_16_{0,1}_neon`) |
| `gdf_neon.S` (+ `gdf_block_neon.c`) | `svt_gdf_rdo_error_unit_8x_asm`, `svt_gdf_inference_unit_2row_asm` | Zero-spill 64-bit `smlal` RDO error accumulation and 2-row fused GDF inference sharing 2× vertically subsampled `cls`/`lap`, bias, and LUT/weight loads across row pairs |
| `trellis_decide.S` (+ `trellis_quant_neon.c`) | `svt_tcq_decide8`, `svt_tcq_diag_def_asm` | Trellis-coded quantization (TCQ) 8-state decision step plus fused default-region diagonal loop inlining `quant_candidates` + rate lookup + `decide_four_core` in registers without stack spills |
| `tx_cache_crc32.S` | `av2_tx_cache_hash_crc32` | Dual-chain `CRC32CX` transform cache hashing |

### NEON DotProd kernels (`Source/Lib/ASM_NEON_DOTPROD/`)

| File | Symbols / Functions | Role & Key Optimization |
|---|---|---|
| `convolve2d_dotprod.S` | `svt_convolve_2d_sr_{6,8}tap_dotprod_asm`, `svt_jnt_convolve_2d_{6,8}tap_dotprod_asm`, `svt_convolve_x_sr_{6tap_fastpath,8tap_dotprod}_asm`, `svt_jnt_convolve_y_{6,8}tap_asm` | Fused 6/8-tap 2D DotProd interpolation plus 16-wide 1D horizontal 6-tap unsigned-MAC / 8-tap shared-`tbl` DotProd and transpose-free 1D vertical 6/8-tap compound filters (replacing slow `vqtbl2q` on Cortex-A76/A55) |
| `dr_idif_dotprod.S` | `av2_dr_prediction_z{1,2,3}_idif_neon_dotprod` | Directional intra prediction with IDIF using `sdot` and zero over-read |
| `search_dotprod.S` | `svt_ext_all_sad_calculation_8x8_16x16_neon_dotprod`, `svt_sad{8,16,w}xhx8d_*_asm` | 8-candidate horizontal full-pel motion search (`uabd`/`udot`/`uabal`) halving `src` & `ref` loads across `8/16/32/48/64×h` |
| `interp_dotprod.S` (+ `aom_convolve8_neon_dotprod.c`) | `svt_convolve{4,8}_horiz_dotprod_asm`, `svt_convolve{4,6,8}_vert_asm` | Full 4/6/8-tap horizontal (`sdot`, `w==4` & `w>=8`) and vertical (16-wide `ld1` 4/6-tap + direct `mul`/`mla` 8-tap + paired-row `w==4`) subpixel interpolation |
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

### Compiler comparison: native GCC 9.4 vs cross GCC 13.3 vs cross Clang 18.1.3

Interleaved head-to-head benchmark on the live RK3588 (`nice -n 10`, 1280×720,
100 frames, CRF 140) comparing native RK3588 GCC 9.4.0 PGO+LTO against x86_64
cross-compiled `-static` binaries from GCC 13.3.0 and Clang 18.1.3 (LLD +
Full-LTO). All 40 cross-compiled bitstreams were **100% byte-identical (`cmp`)**
to native GCC 9.4, and all decoded cleanly with `avmdec v1.0.0` (0 errors):

| Clip & Preset | GCC 9.4 PGO+LTO (native) | GCC 13.3 LTO (`-static`) | GCC 13.3 PGO+LTO (`-static`) | Clang 18 Full-LTO (`-static`) | **Clang 18 PGO+Full-LTO (`-static`)** | Clang 18 PGO vs GCC 9.4 PGO |
|---|---:|---:|---:|---:|---:|---:|
| `motion` **M5** | 6.531 fps | 6.548 fps | 6.833 fps | 6.649 fps | **6.891 fps** | **+5.5%** |
| `motion` **M8** | 15.342 fps | 15.191 fps | 15.863 fps | 15.540 fps | **16.194 fps** | **+5.6%** |
| `motion` **M10** | 24.581 fps | 24.605 fps | 25.783 fps | 25.616 fps | **25.960 fps** | **+5.6%** |
| `motion` **M11** | 29.631 fps | 28.892 fps | 30.436 fps | 29.873 fps | **31.132 fps** | **+5.1%** |
| `motion` **M12** | 34.742 fps | 34.237 fps | 36.229 fps | 34.917 fps | **36.857 fps** | **+6.1%** |
| `detail` **M5** | 4.742 fps | 4.663 fps | 4.890 fps | 4.839 fps | **4.934 fps** | **+4.0%** |
| `detail` **M8** | 13.739 fps | 13.600 fps | 14.081 fps | 13.739 fps | **14.379 fps** | **+4.7%** |
| `detail` **M10** | 23.774 fps | 24.123 fps | 25.016 fps | 23.994 fps | **25.130 fps** | **+5.7%** |
| `detail` **M11** | 28.680 fps | 28.154 fps | 29.380 fps | 28.408 fps | **30.060 fps** | **+4.8%** |
| `detail` **M12** | 33.571 fps | 33.306 fps | 34.839 fps | 33.729 fps | **35.398 fps** | **+5.4%** |

Additional Clang 18 PGO+Full-LTO points on the same board (`avmdec v1.0.0` OK):
`M6` **7.89 / 5.62 fps**, `M7` **11.00 / 10.67 fps**, `M9` **21.46 / 20.55 fps**
(`motion` / `detail`). Note that with Clang 18 PGO+Full-LTO, **both 720p
sequences exceed 30 fps already at `M11`** (`31.13 / 30.06 fps`), and `M12`
reaches **`36.86 / 35.40 fps`**. Clang 18 Full-LTO (`-flto`) also beat ThinLTO
(`-flto=thin`) by +3.2% at M12 (`34.82` vs `33.72 fps`).

### Clean idle RK3588 benchmark (Clang 18 PGO+Full-LTO + Module 7 ASM/fast-path)

Earlier live-board tables above were measured while background RTSP playback
(`ffplay`) and `gb28181-rk3588` occupied ~4.3 CPU cores. With background
services stopped on an idle RK3588 (`55–56 °C`, no throttling, 1280×720,
100 frames, CRF 140, interleaved A/B), comparing Clang 18.1.3 PGO+Full-LTO
before (`v1`) and after (`v2`) adding `interp_dotprod.S` (4/6/8-tap H/V),
`gdf_neon.S` (2-row fused inference), `trellis_decide.S` (`svt_tcq_diag_def_asm`),
and the 8-bit inter-prediction fast paths (16/16 `cmp`-identical bitstreams,
16/16 `avmdec v1.0.0` 0 errors):

| Clip & Preset | Native GCC 9.4 PGO+LTO (idle) | Clang 18 PGO `v1` (idle) | **Clang 18 PGO `v2` (idle)** | `v2` vs `v1` | `v2` vs GCC 9.4 PGO |
|---|---:|---:|---:|---:|---:|
| `motion` **M5** | 6.712 fps | 7.132 fps | **7.121 fps** | −0.15% | +6.1% |
| `motion` **M6** | — | 8.384 fps | **8.473 fps** | +1.06% | — |
| `motion` **M7** | — | 11.674 fps | **11.872 fps** | +1.70% | — |
| `motion` **M8** | 16.151 fps | 17.041 fps | **17.139 fps** | +0.58% | +6.1% |
| `motion` **M9** | — | 22.928 fps | **22.741 fps** | −0.82% | — |
| `motion` **M10** | 26.054 fps | 26.879 fps | **27.272 fps** | +1.46% | +4.7% |
| `motion` **M11** | 31.383 fps | 32.253 fps | **32.312 fps** | +0.18% | +3.0% |
| `motion` **M12** | 35.776 fps | 38.381 fps | **38.653 fps** | +0.71% | +8.0% |
| `detail` **M5** | 4.945 fps | 5.149 fps | **5.189 fps** | +0.78% | +4.9% |
| `detail` **M6** | — | 5.926 fps | **6.034 fps** | +1.82% | — |
| `detail` **M7** | — | 11.273 fps | **11.518 fps** | +2.17% | — |
| `detail` **M8** | 14.329 fps | 15.064 fps | **15.142 fps** | +0.52% | +5.7% |
| `detail` **M9** | — | 21.795 fps | **22.014 fps** | +1.00% | — |
| `detail` **M10** | 25.130 fps | 26.396 fps | **26.767 fps** | +1.41% | +6.5% |
| `detail` **M11** | 29.937 fps | 31.316 fps | **31.780 fps** | +1.48% | +6.2% |
| `detail` **M12** | 35.477 fps | 37.130 fps | **37.698 fps** | +1.53% | +6.3% |

On an idle RK3588, Clang 18 PGO+Full-LTO `v2` achieves **`32.31 / 31.78 fps` at
`M11`** and **`38.65 / 37.70 fps` at `M12`** (`motion` / `detail`), beating
native GCC 9.4 PGO+LTO by **+3.0% to +8.0%** while remaining 100% byte-exact.

### Clean idle RK3588 benchmark: Memory-Wall Phase 1 (Zero-Copy Rate Tables & `FRAME_CONTEXT`)

Interleaved clean idle A/B on RK3588 (`54.5–56.4 °C`, 1280×720, 100 frames,
CRF 140) comparing Clang 18.1.3 PGO+Full-LTO before (`v2-pgo`) and after
Phase 1 zero-copy (`p1b-pgo`), eliminating ~47.1 MB/frame of redundant DRAM
read+write copies. **16/16 M5–M12 bitstreams + M3 adaptive-CDF bitstream are
100% byte-identical (`cmp`)**, and **16/16 decode cleanly with `avmdec v1.0.0`**:

| Clip & Preset | Native GCC 9.4 PGO (idle) | Clang 18 PGO `v2` (idle) | **Clang 18 PGO `p1b` (idle)** | `p1b` vs `v2` | `p1b` vs GCC 9.4 PGO |
|---|---:|---:|---:|---:|---:|
| `motion` **M5** | 6.712 fps | 7.159 fps | **7.258 fps** | **+1.38%** | **+8.1%** |
| `motion` **M6** | — | 8.362 fps | **8.439 fps** | +0.92% | — |
| `motion` **M7** | — | 12.000 fps | **11.985 fps** | −0.13% | — |
| `motion` **M8** | 16.151 fps | 17.075 fps | **17.333 fps** | **+1.51%** | **+7.3%** |
| `motion` **M9** | — | 23.172 fps | **23.333 fps** | +0.69% | — |
| `motion` **M10** | 26.054 fps | 27.160 fps | **28.503 fps** | **+4.94%** | **+9.4%** |
| `motion` **M11** | 31.383 fps | 32.783 fps | **34.170 fps** | **+4.23%** | **+8.9%** |
| `motion` **M12** | 35.776 fps | 37.984 fps | **42.203 fps** | **+11.11%** | **+18.0%** |
| `detail` **M5** | 4.945 fps | 5.208 fps | **5.244 fps** | +0.69% | **+6.0%** |
| `detail` **M6** | — | 5.972 fps | **6.009 fps** | +0.62% | — |
| `detail` **M7** | — | 11.508 fps | **11.556 fps** | +0.42% | — |
| `detail` **M8** | 14.329 fps | 15.319 fps | **15.273 fps** | −0.30% | **+6.6%** |
| `detail` **M9** | — | 22.116 fps | **22.179 fps** | +0.28% | — |
| `detail` **M10** | 25.130 fps | 26.336 fps | **27.687 fps** | **+5.13%** | **+10.2%** |
| `detail` **M11** | 29.937 fps | 31.787 fps | **32.763 fps** | **+3.07%** | **+9.4%** |
| `detail` **M12** | 35.477 fps | 37.077 fps | **41.001 fps** | **+10.58%** | **+15.6%** |

Clean idle ARMv8 PMUv3 hardware counters (`motion_720p`):
- **M11 (100f)**: CPU cycles `25.88G -> 24.25G` (**−6.3%**), IPC `1.559 -> 1.611`,
  `STALL_BACKEND` `41.15% -> 39.35%`, `L1D_REFILL_RD` `6.95 -> 6.00 MPKI` (**−13.7%**),
  `L2D_REFILL` `4.53 -> 4.19 MPKI` (**−7.5%**), DRAM reads (`LL_CACHE_MISS_RD`)
  `2.80 -> 2.21 MPKI` (**−21.1%**).
- **M5 (40f)**: CPU cycles `55.47G -> 54.55G` (**−1.7%**), IPC `1.748 -> 1.760`,
  `STALL_BACKEND` `35.25% -> 34.85%`, DRAM reads `1.73 -> 1.54 MPKI` (**−11.0%**).

### Clean idle RK3588 benchmark: 8-Core Asymmetric big.LITTLE Scheduling (Route A)

Interleaved clean idle A/B on RK3588 (`50.8–52.7 °C`, 1280×720, 100 frames,
CRF 140) comparing Clang 18.1.3 PGO+Full-LTO before (`p2c-pgo`) and after
8-core asymmetric scheduling (`routeA-pgo`). **All 16/16 M5–M12 bitstreams plus
M3 adaptive-CDF, `--lp 1`, and `taskset -c 4-7` fallback checks are 100%
byte-identical (`cmp`) and decode cleanly with `avmdec v1.0.0` (0 errors)**:

| Clip & Preset | Native GCC 9.4 PGO (idle) | Clang 18 PGO `p2c` (idle) | **Clang 18 PGO `routeA` (idle)** | `routeA` vs `p2c` | `routeA` vs GCC 9.4 PGO | Threads | A76 + A55 active cores |
|---|---:|---:|---:|---:|---:|---:|---|
| `motion` **M5** | 6.712 fps | 7.249 fps | **7.728 fps** | **+6.61%** | **+15.1%** | 47 → 46 | `3.19+0.24 → 3.16+1.55` |
| `motion` **M6** | — | 8.497 fps | **9.047 fps** | **+6.47%** | — | 47 → 46 | `3.19+0.30 → 3.15+1.66` |
| `motion` **M7** | — | 12.117 fps | **12.801 fps** | **+5.64%** | — | 47 → 46 | `3.11+0.37 → 3.09+1.71` |
| `motion` **M8** | 16.151 fps | 17.181 fps | **18.170 fps** | **+5.76%** | **+12.5%** | 47 → 39 | `3.26+0.25 → 3.28+1.54` |
| `motion` **M9** | — | 23.032 fps | **24.390 fps** | **+5.90%** | — | 47 → 39 | `3.40+0.30 → 3.36+1.66` |
| `motion` **M10** | 26.054 fps | 28.598 fps | **30.848 fps** | **+7.87%** | **+18.4%** | 47 → 39 | `3.42+0.35 → 3.24+2.64` |
| `motion` **M11** | 31.383 fps | 34.081 fps | **37.354 fps** | **+9.60%** | **+19.0%** | 47 → 39 | `3.28+0.26 → 3.23+2.61` |
| `motion` **M12** | 35.776 fps | 42.410 fps | **44.553 fps** | **+5.05%** | **+24.5%** | 42 → 33 | `3.38+0.46 → 3.19+2.81` |
| `detail` **M5** | 4.945 fps | 5.270 fps | **5.815 fps** | **+10.34%** | **+17.6%** | 47 → 46 | `3.35+0.15 → 3.34+1.66` |
| `detail` **M6** | — | 6.029 fps | **6.533 fps** | **+8.36%** | — | 47 → 46 | `3.30+0.18 → 3.31+1.53` |
| `detail` **M7** | — | 11.480 fps | **12.516 fps** | **+9.02%** | — | 47 → 46 | `3.17+0.31 → 3.18+1.91` |
| `detail` **M8** | 14.329 fps | 15.281 fps | **16.324 fps** | **+6.83%** | **+13.9%** | 47 → 39 | `3.41+0.19 → 3.37+1.69` |
| `detail` **M9** | — | 22.002 fps | **23.333 fps** | **+6.05%** | — | 47 → 39 | `3.38+0.34 → 3.33+1.84` |
| `detail` **M10** | 25.130 fps | 27.540 fps | **29.415 fps** | **+6.81%** | **+17.1%** | 47 → 39 | `3.39+0.39 → 3.23+2.68` |
| `detail` **M11** | 29.937 fps | 32.768 fps | **35.084 fps** | **+7.07%** | **+17.2%** | 47 → 39 | `3.34+0.23 → 3.21+2.57` |
| `detail` **M12** | 35.477 fps | 40.919 fps | **42.585 fps** | **+4.07%** | **+20.0%** | 42 → 33 | `3.41+0.45 → 3.19+2.79` |

With 8-core asymmetric scheduling + Clang 18 PGO+Full-LTO, `motion_720p` now
exceeds **30 fps already at `M10`** (`30.85 fps`), **`M11` hits `37.35 / 35.08
fps`**, **`M12` hits `44.55 / 42.59 fps`**, and **`M5` reaches `7.73 / 5.82
fps`** (a **+15.1% to +24.5%** zero-loss cumulative speedup over native GCC 9.4
PGO+LTO across all presets).

### Clean idle RK3588 benchmark: Persistent Filter Shadows & Residual ASM Cleanup (Route D)

Interleaved clean idle A/B on RK3588 (`53.6–58.2 °C`, 1280×720, 100 frames,
CRF 140) comparing Clang 18.1.3 PGO+Full-LTO before (`routeA-pgo`) and after
Route D (`routeD-pgo`: persistent DLF/CDEF/CCSO/LR-GDF shadow pools, zero-spill
DCT-16 col/row ASM, 8-way fused SAD ASM, and 1D LBD horizontal/vertical
convolve ASM). **All 11/11 final PGO bitstreams (M5/M8/M10/M12 on both clips +
M3 adaptive-CDF + `--lp 1` + `taskset -c 4-7`) are 100% byte-identical (`cmp`)
and decode cleanly with `avmdec v1.0.0` (0 errors)**:

| Clip & Preset | Native GCC 9.4 PGO (idle) | Clang 18 PGO `routeA` (idle) | **Clang 18 PGO `routeD` (idle)** | `routeD` vs `routeA` | `routeD` vs GCC 9.4 PGO |
|---|---:|---:|---:|---:|---:|
| `motion` **M5** | 6.712 fps | 7.869 fps | **7.996 fps** | **+1.61%** | **+19.1%** |
| `motion` **M6** | — | 9.133 fps | **9.376 fps** | **+2.66%** | — |
| `motion` **M7** | — | 12.793 fps | **13.568 fps** | **+6.06%** | — |
| `motion` **M8** | 16.151 fps | 18.084 fps | **19.562 fps** | **+8.17%** | **+21.1%** |
| `motion` **M9** | — | 24.372 fps | **26.170 fps** | **+7.38%** | — |
| `motion` **M10** | 26.054 fps | 30.532 fps | **32.026 fps** | **+4.89%** | **+22.9%** |
| `motion` **M11** | 31.383 fps | 37.502 fps | **39.335 fps** | **+4.89%** | **+25.3%** |
| `motion` **M12** | 35.776 fps | 45.106 fps | **45.903 fps** | **+1.77%** | **+28.3%** |
| `detail` **M5** | 4.945 fps | 5.793 fps | **5.901 fps** | **+1.86%** | **+19.3%** |
| `detail` **M6** | — | 6.582 fps | **6.746 fps** | **+2.49%** | — |
| `detail` **M7** | — | 12.466 fps | **12.922 fps** | **+3.66%** | — |
| `detail` **M8** | 14.329 fps | 16.410 fps | **17.455 fps** | **+6.37%** | **+21.8%** |
| `detail` **M9** | — | 23.466 fps | **25.166 fps** | **+7.24%** | — |
| `detail` **M10** | 25.130 fps | 29.657 fps | **31.043 fps** | **+4.67%** | **+23.5%** |
| `detail` **M11** | 29.937 fps | 34.954 fps | **36.956 fps** | **+5.72%** | **+23.4%** |
| `detail` **M12** | 35.477 fps | 42.706 fps | **43.433 fps** | **+1.70%** | **+22.4%** |

Both `motion_720p` (**`32.03 fps`**) and `detail_720p` (**`31.04 fps`**) now
clear **30 fps real-time already at `M10`**, `M8` approaches **20 fps**
(`19.56 / 17.46 fps`), `M5` reaches **`8.00 / 5.90 fps`**, and kernel `sys`
time drops by **−50% to −63%** on M5–M10 (`DLF_Big` `sys` `0.67s -> 0.01s`).

### Clean idle RK3588 benchmark: Dynamic Pruning & Pareto Preset Re-Architecture (Route B)

Interleaved clean idle A/B on RK3588 (`56.4–61.9 °C`, 1280×720, 100 frames,
CRF 140) comparing Clang 18.1.3 PGO+Full-LTO before (`routeD-pgo`) and after
Route B (`routeB-pgo`), paired with 3-clip × 4-CRF (120/140/160/180, 65 frames)
BD-rate vs Old M5 across `motion_720p`, `detail_720p`, and `surv_720p`. **All
32/32 streams (all 8 presets `M5`–`M12` × 3 720p clips + non-16-aligned
`640×360` edge clip) decode with 0 errors and exact displayed frame counts on
official `avmdec v1.0.0`**:

| Preset | Old RK3588 (`mot / det / surv` FPS) | **New RK3588 (`mot / det / surv` FPS)** | Speed Gain (`mot / det / surv`) | Old Avg Y / YUV BD-rate | **New Avg Y / YUV BD-rate** | Per-Clip New Y BD-rate (`mot / det / surv`) |
|---|---:|---:|---:|---:|---:|---:|
| **M5** | `8.02 / 5.87 / 13.72` | **`10.82 / 7.94 / 18.71`** | **+35.0% / +35.3% / +36.4%** | `0.00% / 0.00%` | **`−1.05% / −0.16%`** | `+2.24% / −2.00% / −3.40%` |
| **M6** | `9.35 / 6.76 / 16.62` | **`13.56 / 12.31 / 26.67`** | **+45.0% / +82.1% / +60.5%** | `+4.38% / +4.39%` | **`+8.89% / +10.11%`** | `+16.47% / +11.36% / −1.16%` |
| **M7** | `13.39 / 13.08 / 27.63` | **`20.32 / 17.52 / 41.64`** | **+51.8% / +34.0% / +50.7%** | `+19.46% / +19.89%` | **`+17.07% / +21.36%`** | `+23.80% / +24.64% / +2.76%` |
| **M8** | `19.42 / 17.34 / 38.34` | **`27.00 / 25.62 / 58.55`** | **+39.1% / +47.8% / +52.7%** | `+34.14% / +33.44%` | **`+32.69% / +37.87%`** | `+43.41% / +44.57% / +10.10%` |
| **M9** | `26.19 / 24.90 / 50.84` | **`30.72 / 29.24 / 67.76`** | **+17.3% / +17.4% / +33.3%** | `+61.91% / +60.01%` | **`+38.94% / +44.88%`** | `+49.28% / +54.94% / +12.60%` |
| **M10** | `32.35 / 30.04 / 60.19` | **`35.50 / 34.23 / 72.71`** | **+9.8% / +13.9% / +20.8%** | `+85.55% / +83.87%` | **`+50.58% / +57.56%`** | `+62.45% / +75.00% / +14.30%` |
| **M11** | `39.28 / 36.66 / 70.64` | **`41.12 / 39.58 / 76.85`** | **+4.7% / +8.0% / +8.8%** | `+102.89% / +106.42%` | **`+77.95% / +84.58%`** | `+100.12% / +106.86% / +26.89%` |
| **M12** | `45.40 / 43.36 / 87.56` | **`48.41 / 47.54 / 90.03`** | **+6.6% / +9.7% / +2.8%** | `+137.20% / +141.88%` | **`+123.20% / +130.13%`** | `+153.53% / +168.39% / +47.68%` |

Key Pareto shifts achieved on real RK3588 hardware:
- **Flagship quality (`M5`)**: **`+35%` faster** (`10.82 / 7.94 / 18.71 fps`,
  exceeding old `M6` on all three clips) while simultaneously **improving**
  compression efficiency by **`−1.05%` Avg Y / `−0.16%` Avg YUV BD-rate**
  relative to old `M5`.
- **Mid-range (`M6–M8`)**: `M6` matches old `M7` speed at less than half its
  BD-rate (`+8.89%` vs `+19.46%`); `M7` (`20.32 / 17.52 / 41.64 fps`) matches
  old `M8` speed at better than old `M7` quality; `M8` (`27.00 / 25.62 / 58.55
  fps`) exceeds old `M9` speed at better than old `M8` quality.
- **30+ fps real-time tiers (`M9–M10`)**: `M9` reaches **~30 fps**
  (`30.72 / 29.24 / 67.76 fps`) at **`+38.94%` Avg Y BD-rate** (`−23.0%` vs
  old `M9`, `−46.6%` vs old `M10`'s 30 fps tier), while `M10` clears
  **`35.50 / 34.23 / 72.71 fps`** at **`+50.58%` Avg Y** (`−35.0%` Avg,
  `−39.9%` on `detail`, `−43.4%` on `surv` vs old `M10`).
- **Ultra-fast tiers (`M11–M12`)**: `M11` (`41.12 / 39.58 / 76.85 fps`) cuts
  BD-rate by **`−24.9%`** (beating old `M10`'s BD-rate at 40+ fps), and `M12`
  reaches **`48.41 / 47.54 / 90.03 fps`** with **`−14.0%`** better BD-rate.

### Clean idle RK3588 benchmark: Engine Hot-Path, NEON Bilinear MDS0 & 4-Codec Fair Comparison

Clean idle RK3588 benchmark (1280×720 8-bit I420, 100 frames, CRF 140 for
speed; 65 frames, 4–5 CRF points, decoded-pixel PCHIP YUV BD-rate vs
`x265 medium = 0.0%`; all four encoders compiled with identical **Clang 18.1.3
+ LLD + Full-LTO + RK3588 2-Stage PGO + ARMv8.2 DotProd NEON** and `--tune
psnr / --tune 1`, `--keyint 250`). **All 109/109 SVT-AV2 bitstreams (`104`
720p `M5–M12` + `5` non-32-aligned `640×360` edge tests) decoded with 0 errors
on official `avmdec v1.0.0`**:

| Preset | Previous `routeB` H-FPS (`det / mot / surv`) | **New RK3588 H-FPS (`det / mot / surv`)** | Speed Gain | Previous YUV BD-rate vs `x265 med` | **New YUV BD-rate vs `x265 med`** | Per-Clip New BD-rate (`det / mot / surv`) |
|---|---:|---:|---:|---:|---:|---:|
| **M5** | `11.0` (`7.9 / 10.7 / 18.6`) | **`10.8`** (`7.7 / 10.7 / 18.3`) | −1.8% | `−35.19%` | **`−35.43%`** *(−0.32% vs old M5)* | `−27.3% / −25.9% / −53.1%` |
| **M6** | `15.4` (`12.2 / 13.4 / 26.3`) | **`16.0`** (`13.0 / 13.7 / 27.0`) | **+3.9%** | `−27.85%` | **`−27.59%`** | `−16.9% / −14.2% / −51.7%` |
| **M7** | `22.7` (`17.1 / 20.2 / 41.0`) | **`24.7`** (`19.1 / 21.8 / 43.1`) | **+8.8%** | `−21.22%` | **`−20.77%`** | `−6.0% / −8.4% / −47.9%` |
| **M8** | `32.1` (`25.5 / 27.0 / 58.5`) | **`44.6`** (`35.5 / 36.7 / 85.4`) | **+38.9%** | `−12.60%` | **`−9.56%`** | `+11.7% / +4.7% / −45.1%` |
| **M9** | `37.1` (`29.5 / 30.9 / 69.1`) | **`50.5`** (`40.2 / 41.6 / 95.3`) | **+36.1%** | `−8.21%` | **`−5.71%`** | `+15.9% / +9.3% / −42.3%` |
| **M10** | `42.1` (`34.2 / 35.3 / 73.0`) | **`54.8`** (`44.2 / 45.7 / 97.6`) | **+30.2%** | `−0.92%` | **`+1.83%`** | `+27.7% / +19.2% / −41.4%` |
| **M11** | `46.7` (`37.8 / 40.3 / 77.1`) | **`68.6`** (`57.9 / 56.9 / 112.4`) | **+46.9%** | `+13.46%` | **`+16.45%`** | `+46.1% / +39.1% / −35.9%` |
| **M12** | `56.5` (`47.5 / 48.5 / 87.3`) | **`88.8`** (`75.9 / 74.2 / 140.0`) | **+57.2%** | `+36.91%` | **`+46.30%`** | `+93.2% / +77.3% / −31.5%` |

Matched-speed highlights against `SVT-AV1 v4.3.1`, `x265`, and `x264` on the
same RK3588:
- **Flagship compression (`~11–16 fps`)**: `SVT-AV2 M5` (`10.8 fps`, `−35.4%`)
  beats `SVT-AV1 p4` (`14.9 fps`, `−30.2%`), `x265 slow` (`13.6 fps`, `−9.9%`),
  and `x264 veryslow` (`15.1 fps`, `+11.8%`) by wide margins.
- **Super-real-time (`~45 fps`, >35 fps on every clip)**: `SVT-AV2 M8`
  (`44.6 fps`, **`−9.56%`**) now **beats `SVT-AV1 v4.3.1 p8`** (`46.1 fps`,
  `−8.05%`) on 3-clip BD-rate (and beats it on both `motion` and `surv`),
  matches `x265 slow` compression at **3.3× its speed**, and beats `x265
  medium` (`34.4 fps`, `0.00%`) by **+30% faster and −9.6% lower bitrate**.
- **High-speed (`50–89 fps`)**: `SVT-AV2 M11` (`68.6 fps`, `+16.45%`) beats
  both `x265 superfast` (`63.6 fps`, `+18.92%`) and `x264 medium` (`70.9 fps`,
  `+25.36%`) on speed/quality, while `SVT-AV2 M12` reaches **`88.8 fps`**
  (`75.9 / 74.2 / 140.0 fps`), matching `x265 ultrafast` (`89.3 fps`).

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
- `Rk3588AsmNeonTest` (11/11): `inv_txfm_lbd_neon` and `inv_txfm_neon` (all 25 `TX_SIZE`s × 16 `PRIMARY_TX_TYPE`s × DDT + 10-bit/lossless fallbacks), `av2_{fwd,inv}_cross_chroma_tx_block_neon`, `av2_highbd_quantize_fp_neon`, `avm_highbd_quantize_b_neon`, `avm_highbd_8_mse16x16_neon`, `gdf_rdo_error_unit_neon`, `AomConvolve8DotprodMatchesScalar`, `FwdTxfmAllSizesMatchScalar` (`dct2_size16` + `dct2_size32` col/row), `Convolve1dLbdDotprodMatchesScalar` (1D `convolve_x_sr` 6/8-tap + `jnt_convolve_y` 6/8-tap across all 3 modes), and `SadLoopKernelDotprodMatchesScalar` (8-way SAD `8/16/32/48/64×h`).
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
