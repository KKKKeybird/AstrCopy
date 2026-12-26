#!/usr/bin/env python3
"""End-to-end recovery and memory checks. Uses new files in private temp only."""
import argparse
import hashlib
from pathlib import Path
import os
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import time

BLOCK = 8 * 1024 * 1024


def ensure(condition, message):
    if not condition:
        raise RuntimeError(message)


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as stream:
        for part in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(part)
    return result.digest()


def run(binary, mode, src, dst, database, threshold=0):
    cmd = [binary, mode, src, dst, database, str(threshold)]
    result = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, timeout=3600)
    if mode.endswith("crash"):
        ensure(result.returncode == -signal.SIGKILL, "process not killed at checkpoint: " + result.stdout)
        return {}
    print(result.stdout.strip(), flush=True)
    ensure(result.returncode == 0, "engine reported a failure")
    fields = result.stdout.strip().splitlines()[-1].split()
    return dict(zip(fields[::2], fields[1::2]))


def exercise(binary, root, blocks, small):
    src = root / "source"
    target = root / "destination"
    src.mkdir()
    target.mkdir()
    payload = src / "素材 100% #1.bin"
    with payload.open("xb") as stream:
        for n in range(blocks):
            stream.write(n.to_bytes(8, "big") + os.urandom(BLOCK - 8))
    original = digest(payload)
    for corrupt in [False, True]:
        directory = target / ("damaged" if corrupt else "intact")
        directory.mkdir()
        db = root / (directory.name + "-db")
        cutoff = (blocks * 4 // 5) * BLOCK
        run(binary, "crash", payload, directory, db, cutoff)
        partial, = directory.glob(".safecopy-*.part")
        ensure(partial.stat().st_size == cutoff, "unexpected checkpoint length")
        ensure(not (directory / payload.name).exists(), "published an incomplete file")
        if corrupt:
            with partial.open("r+b") as stream:
                byte = stream.read(1)[0]
                stream.seek(0)
                stream.write(bytes([byte ^ 1]))
        result = run(binary, "resume", payload, directory, db)
        reuse = cutoff - (BLOCK if corrupt else 0)
        ensure(int(result["reused"]) == reuse, "reused the wrong number of bytes")
        ensure(int(result["written"]) == blocks * BLOCK - reuse, "unexpected retransmission")
        ensure(not partial.exists(), "temporary file still visible")
        ensure(original == digest(directory / payload.name) == digest(payload), "bytes changed")
        (directory / payload.name).unlink()
    run(binary, "strict", payload, target, root / "strict-db")
    ensure(digest(target / payload.name) == original, "strict copy mismatch")
    checked = run(binary, "review", payload, target, root / "strict-db")
    ensure(int(checked["passed"]) == 1 and int(checked["read"]) == blocks * BLOCK,
           "whole-file review mismatch")
    print("Large-file child max RSS %.1f MiB" %
          (resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024**2), flush=True)
    tree = src / "散片"
    tree.mkdir()
    for n in range(small):
        (tree / f"条目-{n}.txt").write_bytes(n.to_bytes(8, "big"))
    begin = time.monotonic()
    result = run(binary, "copy", tree, target, root / "tree-db")
    elapsed = time.monotonic() - begin
    ensure(int(result["complete"]) == small, "missing entries")
    checked = run(binary, "review", tree, target, root / "tree-db")
    ensure(int(checked["passed"]) == small and int(checked["read"]) == small * 8,
           "historical review mismatch")
    for n in range(small):
        expected = n.to_bytes(8, "big")
        name = f"条目-{n}.txt"
        ensure((tree / name).read_bytes() == (target / tree.name / name).read_bytes() == expected,
               "source or target entry differs")
    print("Verified %d files, transfer %.2f s, all child max RSS %.1f MiB" %
          (small, elapsed, resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024**2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("runner", type=Path)
    parser.add_argument("--small-files", type=int, default=250)
    parser.add_argument("--blocks", type=int, default=10)
    args = parser.parse_args()
    ensure(sys.platform == "darwin", "macOS required")
    ensure(5 <= args.blocks <= 1024 and 1 <= args.small_files <= 100_000, "invalid test dimensions")
    free = shutil.disk_usage("/private/tmp").free
    ensure(free > 2 * BLOCK * args.blocks + args.small_files * 16384 + 2**31, "not enough free space")
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="safecopy-verify.") as directory:
        exercise(args.runner.resolve(), Path(directory), args.blocks, args.small_files)
