[Top level](../README.md)

# RK3588 motion search, interpolation and worker placement

## Build and run

The motion search and interpolation assembly kernels are enabled by default in little-endian Linux AArch64
builds with GNU or Clang and the NEON DotProd target. CPU dispatch still
requires dot-product support. Configure with `-DSVT_AV2_DOTPROD_ASM=OFF` to
restore the motion search and interpolation intrinsic paths for comparison.

From the repository root, build on the board and run as a regular user.
The example expects 150 frames of 8-bit planar 4:2:0 video.

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
cmake --build build --parallel 6
SVT_AV2_RK3588=1 ./Bin/Release/svtav2 \
    -i input.yuv -w 1280 -h 720 --fps-num 25 --fps-denom 1 -n 150 \
    --preset 5 --crf 140 --keyint 50 --progress 2 -b output.ivf
```

Omit `SVT_AV2_RK3588=1` for normal OS scheduling. This opt-in policy applies to
multithreaded Linux AArch64 encodes with CPUs 0 through 7 available and four
CPUs at or above 75% of peak scheduler capacity. Missing capacity data, an
unexpected topology or a restricted CPU mask leaves placement unchanged.
The encoder reports the decision in the log.

## What changes

- [Full-pel motion search](../Source/Lib/ASM_NEON_DOTPROD/search_dotprod.S)
  processes eight adjacent horizontal candidates for each 16×16 block.
  Independent `UABD` and `UDOT` chains accumulate the top and bottom halves.
  Reducing `(sad << 3) | index` keeps the first minimum. Each block updates
  its stored vector only on a strict improvement. X wraps independently of Y.
  Both full and alternate-row SAD use the same reduction.
- [Subpixel prediction](../Source/Lib/ASM_NEON_DOTPROD/interp_dotprod.S)
  uses `SDOT` and `UZP1` to pack horizontal output and handles tail rows
  in two-pass prediction. The six-tap vertical path keeps five input rows
  between iterations. Other widths and filter shapes retain their existing
  paths. No filter, search position or prediction mode is disabled.
- [Thread placement](../Source/Lib/Globals/enc_handle.c) allows picture
  analysis and motion estimation to use both A55 and A76 cores. Workers
  starting with initial rate control, including TPL, mode decision,
  restoration and entropy coding, use the four high-capacity CPUs.
  The policy targets workers by stage and preserves thread pool sizes.
  It leaves the calling thread and system CPU settings alone.

## Board measurements

RK3588, four Cortex-A55 and four Cortex-A76 cores, Linux 5.10.226, GCC
9.4.0, static Release build with LTO. One encoder ran at a time with
the parameters above. FPS is input frames divided by encoder-reported
encoding time. Timing excludes input preparation and reference decoding.

Two 50-frame trials per configuration used the same 720p aerial footage.
The second trial reversed the order of configurations. The combined column
uses the total number of frames and total encoding time.

| Configuration | Run 1 FPS | Run 2 FPS | Combined FPS |
|---|---:|---:|---:|
| Previous ARM optimizations (`998d56d`) | 1.499 | 1.493 | 1.496 |
| Assembly, OS scheduling | 1.539 | 1.528 | 1.533 |
| Assembly, RK3588 placement | 1.606 | 1.619 | 1.612 |

For longer clips the following numbers are single 150-frame runs. Earlier
builds ran on the same board with identical inputs and encoding settings.
Use the differences as observations for these clips. Other workloads can
change the effect of pinning workers.

| Input | Original (`ccf93dd`) | Previous (`998d56d`) | Assembly with placement (`db8bdbc`) |
|---|---:|---:|---:|
| 1080p aerial | 0.642 | 0.874 | 0.893 |
| 720p aerial | 1.316 | 1.733 | 1.795 |
| 720p surveillance | 2.537 | 3.271 | 3.457 |
| 360p aerial | 3.617 | 4.236 | 4.440 |

All tested IVF outputs matched the corresponding original streams byte
for byte. The reference AVM decoder decoded all 900 frames across those ten
runs. The 64 focused DotProd checks cover both SAD sampling modes, unaligned
buffers, X wrap, incumbent ties, interpolation guard regions, reference
subpixel predictions and extreme input values.

To repeat the focused tests on a DotProd-capable board with the project's
unit test executable, enable `-DBUILD_TESTING=ON` and build the
`SvtAv2UnitTests` target. Use the following test filter.

```sh
./Bin/Release/SvtAv2UnitTests \
    --gtest_filter='NEON_DOTPROD/Allsad8x8_CalculationTest.*:NEON_DOTPROD/Convolve8Test.*'
```

## Affine prediction, trellis decisions and transform caching

The second assembly pass (`45bddd1`) keeps the same prediction, rate and
distortion decisions. Three kernels target different parts of the profile.

- [Affine prediction](../Source/Lib/ASM_NEON_DOTPROD/warp_dotprod.S)
  processes 15 rows for an interior 8脳8 output block. A shared phase uses
  indexed `SDOT` instructions. Varying phases use four filter pairs and
  `ADDP`. The existing edge extension handles boundaries and partial rows.
- [Trellis quantization](../Source/Lib/ASM_NEON/trellis_decide.S)
  uses `LD2` to separate costs and packed node data, `UMULL` and `SRSRA` for
  rounded costs, and strict comparisons for tie handling. It uses baseline
  AArch64 SIMD instructions and is built with the assembly option.
- [The transform cache](../Source/Lib/ASM_NEON/tx_cache_crc32.S) uses
  two independent `CRC32CX` chains for the existing CRC32C calculation.
  Runtime dispatch checks the CRC extension independently of DotProd.
  Use `-DENABLE_ARM_CRC32=OFF` to disable this path.

For a comparison build with all hand-written kernels disabled, configure
with both `-DSVT_AV2_DOTPROD_ASM=OFF` and `-DENABLE_ARM_CRC32=OFF`.
The additional focused checks on the RK3588 covered 28 warp cases,
three trellis cases and one transform cache test.

```sh
./Bin/Release/SvtAv2UnitTests \
    --gtest_filter='NEON_DOTPROD/AvmLbdWarpTest.*:NEON/AvmTrellisQuantTest.*:ArmTxCache.*'
```

## Optional offline GOP parallelism

In a diagnostic 50-frame 720p run, an average of 1.18 pictures were active
between picture scheduling and entropy coding completion. Removing the
same-layer early TIP dependency raised this to 1.23 but increased elapsed
encoding time from 31.39 to 32.44 seconds. Those measurements used a
separate instrumented build without LTO. The release retains the dependency.

The [offline helper](../Tools/rk3588_parallel.py) runs several encoder
processes on independent closed GOPs. It requires Python 3.8+, seekable
8-bit I420 input, a new output path and a filesystem that supports hard
links. Run as a regular user. Each process needs its own encoder buffers.
The helper defaults to two jobs and sets `SVT_AV2_RK3588=1` unless the
environment already specifies a value.

```sh
python3 Tools/rk3588_parallel.py --encoder ./Bin/Release/svtav2 \
    -i input.yuv --width 1280 --height 720 --fps 25 -n 150 \
    --preset 5 --crf 140 --keyint 50 --jobs 3 -o parallel.ivf
python3 Tools/test_rk3588_parallel.py
```

Each GOP restarts lookahead and rate control. This can change quality,
file size and individual coding decisions. The tool validates each worker's
displayed frame count, checks IVF packet boundaries and timestamps, and
offsets timestamps by the input frame index. The IVF header counts packets.
For example, a 50-frame segment can have 26 packets due to implicit frames.
The helper publishes the output after all segments pass validation.
Use the normal single-process encoder for a continuous stream.

### RK3588 results with the second assembly pass

Each row is a single 150-frame run per configuration on the same RK3588.
The encoder used preset 5, CRF 140, 25 fps, 8-bit I420, random access,
closed GOPs of 50 frames and the opt-in worker policy. Encoder fps excludes
startup. Wall fps includes startup and, for the three-job runs, IVF assembly.
Peak RSS sums the three processes sampled every 0.5 s and may count shared
pages multiple times. Y-PSNR uses the mean squared error across all luma
samples after AVM reference decoding. Size changes compare full IVF files.

| Input | Previous encoder fps | New encoder fps | Single wall fps | Three-job wall fps | Three-job peak RSS (GiB) | Single Y (dB) | Three-job Y (dB) | Size change |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1080p aerial | 0.893 | 0.932 | 0.930 | 1.388 | 3.55 | 41.109 | 41.091 | -0.41% |
| 720p aerial | 1.795 | 1.899 | 1.893 | 2.691 | 1.85 | 40.312 | 40.320 | -0.13% |
| 720p surveillance | 3.457 | 3.530 | 3.508 | 5.405 | 1.90 | 46.988 | 46.977 | +0.23% |

All three continuous encodes matched the original IVF files byte for byte.
All parallel streams decoded to 150 displayed frames. Additional runs with
9 frames in groups of 6 and 11 frames in groups of 5 decoded to the exact
input frame counts. These are clip-specific throughput and quality results.
The three-job numbers describe aggregate offline throughput.

In user-space samples of the same 50-frame 720p aerial input, the affine
path occupied 4.77% before and 3.25% after this change, trellis decisions and
the surrounding diagonal loop 4.76% and 4.49%, and transform cache lookups
3.19% and 0.02%. Samples include the corresponding assembly callees. These
shares depend on other work in the encoder and have sampling noise.

## Optional M5 fast search

The fork adds `--rk3588-fast 1` to both the encoder and the offline helper.
Use single-pass M5 random access, 8-bit single-view lossy encoding. Omit
the option or pass 0 for the original search. The CPU placement setting
`SVT_AV2_RK3588=1` remains independent. Higher random-access presets still
map to M5. The API field `rk3588_fast` uses one byte of reserved space and
defaults to zero.

```sh
SVT_AV2_RK3588=1 ./Bin/Release/svtav2     -i input.yuv -w 1280 -h 720 --fps-num 25 --fps-denom 1 -n 150     --preset 5 --rk3588-fast 1 --crf 140 --keyint 50 -b fast.ivf
```

This profile uses 64×64 superblocks, a five-reference limit and smaller
motion search windows. It prunes inter candidates before full rate-distortion
evaluation. Temporal layer 0 retains eight-tap eighth-pel refinement, other
reference frames use four taps at eighth-pel precision, and non-reference
frames stop at quarter-pel precision. Temporal filtering and temporal
interpolated prediction also use faster search settings.

The following single-process runs used the same source frames, 25 fps,
preset 5, CRF 140, key interval 50, and RK3588 placement as the previous
measurements. Each measurement covers 150 frames and uses encoder time.
The size column compares complete IVF files. The last two columns show
the change in luma PSNR after AVM decoding, first over all samples and
then for the worst individual frame.

| Input | M5 fps | Fast fps | Gain | Size | Y change (dB) | Worst frame (dB) |
|---|---:|---:|---:|---:|---:|---:|
| 1080p aerial | 0.932 | 1.522 | +63.3% | +3.04% | +0.004 | -0.592 |
| 720p aerial | 1.899 | 2.736 | +44.1% | +2.36% | -0.026 | -0.582 |
| 720p surveillance | 3.530 | 4.438 | +25.7% | +3.26% | +0.239 | -0.135 |

On the 720p aerial clip, adding `--rk3588-fast 1` to the three-job example
above produced 3.627 aggregate fps in 41.359 seconds including launch and
assembly. Relative to continuous M5 the file changed by +2.06% and luma PSNR
by -0.025 dB. Each GOP has its own lookahead and rate control.
All four outputs decoded to 150 displayed frames. These single runs compare
fixed CRF. They do not establish equal-bitrate quality or real-time latency.

## Experimental RK3588 OpenCL search

Choose levels 3 and 4 to offload CPU work in the M5 fast profile.
Levels 1 and 2 add integer-pel candidates while keeping the full CPU
search. All four levels use the same executable.

The build requires OpenCL headers and a loader. The GPU kernel uses the Arm
8-bit integer dot-product and accumulate extensions. The board test used
the Mali-G610, the OpenCL 3.0 driver and an unprivileged account with
access to the GPU. Configure the header directory and the loader path
explicitly if the board lacks a development package.

```sh
cmake -S . -B build-gpu -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DSVT_AV2_OPENCL_ME=ON -DSVT_AV2_LTO=ON
cmake --build build-gpu --parallel 6
python3 Tools/test_rk3588_gpu.py --encoder ./Bin/Release/svtav2
SVT_AV2_RK3588=1 SVT_AV2_RK3588_GPU=1 ./Bin/Release/svtav2 \
    -i input.yuv -w 1280 -h 720 --fps-num 25 --fps-denom 1 -n 150 \
    --preset 5 --rk3588-fast 1 --crf 140 --keyint 50 -b gpu.ivf
```

The CMake option defaults to OFF. An OpenCL build needs the loader at
process startup even when the GPU search is disabled. Leave
`SVT_AV2_RK3588_GPU` unset or set it to 0 for the CPU baseline. A missing
device or a kernel build or submission failure keeps the CPU search active.
Inspect the log for the device name and the number of frames submitted.
Low-motion input can bypass initialization entirely at levels 3 and 4.

### Additional full-resolution search

| SVT_AV2_RK3588_GPU | Horizontal offsets | Vertical offsets | Maximum candidates per block per reference |
|---|---:|---:|---:|
| 1 | -16 to +15 | -8 to +7 | 512 |
| 2 | -24 to +23 | -16 to +15 | 1536 |

The picture-decision worker copies the current luma plane and up to the
first two reference planes into OpenCL buffers. It queues the kernels and a
non-blocking read before dispatching motion-estimation segments. One group
of 128 work items finds the lowest full-row SAD for each complete 16×16
block. Offsets are relative to zero motion, clipped to the visible frame.
The search skips resized pictures. CPU workers wait at the first eligible
merge, retain the original candidate on ties, and require improvement in
both the existing subsampled SAD and the full-row SAD. Existing 8×8,
32×32, 64×64 and temporal-filter searches keep their original paths.
The GPU result is a candidate for subsequent pruning and mode decision.

Set `SVT_AV2_RK3588_GPU_TRACE=1` for per-picture counts. This diagnostic
recomputes the SAD of each GPU winner on the CPU. Leave it unset for timing.
The smoke test compares repeated encodes with and without tracing, checks
both search windows and verifies that the candidates change the output.

### Additional search measurements

Each row uses the same executable, 720p I420 at 25 fps, preset 5 with
`--rk3588-fast 1`, CRF 140 and a key interval of 50. Camera and aerial
each cover 150 frames. The pan stress case crops 50 frames of 1080p aerial
video to 720p with a controlled shift of 20 pixels horizontally and 12
vertically per frame, reversing after frame index 30. The GPU results
include CPU search and candidate merging. Changes in complete IVF file
size and decoded luma PSNR are relative to the CPU fast profile. AVM decoded
every displayed frame. PSNR uses mean squared error over all luma samples.

| Clip | CPU fps | Level 1 fps | Level 1 bytes | Level 1 Y dB | Level 2 fps | Level 2 bytes | Level 2 Y dB |
|---|---:|---:|---:|---:|---:|---:|---:|
| Camera | 4.375 | 4.340 | −0.130% | −0.0063 | 4.195 | −0.271% | −0.0154 |
| Aerial | 2.796 | 2.776 | +0.535% | +0.0317 | 2.748 | −0.027% | +0.0236 |
| Pan | 2.899 | 2.788 | +1.009% | +0.0139 | 2.637 | +1.712% | +0.1017 |

These are individual encoder-time runs on a shared board. The level 1 pan
timing uses an isolated rerun because another check overlapped the first
measurement. Both encodes produced identical files. Small speed differences
may reflect scheduling noise. The two 150-frame CPU baselines reproduced
the earlier fast-profile streams byte for byte. The smoke test also verified
the SADs of 7,260 candidates per level, with zero mismatches.

For the pan clip, level 2 at CRF 141 produced 190,895 bytes, 41.2250 dB
and 2.705 fps. At CRF 140 it produced 196,198 bytes and 41.3401 dB.
Interpolating PSNR linearly against log file size at the CPU baseline of
192,896 bytes suggests about +0.030 dB. This two-point estimate applies
only to this clip. It cannot establish a BD-rate gain. Keep the GPU path
opt-in while evaluating more content and lower-overhead scheduling.

### Offloading hierarchical motion estimation

Use `SVT_AV2_RK3588_GPU=3` or `4` with the same OpenCL build and
`--rk3588-fast 1`. These modes replace CPU search work. Levels 1 and 2
remain available for the additional full-resolution search experiment.

```sh
SVT_AV2_RK3588=1 SVT_AV2_RK3588_GPU=4 ./Bin/Release/svtav2 \
    -i input.yuv -w 1280 -h 720 --fps-num 25 --fps-denom 1 -n 150 \
    --preset 5 --rk3588-fast 1 --crf 140 --keyint 50 -b hme.ivf
```

| Mode | Work done by GPU | CPU path |
|---|---|---|
| 3 | HME level 0, coarse search | Consume the four winning vectors and SADs, then refine |
| 4 | HME levels 0 and 1, coarse search and first refinement | Consume both results when their search centres match |

The CPU starts with the first quarter of each mini-GOP in coding order.
The remaining pictures can use up to two GPU references. The producer
tracks the last temporal filter that can modify the source or either
reference. As soon as those downsampled planes are stable, it enqueues
OpenCL work so it can overlap filtering and motion search on other
pictures. The producer uploads the current luma planes once per
submission and caches up to eight padded reference planes for the current
mini-GOP. A workgroup of 64 lanes handles one of the four search regions
in a complete 64×64 superblock.

Before OpenCL initialization or submission, the producer samples one
downscaled luma value per 16×16 full-resolution tile. If the mean absolute
difference is below one code value for each available reference (up to
two), it leaves the picture on the CPU to benefit from zero-motion early
exits. This test only affects scheduling.

The kernel uses the CPU search windows, alternate-row SAD scaling, border
rules and raster-order tie break. Level 4 keeps the level 0 vector on
the GPU to search the next 8×3 window. It returns both stages in one
read per reference. Workers check for completed events before acquiring
the result. A late reference takes the CPU path. Edge blocks, unsupported
layouts, and first refinements whose seed changed during pre-HME also
use the CPU. The CPU still owns reference pruning, final integer search,
subpixel search and coding decisions.

Set `SVT_AV2_RK3588_GPU_TRACE=1` to count actual GPU results consumed.
The L0 and L1 counters record individual quadrant searches for which
the worker skipped the CPU kernel. The totals include only pictures
submitted to OpenCL. Late counters record CPU fallbacks when a read
had yet to finish. Each quadrant can contain a different number of
candidate positions. Use CPU timers separately to measure the time saved.
The smoke test checks GPU activity and byte equality with the CPU path
for both new modes.

### Offload measurements

The same RK3588 ran all modes below with a single Release LTO binary
on the three clips and settings described above. GPU tracing counted
searches in levels 3 and 4. All resulting IVF files matched their CPU
baselines byte for byte. Each timing is a single encoder-time run.

| Clip | CPU fps | Mode | Test fps | Submitted frames | L0 skipped on CPU | L1 skipped on CPU |
|---|---:|---:|---:|---:|---:|---:|
| Camera | 4.5192 | 4 | 4.5591 | 0 | 0 | 0 |
| Aerial | 2.8065 | 4 | 2.7735 | 42 | 31,804 | 23,871 |
| Pan | 2.9956 | 3 | 2.8772 | 36 | 50,884 | 0 |
| Pan | 2.9956 | 4 | 2.9575 | 36 | 49,740 | 37,688 |

The camera clip bypassed all 108 eligible pictures. The pan run in
mode 4 reused 60 reference planes across 84 uploads. A second pan pair
with tracing off ran mode 4 first at 2.9427 fps and CPU second at
2.9797 fps. Scheduling on this shared board affects both throughput
and the number of GPU results that arrive in time.

A separate instrumented build without LTO measured cumulative CPU thread
time on the 50-frame pan clip. Open-loop L0 and L1 together fell from
465.8 to 427.0 ms. Submission used 207.1 ms, including 186.8 ms on the
first call with OpenCL initialization. These timings include probe costs
and exclude GPU execution time. A separate correctness pass replayed
119,341 consumed quadrants on the CPU across pan and aerial, finding no
vector or SAD differences. With the OpenCL loader present and no device,
a 12-frame pan test also reproduced the CPU stream. Leave offload disabled
by default until it provides a repeatable end-to-end speedup.
