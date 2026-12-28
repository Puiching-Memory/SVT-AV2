[Top level](../README.md)

# RK3588 motion search, interpolation and worker placement

## Build and run

The assembly kernels are enabled by default in little-endian Linux AArch64
builds with GNU or Clang and the NEON DotProd target. CPU dispatch still
requires dot-product support. Configure with `-DSVT_AV2_DOTPROD_ASM=OFF` to
restore the original dispatch and intrinsic implementations for comparison.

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
