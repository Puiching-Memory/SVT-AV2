#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause
# See LICENSE.md and PATENTS in the project root.
"""Encode a seekable 8-bit I420 file as independent closed GOPs.

This offline throughput mode restarts lookahead and rate control at each
boundary. Its bitstream can differ from a continuous encode. Use a regular
user account and budget memory for one full encoder per worker.
"""

import argparse
import os
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import struct
import subprocess
import tempfile
import time


HEADER = struct.Struct("<4sHH4sHHIIII")
PACKET = struct.Struct("<IQ")


def encode(args, directory, start, count):
    path = directory / f"{start}.ivf"
    cmd = [
        args.encoder, "-i", args.input, "-b", path, "-w", str(args.width),
        "-h", str(args.height), "--input-depth", "8", "--fps-num", str(args.fps),
        "--fps-denom", "1", "--skip", str(start), "-n", str(count),
        "--preset", str(args.preset), "--crf", str(args.crf),
        "--pred-struct", "2", "--irefresh-type", "2",
        "--keyint", str(args.keyint), "--progress", "0",
    ]
    # Keep the default command compatible with encoders without this option.
    if args.rk3588_fast:
        cmd.extend(["--rk3588-fast", "1"])
    env = os.environ.copy()
    env.setdefault("SVT_AV2_RK3588", "1")
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
    if result.returncode:
        raise ValueError(f"encoder failed at frame {start}\n{result.stdout.decode(errors='replace')}")
    # With implicit frames even the final timestamp can be absent. Use
    # the encoder's displayed frame count to detect a short source read.
    summary = re.search(rb"Total Frames[^\n]*\n\s*(\d+)\s+", result.stdout)
    if not summary or int(summary[1]) != count:
        raise ValueError(f"expected {count} frames at offset {start}")
    return path, start, count


def append_gop(dst, path, start, count, expected):
    """Check local PTS and packet count before contributing to the final IVF."""
    with path.open("rb") as src:
        header = src.read(HEADER.size)
        if len(header) != HEADER.size:
            raise ValueError(f"short IVF header at frame {start}")
        fields = HEADER.unpack(header)
        if fields[:8] != expected:
            raise ValueError(f"incompatible IVF header at frame {start}")
        packets = fields[8]
        # A packet may contain more than one frame. Rebase timestamps in
        # displayed frames, but count packets in the output DKIF header.
        if not 0 < packets <= count:
            raise ValueError(f"bad packet count at frame {start}")
        previous = -1
        for i in range(packets):
            raw = src.read(PACKET.size)
            if len(raw) != PACKET.size:
                raise ValueError(f"short packet header at frame {start}")
            size, pts = PACKET.unpack(raw)
            if not size or not previous < pts < count or (i == 0 and pts != 0):
                raise ValueError(f"invalid IVF packet at frame {start}")
            dst.write(PACKET.pack(size, start + pts))
            while size:
                piece = src.read(min(size, 1024 * 1024))
                if not piece:
                    raise ValueError(f"short payload at frame {start}")
                dst.write(piece)
                size -= len(piece)
            previous = pts
        if src.read(1):
            raise ValueError(f"unexpected GOP end at frame {start}")
    path.unlink()
    return packets


def run(args, frames, directory):
    expected = (b"DKIF", 0, HEADER.size, b"AV02", args.width, args.height, args.fps, 1)
    combined = directory / "combined.ivf"
    total = 0
    starts = iter(range(0, frames, args.keyint))
    pending = deque()
    with combined.open("wb") as dst, ThreadPoolExecutor(max_workers=args.jobs) as pool:
        dst.write(HEADER.pack(*expected, 0, 0))
        # Limit outstanding work and temporary files even for long inputs.
        while True:
            while len(pending) < args.jobs:
                start = next(starts, None)
                if start is None:
                    break
                count = min(args.keyint, frames - start)
                pending.append(pool.submit(encode, args, directory, start, count))
            if not pending:
                break
            total += append_gop(dst, *pending.popleft().result(), expected)
        dst.seek(0)
        dst.write(HEADER.pack(*expected, total, 0))
    # Publish only after every worker and validation succeeded. A concurrent
    # writer creating the destination must never lose its output.
    os.link(combined, args.output)
    return total


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--encoder", default="svtav2")
    parser.add_argument("-i", "--input", type=Path, required=True)
    parser.add_argument("-o", "--output", type=Path, required=True)
    parser.add_argument("--width", type=int, required=True)
    parser.add_argument("--height", type=int, required=True)
    parser.add_argument("--fps", type=int, default=25)
    parser.add_argument("-n", "--frames", type=int, help="default: all complete frames")
    parser.add_argument("--keyint", type=int, default=50)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--preset", type=int, default=5)
    parser.add_argument("--crf", type=int, default=140)
    parser.add_argument("--rk3588-fast", type=int, choices=(0, 1), default=0,
                        help="enable reduced M5 search in each worker")
    args = parser.parse_args()
    if args.rk3588_fast and args.preset != 5:
        parser.error("--rk3588-fast requires preset 5")
    if any(d <= 0 or d % 2 or d > 65535 for d in (args.width, args.height)):
        parser.error("I420 requires positive even dimensions fitting the IVF header")
    if args.jobs < 1 or args.keyint < 1 or not 1 <= args.fps <= 0xffffffff:
        parser.error("jobs, keyint and fps must be positive and fps must fit in 32 bits")
    if not args.input.is_file() or args.output.exists():
        parser.error("require an existing input file and an unused output path")
    available, tail = divmod(args.input.stat().st_size, args.width * args.height * 3 // 2)
    frames = available if args.frames is None else args.frames
    if tail or not 1 <= frames <= min(available, 0xffffffff):
        parser.error("invalid frame count or incomplete I420 frame")
    start = time.monotonic()
    try:
        with tempfile.TemporaryDirectory(dir=args.output.parent) as tmp:
            packets = run(args, frames, Path(tmp))
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    elapsed = time.monotonic() - start
    print(f"{frames} frames, {packets} packets, {elapsed:.3f} s, {frames / elapsed:.4f} fps")


if __name__ == "__main__":
    main()
