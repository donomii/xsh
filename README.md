# xsh

`xsh` is a self-hosted command shell and scripting language. It combines Tcl/Lisp-style syntax (`[call arg ...]`, `{block}`) with interactive shell features (pipelines, raw-mode line editing, history search, tab completion) and a self-hosted ahead-of-time compiler (`xshc`) that compiles XSH programs to native binaries via C11 or zero-dependency Rust.

## Get it

### Pre-built binaries

Download the latest release archive from [Releases](https://github.com/donomii/xsh/releases), extract it, and put `xsh` and `xshc` on your `PATH` (with `xsh_rt.h`, `xsh_rt.rs`, and `stdlib.xsh` in `../share/xsh` relative to `xshc`):

```sh
tar -xzf xsh-*.tar.gz
mkdir -p ~/.local/bin ~/.local/share/xsh
cp xsh xshc ~/.local/bin/
cp xsh_rt.h xsh_rt.rs stdlib.xsh ~/.local/share/xsh/
```

### Build from source

Requires only a C11 compiler (`cc` / `clang` / `gcc`). `rustc` is optional and only needed for `xshc -rs`.

```sh
git clone https://github.com/donomii/xsh.git
cd xsh

# 1. Bootstrap xshc from the checked-in C11 seed
cc -O2 -Icompiler/runtime bootstrap/xshc.c -o xshc -lm -lpthread

# 2. Rebuild xshc and build the interactive shell xsh
./xshc -o xshc.new selfhost/xshc.xsh && mv xshc.new xshc
./xshc -o xsh selfhost/xsh_interp.xsh
```

Install locally:

```sh
mkdir -p ~/.local/bin ~/.local/share/xsh
rm -f ~/.local/bin/xsh ~/.local/bin/xshc
cp xsh xshc ~/.local/bin/
cp compiler/runtime/xsh_rt.h compiler/runtime/xsh_rt.rs stdlib.xsh ~/.local/share/xsh/
```

## Usage

Run the interactive shell or a script:

```sh
xsh
xsh examples/demo.xsh
```

Compile an XSH program to a native binary:

```sh
xshc -o hello hello.xsh            # C11 backend (default)
xshc -rs -o hello hello.xsh        # Rust backend (std only)
xshc -emit-c -o hello.c hello.xsh  # emit C11 source
xshc -emit-rs -o hello.rs hello.xsh # emit Rust source
```

Verify the 3-stage C and Rust self-hosting fixed points:

```sh
./xsh selfhost/bootstrap.xsh
```

## Example

```xsh
func fib {n |
    if [lt n 2] {
        return n
    } else {
        + [fib [- n 1]] [fib [- n 2]]
    }
}

puts [fib 10]
pipe { ls examples } { wc -l }
```

## Layout

- `selfhost/xshc.xsh` — self-hosted compiler (C11 and Rust backends)
- `selfhost/xsh_interp.xsh` — self-hosted interactive shell and interpreter
- `compiler/runtime/xsh_rt.h` — C11 runtime library
- `compiler/runtime/xsh_rt.rs` — zero-dependency Rust `std` runtime library
- `bootstrap/xshc.c` — generated C11 seed for bootstrapping from zero
- `SPEC.md` — language and shell specification
- `examples/` — sample scripts and Rosetta Code programs
- `tests/` — language test scripts

## License

GPL-3.0 — see [LICENSE](LICENSE).
