# SPDX-License-Identifier: BSD-2-Clause
# See LICENSE.md and PATENTS in the project root.

import io
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from types import SimpleNamespace

import rk3588_parallel as tool


class ParallelIvfTest(unittest.TestCase):
    fields = (b"DKIF", 0, 32, b"AV02", 640, 360, 25, 1)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.args = SimpleNamespace(width=640, height=360, fps=25, keyint=5,
                                    jobs=2, output=self.root / "out.ivf")

    def segment(self, pts):
        return (tool.HEADER.pack(*self.fields, len(pts), 0)
                + b"".join(tool.PACKET.pack(1, t) + b"x" for t in pts))

    def worker(self, args, directory, start, count):
        path = directory / f"{start}.ivf"
        # Some displayed frames do not have an explicit output packet.
        path.write_bytes(self.segment([0] + list(range(1, count, 2))))
        return path, start, count

    def test_rebase_with_implicit_frames_and_short_tail(self):
        with patch.object(tool, "encode", self.worker):
            self.assertEqual(tool.run(self.args, 11, self.root), 7)
        self.assertEqual(self.args.output.read_bytes(), self.segment([0, 1, 3, 5, 6, 8, 10]))

    def test_reject_broken_segments(self):
        good = self.segment([0, 1, 3])
        cases = [b"", good[1:], good[:35], good[:-1], good + b"x",
                 self.segment([]), self.segment([1]), self.segment([0, 5]),
                 self.segment([0, 1, 1]), self.segment([0, 3, 2])]
        for data in cases:
            with self.subTest(data=data):
                path = self.root / "bad.ivf"
                path.write_bytes(data)
                with self.assertRaises(ValueError):
                    tool.append_gop(io.BytesIO(), path, 0, 5, self.fields)

    def test_no_partial_output_on_failure(self):
        with patch.object(tool, "encode", side_effect=ValueError("worker failed")):
            with self.assertRaises(ValueError):
                tool.run(self.args, 10, self.root)
        self.assertFalse(self.args.output.exists())

    def test_no_overwrite(self):
        self.args.output.write_bytes(b"existing")
        with patch.object(tool, "encode", self.worker):
            with self.assertRaises(FileExistsError):
                tool.run(self.args, 5, self.root)
        self.assertEqual(self.args.output.read_bytes(), b"existing")


if __name__ == "__main__":
    unittest.main()
