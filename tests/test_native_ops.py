#!/usr/bin/env python3
"""Compile and exercise native integer operations and equality branches."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


root = Path(__file__).resolve().parents[1]
compiler = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / "xshc"
runtime = root / "compiler" / "runtime"


def check(work, name, source, stdout="", error=None, expressions=()):
    script = work / (name + ".xsh")
    generated = work / (name + ".c")
    binary = work / name
    script.write_text(source)
    subprocess.run([compiler, "-rt", runtime, "-emit-c", "-o", generated, script], check=True)
    code = generated.read_text()
    for expression in expressions:
        if expression not in code:
            raise AssertionError(f"{name}: missing {expression!r} in generated C")
    subprocess.run(["cc", "-O2", "-I", runtime, generated, "-o", binary, "-lm", "-pthread"], check=True)
    run = subprocess.run([binary], capture_output=True, text=True)
    if run.stdout != stdout or (run.returncode != 0) != bool(error) or (error and error not in run.stderr):
        raise AssertionError(f"{name}: exit={run.returncode}, stdout={run.stdout!r}, stderr={run.stderr!r}")


with TemporaryDirectory() as directory:
    work = Path(directory)
    check(work, "operations", """
func mark {x | put x; id x}
func order {x y | if [eq [mark x] [mark y]] { id same } else { id different } }
puts [order A B]
when [eq {1 {a b}} {1 {a b}}] { puts equal }
puts [typeof [eq 1 1]]
puts [list [+ "-7" 2] [- 9 1] [* -3 3] [/ -5 2] [lt 3 2] [gt 3 2]]
try { / 1 0 } { problem | puts problem }
""", stdout="ABdifferent\nequal\nstring\n{-5 8 -9 -2 0 1}\ndivision by zero\n",
          expressions=("if (xsh_vals_equal(ctx,", 'xsh_call_named_builtin(ctx, "eq"',
                       *(f"xsh_int_{op}(ctx," for op in ("add", "sub", "mul", "div", "lt", "gt"))))
    check(work, "shadow", """
func eq {a b | id 0}
func + {a b | id 99}
if [eq 1 1] { puts wrong } else { puts [+ 1 2] }
""", stdout="99\n")
    check(work, "arity", "puts [+ 1]\n", error="Mismatched args to +")
    check(work, "eq_arity", "if [eq 1] { puts wrong }\n", error="Mismatched args to eq")
    check(work, "division", 'puts [/ "bad" 0]\n', error="division by zero")
    check(work, "conversion", 'puts [lt 1 "bad"]\n', error="lt: 'bad' is not an integer")
print("Native operations checks passed")
