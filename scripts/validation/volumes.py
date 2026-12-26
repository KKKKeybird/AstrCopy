#!/usr/bin/env python3
"""Opt-in integration check. Mount only throwaway images created by this process."""
import contextlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
from exercise import BLOCK, digest, ensure, run


def image(root, name, kind="APFS"):
    file = root / (name + ".dmg")
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "320m", "-fs", kind,
                    "-volname", "SCTrial", file], check=True)
    return file


@contextlib.contextmanager
def mounted(file, label):
    path = file.parent / label
    ensure(not path.exists(), "mount path occupied")
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-noautoopen",
                    "-mountpoint", path, file], check=True)
    try:
        ensure(path.is_mount(), "missing volume")
        yield path
    finally:
        if path.is_mount():
            subprocess.run(["hdiutil", "detach", "-quiet", path], check=True)


def check(runner, root):
    source = image(root, "source")
    target = image(root, "target")
    test_file = "航拍 100% #1.mov"
    db = root / "db"
    out = root / "out"
    out.mkdir()
    with mounted(source, "media") as device:
        folder = device / "旅行"
        folder.mkdir()
        file = folder / test_file
        with file.open("xb") as stream:
            for _ in range(10):
                stream.write(os.urandom(BLOCK))
        original = digest(file)
        run(runner, "crash", folder, out, db, 6 * BLOCK)
    with mounted(source, "media-1") as moved:
        result = run(runner, "relocate-source", moved / "旅行", out, db)
        ensure(int(result["reused"]) == 6 * BLOCK, "reused wrong source length")
        ensure(digest(moved / "旅行" / test_file) == original == digest(out / "旅行" / test_file),
               "relocated source mismatch")
    print("Original source remounted at a suffixed path: OK", flush=True)
    file = out / "旅行" / test_file
    db = root / "destination-db"
    with mounted(target, "destination") as device:
        directory = device / "目标"
        directory.mkdir()
        run(runner, "crash", file, directory, db, 4 * BLOCK)
    with mounted(source, "destination") as wrong:
        wrong_folder = wrong / "目标"
        wrong_folder.mkdir()
        attempt = subprocess.run([runner, "resume", file, wrong_folder, db], capture_output=True)
        ensure(attempt.returncode == 1 and "身份不符" in attempt.stdout.decode(), "expected wrong-volume refusal")
        ensure(not list(wrong_folder.iterdir()), "wrong-volume write")
    with mounted(target, "destination-1") as right:
        result = run(runner, "confirm", file, right / "目标", db)
        ensure(int(result["reused"]) == 4 * BLOCK, "reused wrong destination length")
        ensure(digest(right / "目标" / test_file) == original == digest(file), "destination mismatch")
    print("Wrong volume at same path refused, original destination relocated: OK", flush=True)
    db = root / "space-db"
    with mounted(target, "small") as device:
        directory = device / "空间不足"
        directory.mkdir()
        available = shutil.disk_usage(device).free
        ensure(device.is_mount() and 48 * 2**20 < available < 320 * 2**20, "unexpected fixture capacity")
        filler = device / "filler.bin"
        with filler.open("xb") as stream:
            block = os.urandom(1024 * 1024)
            for _ in range(available // 2**20 - 29):
                stream.write(block)
            stream.flush()
            os.fsync(stream.fileno())
        attempt = subprocess.run([runner, "copy", file, directory, db], capture_output=True)
        ensure(attempt.returncode == 1 and b"code 28" in attempt.stdout, "expected ENOSPC")
        ensure(not (directory / test_file).exists(), "published an incomplete file")
        filler.unlink()
        result = run(runner, "resume", file, directory, db)
        ensure(0 < int(result["reused"]) < 10 * BLOCK, "missing checkpoint after ENOSPC")
        ensure(digest(directory / test_file) == original == digest(file), "space recovery mismatch")
    print("APFS image filled and resumed without publishing a short file: OK", flush=True)
    db = root / "compat-db"
    with mounted(image(root, "fat", "ExFAT"), "portable") as volume:
        directory = volume / "备份"
        directory.mkdir()
        attempt = subprocess.run([runner, "copy", file, directory, db], capture_output=True)
        ensure(attempt.returncode == 1 and "兼容" in attempt.stdout.decode(), "expected opt-in for exFAT")
        ensure(not list(directory.iterdir()), "write before opt-in")
        run(runner, "direct-crash", file, directory, db, 3 * BLOCK)
        ensure((directory / test_file).stat().st_size == 3 * BLOCK, "expected visible partial")
        result = run(runner, "resume", file, directory, db)
        ensure(int(result["reused"]) == 3 * BLOCK, "reused wrong compatible length")
        ensure(digest(directory / test_file) == original == digest(file), "exFAT mismatch")
    print("exFAT preflight, compatible append and resume: OK", flush=True)


if __name__ == "__main__":
    ensure(sys.platform == "darwin", "macOS required")
    ensure(shutil.disk_usage("/private/tmp").free > 4 * 2**30, "not enough free space")
    path = Path(tempfile.mkdtemp(prefix="safecopy-volumes.", dir="/private/tmp"))
    try:
        subprocess.run(["/bin/bash", Path(__file__).with_name("build-runner.sh"), path], check=True)
        check(path / "runner", path)
    finally:
        if any(child.is_mount() for child in path.iterdir()):
            print("A test volume is still mounted. Kept all fixtures at", path, file=sys.stderr)
        else:
            shutil.rmtree(path)
