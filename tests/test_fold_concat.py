"""Compare compiled list concatenation with the corresponding sequence of cons calls."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


ROOT = Path(__file__).resolve().parents[1]
COMPILER = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "xshc"
PROGRAM = """func combine {xs ys | fold {tail head | cons head tail} ys [reverse xs] }
func seed { | puts seed; list 9 }
func source { | puts source; list 1 }
with {mode} = { [lindex [argv] 0] } {
    if [eq mode good] {
        puts [combine {{one two} 2 3} [range 4 6 1]]
        puts [combine {1 2 3} [range 4 6 1]]
        puts [combine [range 1 3 1] [range 4 6 1]]
        puts [combine [range 1 3 1] {four five}]
        puts [combine {} symbol]
        puts [fold {acc value | cons value acc} [seed] [reverse [source]]]
    } else {
        if [eq mode badleft] { puts [combine 1 2] } else { puts [combine {1} 2] }
    }
}
"""


def build(directory, name, program, optimized_calls):
    source = directory / (name + ".xsh")
    source.write_text(program)
    emitted = subprocess.check_output([COMPILER, "-emit-c", source])
    assert emitted.count(b"xsh_fold_concat(ctx,") == optimized_calls, name
    executable = directory / name
    subprocess.run(["cc", "-O2", "-I", ROOT / "compiler/runtime", "-x", "c", "-", "-o", executable, "-lm", "-pthread"],
                   input=emitted, check=True)
    return executable


def result(executable, case):
    run = subprocess.run([executable, case], capture_output=True)
    return run.returncode, run.stdout, run.stderr


with TemporaryDirectory() as path:
    directory = Path(path)
    compiled = build(directory, "compiled", PROGRAM, 2)
    reference = build(directory, "reference", PROGRAM.replace("cons head", "cons [id head]")
                      .replace("cons value", "cons [id value]"), 0)
    for case in ("good", "badleft", "badright"):
        actual = result(compiled, case)
        expected = result(reference, case)
        assert actual == expected, (case, expected, actual)
        assert (actual[0] == 0) == (case == "good"), (case, actual)
    assert b"seed\nsource\n" in result(compiled, "good")[1]

    shadowed = build(directory, "shadowed", "func cons {x y | id y }\n" + PROGRAM, 0)
    assert result(shadowed, "good")[0] == 0
print("Compiled fold concatenation checks passed")
