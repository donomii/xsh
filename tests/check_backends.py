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


ERRORS = {}


def output(*argv):
    done = subprocess.run(argv, cwd=ROOT, capture_output=True, text=True)
    if done.returncode != 0 or done.stderr.strip():
        ERRORS[argv[0]] = f"exit {done.returncode}: {done.stderr.strip()[:300]}"
    return done.stdout


def main():
    WORK.mkdir(exist_ok=True)
    run("cc", "-O2", "-Icompiler/runtime", "bootstrap/xshc.c", "-o", "xshc", "-lm", "-lpthread")
    run("./xshc", "-o", str(WORK / "xshc"), "selfhost/xshc.xsh")
    shutil.copy2(WORK / "xshc", ROOT / "xshc")
    run("./xshc", "-o", "xsh", "selfhost/xsh_interp.xsh")
    stdlib = (ROOT / "stdlib.xsh").read_text()
    failed = False
    for test in sys.argv[1:]:
        name = pathlib.Path(test).stem
        compiled = WORK / f"{name}.xsh"
        compiled.write_text(stdlib.replace("type lines string list\n", "") + (ROOT / test).read_text())
        output("./xshc", "-o", str(WORK / f"{name}_c"), str(compiled))
        output("./xshc", "-rs", "-o", str(WORK / f"{name}_rs"), str(compiled))
        if "./xshc" in ERRORS:
            print(f"{name:14} build  {ERRORS.pop('./xshc')}")
            failed = True
        if not (WORK / f"{name}_c").exists() or not (WORK / f"{name}_rs").exists():
            continue
        results = {
            "interp": output("./xsh", test),
            "c": output(str(WORK / f"{name}_c")),
            "rust": output(str(WORK / f"{name}_rs")),
        }
        for (backend, text), binary in zip(results.items(), ("./xsh", str(WORK / f"{name}_c"), str(WORK / f"{name}_rs"))):
            if binary in ERRORS:
                print(f"{name:14} {backend:6} {ERRORS.pop(binary)}")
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
