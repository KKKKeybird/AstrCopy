#!/usr/bin/env python3
"""Run one build or check in a private, automatically cleaned temp directory."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

if __name__ == "__main__":
    script = Path(sys.argv[1]).resolve()
    base = Path(__file__).resolve().parent
    if script not in {base / "check.sh", base / "package.sh", base / "validation/render-previews.sh"}:
        raise SystemExit("Unexpected build script")
    with tempfile.TemporaryDirectory(prefix="safecopy-" + script.stem + ".", dir="/private/tmp") as root:
        env = dict(os.environ, TMPDIR=root, SAFECOPY_PRIVATE_BUILD=root)
        result = subprocess.run(["/bin/bash", str(script), *sys.argv[2:]], env=env)
        raise SystemExit(result.returncode)
