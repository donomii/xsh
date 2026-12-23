#!/usr/bin/env python3
"""Compile and run the C arena ownership regression with address and undefined-behavior checks."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


tests = Path(__file__).resolve().parent
with TemporaryDirectory() as directory:
    binary = Path(directory) / "arena_ownership"
    subprocess.run(["cc", "-O1", "-g", "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                    "-I", tests.parent / "compiler/runtime", tests / "arena_ownership.c",
                    "-o", binary, "-pthread", "-lm"], check=True)
    result = subprocess.run([binary])
    if result.returncode:
        raise SystemExit(result.returncode)
print("Arena ownership checks passed")
