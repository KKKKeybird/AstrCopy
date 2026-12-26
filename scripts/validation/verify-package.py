#!/usr/bin/env python3
"""Inspect both delivery formats without launching or registering either app."""
from pathlib import Path
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile


def checked(condition, reason):
    if not condition:
        raise RuntimeError(reason)


def inspect(app):
    subprocess.run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", app], check=True)
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    checked(info["CFBundleIdentifier"] == "top.keybird.SafeCopy", "wrong bundle identifier")
    checked(info["CFBundleExecutable"] == "AstrCopy", "missing entry point")
    expected = plistlib.loads((Path(__file__).resolve().parents[2] / "Resources/Info.plist").read_bytes())
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        checked(info[key] == expected[key], "unexpected " + key)
    checked(any(s.get("NSMenuItem", {}).get("default") == "AstrCopy…" and s.get("NSPortName") == "AstrCopy"
                and s.get("NSMessage") == "prepareCopy" and "public.file-url" in s["NSSendTypes"]
                for s in info["NSServices"]), "missing Finder service")
    checked(info["LSMinimumSystemVersion"] == "14.0", "unexpected deployment target")
    exe = contents / "MacOS/AstrCopy"
    checked(os.access(exe, os.X_OK), "missing executable bit")
    binary = exe.read_bytes()
    checked(b"/Users/" not in binary and b"/private/tmp/safecopy-" not in binary,
            "local source or build path in package")
    archs = subprocess.check_output(["lipo", "-archs", exe], text=True).split()
    checked(set(archs) == {"arm64", "x86_64"}, "expected Apple Silicon and Intel")
    for arch in archs:
        info = subprocess.check_output(["xcrun", "vtool", "-arch", arch, "-show-build", exe], text=True)
        fields = {line.split()[0]: line.split()[1] for line in info.splitlines() if len(line.split()) == 2}
        checked(fields.get("minos") == "14.0", f"unexpected {arch} deployment target")
        checked(int(fields["sdk"].split(".")[0]) >= 26, f"{arch} was linked against a legacy SDK")
    for name in ("LICENSE.txt", "AstrCopy.icns"):
        checked((contents / "Resources" / name).is_file(), "missing " + name)
    files = {}
    for entry in contents.rglob("*"):
        if entry.is_file() and not entry.name.startswith("._"):
            files[entry.relative_to(contents)] = hashlib.sha256(entry.read_bytes()).digest()
    return files


def verify(zip_path, dmg_path):
    root = Path(tempfile.mkdtemp(dir="/private/tmp", prefix="safecopy-inspect."))
    mount = root / "dmg"
    try:
        subprocess.run(["ditto", "-x", "-k", zip_path, root / "zip"], check=True)
        reference = inspect(root / "zip/AstrCopy.app")
        subprocess.run(["hdiutil", "verify", "-quiet", dmg_path], check=True)
        subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", "-noautoopen", "-readonly",
                        "-mountpoint", mount, dmg_path], check=True)
        checked(mount.is_mount(), "DMG failed to mount")
        checked(os.readlink(mount / "Applications") == "/Applications", "invalid Applications link")
        checked(reference == inspect(mount / "AstrCopy.app"), "app files differ between archive formats")
    finally:
        if mount.is_mount():
            subprocess.run(["hdiutil", "detach", "-quiet", mount], check=True)
        if not mount.is_mount():
            shutil.rmtree(root)
    print("Verified matching ZIP and read-only DMG, both architectures and Finder service.")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("Usage: verify-package.py AstrCopy.zip AstrCopy.dmg")
    verify(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve())
