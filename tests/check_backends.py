#!/usr/bin/env python3
"""Rebuilds xshc and xsh from bootstrap/xshc.c and runs the given test scripts under the
interpreter, the C backend and the Rust backend. Exits 1 if any test fails or the outputs differ.

Usage: tests/check_backends.py tests/test_dict.xsh tests/test_strings.xsh
"""

import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / "build-check"


def run(*argv):
    subprocess.run(argv, cwd=ROOT, check=True)


def output(*argv):
    return subprocess.run(argv, cwd=ROOT, capture_output=True, text=True).stdout


def main():
    WORK.mkdir(exist_ok=True)
    run("cc", "-O2", "-Icompiler/runtime", "bootstrap/xshc.c", "-o", "xshc", "-lm", "-lpthread")
    run("./xshc", "-o", str(WORK / "xshc"), "selfhost/xshc.xsh")
    shutil.copy2(WORK / "xshc", ROOT / "xshc")
    run("./xshc", "-o", "xsh", "selfhost/xsh_interp.xsh")
    stdlib = (ROOT / "stdlib.xsh").read_text()
    stdlib = stdlib[: stdlib.index("prompt {")]
    failed = False
    for test in sys.argv[1:]:
        name = pathlib.Path(test).stem
        compiled = WORK / f"{name}.xsh"
        compiled.write_text(stdlib.replace("type lines string list\n", "") + (ROOT / test).read_text())
        run("./xshc", "-o", str(WORK / f"{name}_c"), str(compiled))
        run("./xshc", "-rs", "-o", str(WORK / f"{name}_rs"), str(compiled))
        results = {
            "interp": output("./xsh", test),
            "c": output(str(WORK / f"{name}_c")),
            "rust": output(str(WORK / f"{name}_rs")),
        }
        for backend, text in results.items():
            bad = text.count("FAILED")
            ok = text.count(": OK")
            print(f"{name:14} {backend:6} ok={ok} failed={bad}")
            lines = text.splitlines()
            for i, line in enumerate(lines):
                if line.endswith(": FAILED"):
                    print("    " + " | ".join(lines[i:i + 3]))
            failed |= bad > 0 or ok == 0
        if len(set(results.values())) != 1:
            print(f"{name}: outputs differ between backends")
            failed = True
    shutil.rmtree(WORK)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
