#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
# See LICENSE.md and PATENTS in the project root.

"""Run the experimental OpenCL search on a board with a Mali GPU."""

import argparse
import os
from pathlib import Path
import random
import re
import subprocess
import tempfile


def fixture(path, width, height, count):
    # Non-multiples of 16 and 64 exercise partial edge blocks. A pan and
    # independent foreground motion give both references useful candidates.
    stride = width + 512
    rng = random.Random(3588)
    noise = bytes(rng.randrange(24, 216) for _ in range(stride * height))
    with path.open("wb") as f:
        for t in range(count):
            for y in range(height):
                start = y * stride + t * (21 if y < height // 2 else 7)
                f.write(noise[start:start + width])
            f.write(bytes([128]) * (width * height // 2))


def run(encoder, root, level, trace):
    name = f"me-{level}-{int(trace)}"
    out = root / (name + ".ivf")
    env = dict(os.environ, SVT_AV2_RK3588="1", SVT_AV2_RK3588_GPU=str(level))
    env.pop("SVT_AV2_RK3588_GPU_TRACE", None)
    if trace:
        env["SVT_AV2_RK3588_GPU_TRACE"] = "1"
    proc = subprocess.run(
        [encoder, "-i", str(root / "pan.yuv"), "-w", "328", "-h", "184", "-n", "18",
         "--fps-num", "25", "--fps-denom", "1", "--keyint", "50", "--preset", "5",
         "--rk3588-fast", "1", "--crf", "140", "--progress", "0", "-b", str(out)],
        env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180,
    )
    log = proc.stdout.decode(errors="replace")
    if proc.returncode or "Total Encoding Time" not in log or "retaining CPU search" in log:
        raise RuntimeError(log)
    if ("GPU ME enabled" in log) != bool(level):
        raise RuntimeError(log)
    if trace and level >= 3:
        rows = re.findall(r"GPU HME picture .*? L0 (\d+) L1 (\d+) total (\d+) (\d+) late (\d+) (\d+)", log)
        if not rows:
            raise RuntimeError(log)
        coarse, refined, total0, total1, late0, late1 = map(sum, zip(*(map(int, row) for row in rows)))
        if coarse + late0 > total0 or refined + late1 > total1 or (level == 3 and refined):
            raise RuntimeError(log)
        print(f"Level {level} GPU quadrants L0 {coarse}/{total0}, L1 {refined}/{total1}")
        if not coarse or (level == 4 and not refined):
            raise RuntimeError("No GPU search results consumed. Check the OpenCL device and queue load.")
    elif trace:
        window = "32x16" if level == 1 else "48x32"
        rows = re.findall(rf"window {window} checked (\d+) changed (\d+) mismatch (\d+)", log)
        if not rows:
            raise RuntimeError(log)
        checked, changed, mismatch = map(sum, zip(*(map(int, row) for row in rows)))
        if not checked or not changed or mismatch:
            raise RuntimeError(log)
        print(f"Level {level} checked {checked}, changed {changed}, mismatches {mismatch}")
    return out.read_bytes()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--encoder", required=True)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        fixture(root / "pan.yuv", 328, 184, 18)
        base = run(args.encoder, root, 0, False)
        for level in (1, 2):
            stream = run(args.encoder, root, level, True)
            if stream == base:
                raise RuntimeError("No bitstream change on the pan fixture")
            if stream != run(args.encoder, root, level, False):
                raise RuntimeError("Repeated GPU encode produced a different bitstream")
        for level in (3, 4):
            stream = run(args.encoder, root, level, True)
            if stream != base or run(args.encoder, root, level, False) != base:
                raise RuntimeError(f"Level {level} changed the CPU bitstream")
    print("OpenCL ME smoke test passed")


if __name__ == "__main__":
    main()
