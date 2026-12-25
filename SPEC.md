# XSH

A cross-platform shell and scripting language. Homoiconic: source code and
runtime data share one tree representation. Evaluation is tree rewriting:
the interpreter recursively reduces subtrees into atoms, then folds them
into the parent. Not Lisp.

The language aims to be pleasant to debug and introspect. Every node in the
program tree carries its source file, line, and column.


## Syntactic shapes

- `command arg arg …` — a call. At the top of a line or inside a brace
  block, this runs the command immediately.
- `[command arg arg …]` — a call as a sub-expression. The bracketed form
  is replaced by the call's return value before its enclosing call runs.
- `{a b c}` — a list literal. Its contents are not evaluated.
- `{params… | body}` — a lambda. The list before `|` declares the
  parameters; the rest is the body. A lambda may appear as the head of a
  call, in which case it is applied to the remaining arguments.
- `{ params… | seq expr expr expr }` — a single-line lambda with multiple
  body expressions, sequenced by `seq`.
- `"text"` — a string literal.
- `#…<newline>` and `/* … */` — comments.
- `$NAME` — read the variable `NAME`.

Whitespace and newlines are significant only as separators. Line breaks
inside `{ … }` introduce new statements; on a single line, `seq` is used
to chain expressions.


## Atoms

The interpreter distinguishes:

- **Symbol** — a bare word. Numbers are symbols; the language does not
  promote between integer and floating types. Operations on integers and
  floats are spelled differently (e.g. `+` vs `+.`).
- **String** — a quoted text value.
- **List** — an ordered collection of atoms, written `{ … }`.
- **Lambda** — a parameterised, unevaluated body.
- **Void** — "nothing happened". Returned by statements with no useful
  result and filtered out of result lists in some contexts.
- **Error** — a value carrying a message and a source location.


## Variables

There is one global namespace. It is shared with the operating system's
process environment: writing a variable from xsh updates the corresponding
environment variable, and reading a variable falls back to the environment
if no in-shell value is set. Subprocesses inherit the variables their
parent has set.

Variable references (`$NAME`) resolve at the moment of evaluation, not
when an enclosing lambda is constructed. A free variable inside a lambda
body therefore tracks whatever the variable holds at call time.

Reading a variable that is neither set in the shell nor present in the
environment is an error visible to the program; it does not terminate
the interpreter.


## Calls and binding

When a call's head is the name of a user-defined function or a lambda,
arguments are bound by **textual substitution** into the body, and the
resulting tree is then reduced. There is no environment data structure
threaded through evaluation; the body of a function call is rewritten
into its caller before evaluation continues.

To prevent a substituted value from being substituted again by an outer
binding pass, each freshly substituted node is marked with a scope
barrier. Reduction does not descend through scope barriers. This gives
hygienic lexical scoping without an environment.

Argument arity is checked before substitution; an arity mismatch is an
error. A trailing `...` parameter collects the remaining arguments into
a list (variadics).

In C-compiled programs, a function passes small values directly and larger immutable values by pointer.
Each function releases its own arena. When a function returns, it copies only the parts of the return value
stored in its arena into the caller's arena. When a tail-call loop resets its arena, it copies only live
storage that arena owns. A new list or closure retains pointers to values created by its caller.

In the C backend, a built-in `eq` used directly as an `if` or `when` condition compares its operands
without allocating a result string. A one-byte `substr` result uses immutable shared storage.
For lists, `fold {acc item | cons item acc} right [reverse left]` constructs the combined element array
in one allocation when `cons` resolves to the built-in. An empty left list returns the accumulator directly.


## Commands

A call's head can be, tried in this order:

1. A **user function** name (defined with `func` or `proc`). The body is
   substituted with the arguments and reduced. User functions are
   checked first, so a definition can shadow a built-in of the same
   name — the standard library relies on this (e.g. it redefines
   `range`).
2. A **built-in** name. Built-ins are evaluated by the interpreter
   directly.
3. An **external program** name. The program is looked up in the
   executable search path and run as a sub-process.

A sub-expression call to an external program (`[program args…]`) runs
the program with no inherited terminal, captures its standard output and
standard error, and returns a list `{ exit-code stdout stderr }`.

A top-level (statement-position) call to an external program runs on a
pseudo-terminal sized to the screen: the program sees a real terminal
(so it columnises and colours as it would interactively), its stdout
and stderr interleave as on any terminal, and every byte is streamed
into the shell's scrollback pane — which renders ANSI colour — so the
result stays visible in the interactive UI. Its stdin is disconnected;
a program that needs the real terminal — a full-screen editor, a
pager, anything that reads the keyboard directly — is launched with
`run` (see below), which hands it the terminal.

The shell delegates external-program execution to a subordinate
process. The reasons are operational: the parent interpreter must remain
free to receive signals and orchestrate the child even when the child
holds the terminal in raw mode, and to allow signals to be delivered
on platforms whose native facilities cannot fully emulate POSIX signal
semantics. The subordinate process owns the child's process group and
can deliver signals and collect status independently of the parent.

The Windows guardian uses inherited console I/O, without a PTY. After starting
the child it ignores its own console interrupt while waiting for the child's
result. Windows sends Ctrl-C/Break to the child directly; ignoring the event in
the guardian after child startup does not change that child's handler. This is
not a Unix per-process signal relay. Windows background-job stop/continue/kill
and raw-editor interrupt routing remain incomplete; the console policy does
not implement them. Cross-compilation proves buildability, not Windows console
or job-control behavior at runtime.
Darwin and Linux share the Unix SIGINT relay; Linux no longer depends on a
function that was defined only in the Darwin platform file.

## Build and installation

Run `./install.sh` from a fresh checkout with a POSIX shell and a C11 compiler.
It runs `./build.sh` first. Both scripts work from any directory without an
installed xsh. Set `CC` to choose a compiler other than `cc`. The build compiles
`bootstrap/xshc.c`, rebuilds the compiler from `selfhost/xshc.xsh`, then builds
the interpreter from `selfhost/xsh_interp.xsh`. Both builds must succeed before
replacing `xshc` and `xsh` in the repository root. A failed command stops the script.

`install.sh` looks for a `bin` directory on `PATH` under `$HOME/.local`,
`$HOME`, `/usr/local` and `/opt/homebrew`, in that order. It can create
`$HOME/.local/bin`. Other candidates must exist and be writable. If none
qualify, it installs under `$HOME/.local` and reports the missing path.
It installs `xsh` and `xshc` in `bin`, and `stdlib.xsh`, `xsh_rt.h` and
`xsh_rt.rs` in `share/xsh` under the same prefix. It checks both executables
against the build and fails if the shell cannot find them by name or selects
another copy. Set `PREFIX` to an absolute directory to install there without
requiring that directory's `bin` on the current shell's `PATH`.

`./run.sh` builds a missing interpreter and opens the shell or runs the supplied
script in the caller's directory. `./demo.sh` runs `examples/demo.xsh`.
`./test.sh` or `./run.sh -test` builds and installs under `dist/`, verifies
the installed runtime files and runs the demo interpreted and compiled.


## Built-in vocabulary

The language ships with the following built-in commands. Names ending
with `.` operate on floating-point values; the others operate on
integers and symbols.

### Output

- `puts a b …` — print the arguments separated by spaces, followed by a
  newline.
- `put a b …` — like `puts`, without the trailing newline.
- `format a b …` — produce a string from the arguments; does not print.
- `dump x` — produce a textual representation of `x`, useful for
  debugging.

### Sequencing and binding

- `seq e1 e2 …` — evaluate each expression in order and return the last
  value.
- `set NAME value` — assign `value` to the variable `NAME` (and to the
  matching environment variable).
- `with {names…} = {values…} { body }` — destructuring binding. Each
  name is bound to the corresponding value; values may be expressions
  and are evaluated first. The names are visible only in `body`.

### Control flow

- `if cond { then-body } else { else-body }` — conditional. Both
  branches are required, so `if` always produces a value; a one-armed
  `if` is an error (use `when`). A non-numeric condition is an error;
  any nonzero integer is true.
- `when cond { body }` — one-armed conditional: evaluate `body` when the
  condition is true, otherwise yield void.
- `foreach name { list } { body }` — evaluate `body` once per element of
  the list, with `name` bound to the element; returns the last body
  value.
- `eq a b`, `gt a b`, `lt a b` — comparison; `gt.` and `lt.` are the
  floating-point variants. Comparisons return `1` for true, `0` for
  false. `eq` is structural on lists.
- `and a b`, `or a b`, `not a`, `nand a b`, `nor a b`, `xor a b` —
  Boolean combinators (defined in the standard library on top of
  `nand`).
- `exit code` — terminate the interpreter with the given exit code.
- `return v`, `id v` — the identity function: both simply yield `v`.
  A block always runs to its last expression (there is no early
  return); `return` is used to yield a value from a position where a
  bare word would otherwise be called — e.g. `{ x | return x }` as a
  pipe passthrough, or returning a lambda from a function.

### Arithmetic

- `+ a b`, `- a b`, `* a b`, `/ a b` — integer arithmetic.
- `+. a b`, `-. a b`, `*. a b`, `/. a b` — floating-point arithmetic.

### Lists

- `list a b …` — construct a list, evaluating its elements.
- `cons x list` — prepend `x` to `list`; returns a new list. The second
  argument must be a list.
- `empty? seq` — `1` if `seq` is empty, `0` otherwise. Polymorphic: a
  list with no elements or the empty string.
- `length seq` — number of elements in a list, or number of runes in a
  string.
- `lindex list i` — element at position `i`.
- `lset list i v` — set element at position `i` to `v`; returns the
  list.
- `lrange list start end` — sublist; the symbols `start` and `end` are
  accepted as the corresponding bounds.
- `range start end step` — generate an integer list.
- `split string delimiter` — break a string into a list of pieces.
- `join list separator` — assemble a list into a string.
- `map f list`, `fold f accum list`, `reverse list`, `filter pred list`
  — provided by the standard library.

### Dicts, strings and JSON (standard library)

These are written in xsh in `stdlib.xsh`. Indexes are bytes, like
`substr`. A failing call prints its message to stderr and exits 1
(`error message`).

A dict is the list `{dict k1 v1 k2 v2 …}` with keys in insertion order;
`dict-set` and `dict-del` return a new dict. `eq` and `dump` work on it
as a list.

- `dict-from {k v …}` — a dict from a flat key value list; an odd
  number of items or a repeated key is an error. `[dict-from {}]` is
  empty.
- `dict? d` — `1` for a dict, `0` otherwise.
- `dict-get d k` — the value for `k`; a missing key is an error.
- `dict-get-or d k default` — the value for `k`, or `default`.
- `dict-set d k v`, `dict-del d k`, `dict-has? d k`, `dict-size d`.
- `dict-keys d`, `dict-values d`, `dict-pairs d` (a list of
  `{key value}` lists, for `foreach`).
- `string-bytes s` — the byte length of `s` (`length` counts
  characters).
- `string-find s sub`, `string-find-from s sub start` — the byte index
  of the first `sub` (at or after `start`), or `-1`.
- `string-replace s old new` — every non-overlapping `old` replaced by
  `new`, left to right; an empty `old` is an error.
- `json-encode v` — dicts become objects, lists arrays, void becomes
  `null`, text that is a JSON number literal becomes a number, other
  text a string.
- `json-decode s` — objects become dicts, arrays lists, numbers keep
  their text, `true`/`false` become `1`/`0`, `null` becomes void.
  Errors name the byte offset.

### File selection

There is no implicit filename expansion (a `*` in a command word is
literal). File selection is explicit and returns ordinary list values,
which compose with the list vocabulary and splice into a command with
`[ … ]`.

- `glob pattern` — the paths matching a shell pattern (`*`, `?`,
  `[…]`), as a sorted list. No match is an empty list, not an error and
  not the literal pattern. Example: `ls -l [glob "*.go"]`.
- `files [dir]` — the names in a directory (default: the current one),
  as a list. Filter it with `filter`: `[filter { f | … } [files "."]]`.

A list argument to an external command splices into the argument
vector — each element becomes its own word — so `ls [glob "*.go"]`
passes the matches as separate arguments.

### Strings

- `chr n` — the Unicode character whose code point is `n`.
- `trimRight s` — strip trailing whitespace.

### Filesystem and processes

- `cd dir` — change the working directory. With no argument, change to
  the user's home; with `-`, return to the previous directory.
- `..` — change to the parent directory.
- A bare word that names a directory (and is not a command) changes
  into it (auto-cd): typing `src` at the prompt is the same as
  `cd src`.
- `cwd`, `pwd` — return the current working directory as a string
  (`cwd` is the xsh-native name, `pwd` the bash-shaped alias).
- `dirs` — the directory jump-list: recently-visited directories,
  most-recent first and deduplicated, as a list. Jump with
  `cd [lindex [dirs] n]`; it composes with `map`/`filter` like any list.
- `clear` — clear the terminal.
- `prompt { | body }` — register a zero-argument lambda whose return
  value is rendered as the interactive prompt. The lambda is invoked
  each time the shell is about to read a line, so its body can include
  live state (`cwd`, environment variables, last result, etc.). A
  runtime error inside the lambda is reported in place of the prompt
  rather than propagating.
- `now [layout]` — current time as a string. With no argument the
  format is hours:minutes:seconds; an optional argument names a
  reference layout in the host's time-formatting convention.
- `hostname` — the host machine's name as a string.
- `user` — the current operating-system user's login name.
- `last-exit-code` — the exit status of the most recent external
  command, however it ran: captured (`[…]` form), streamed (script
  statements), interactive (the guardian exits with the child's own
  status), `run`, or the last stage of a `pipe`.
- `loadfile path` — read a file's contents as a string.
- `run cmd args…` — run a full-screen or input-reading program (an
  editor, a pager, `top`, `ssh`) with the shell's real terminal attached.
  The interactive UI is suspended for the duration and re-taken when the
  program exits. Use this for anything that paints the screen or reads
  the keyboard; a bare command instead runs on a pane-sized pty (it
  still behaves interactively: columns, colour) with its output
  streamed into the scrollback pane.
- `background cmd args…` — start a command as a background job and
  return a handle, the list `{ id pid command state }`. The job's
  stdout and stderr are captured — streamed into per-job buffers as the
  child produces them, not dumped at the end — so the shell can watch
  the output live or collect it at completion. (Handles are lists, so
  they live in a `with` binding, not a string variable; `jobs` returns
  the current handles at any time.)
- `jobs` — the list of current job handles.
- `wait job` — block until the job finishes and return its captured
  `{ exit-code stdout stderr }` triple (same shape as `[cmd]`).
- `follow job` — print what the job has produced so far and then stream
  its output live until it finishes.
- `kill job`, `stop job`, `cont job` — signal a job: terminate it,
  suspend it, or resume it. These act on a job handle (the shell's
  abstraction), not a raw PID, and reach the job's whole process group;
  to signal a bare PID, run `[…kill pid]` directly. The guardian
  performs the OS-specific signalling, so the interpreter is
  platform-neutral.
- `bg job` — resume a stopped job; it keeps running in the background
  with its output captured (same as `cont`).
- `fg job` — resume the job if stopped, then stream its output to the
  terminal and block until it finishes. Background jobs are detached and
  captured, so `fg` foregrounds a job's OUTPUT; it does not hand the
  keyboard to the job.
- `pipe { job handle } { … }` — a background job's live stdout as a pipe
  source: watch or filter a running job's output as it arrives, e.g.
  `pipe { job j } { grep error }`.

### Pipe

- `pipe stage1 stage2 …` — connect each stage's standard output to the
  next stage's standard input. Each stage is an unevaluated brace
  block of one of these shapes:

  - A lambda `{ x | body }`. The lambda is called once per chunk of
    input read from upstream; its return value is written downstream.
    A string return is written as bytes; a void return writes nothing
    for that chunk; any other return shape is an error. Because lambda
    bodies have an implicit call, the chunk-passthrough is written
    `{ x | return x }`, not `{ x | x }`.
  - A zero-parameter lambda `{ | body }` in the first stage. It is
    called exactly once and its return value supplies the pipeline's
    initial bytes. Zero-parameter lambdas are rejected in later stages.
  - A framed lambda wrapper. Each wrapper calls its lambda once per
    complete frame and writes each return value downstream:

    - `{ each-line { line | body } }` splits on newlines, removes the
      newline, and also removes a carriage return immediately before it.
    - `{ each-record { record | body } }` splits on blank lines.
      `{ each-record delimiter { record | body } }` uses the supplied
      non-empty delimiter instead.
    - `{ each-chunk { chunk | body } }` uses 4096-byte frames.
      `{ each-chunk byte-count { chunk | body } }` uses the supplied
      positive byte count. A frame boundary never splits a UTF-8 rune;
      a single rune can therefore make a frame slightly larger.
    - `{ slurp { contents | body } }` reads the entire stream and invokes
      the lambda once, including for an empty stream.
  - A plain brace block `{ command args… }`. The first element names
    an external program in the executable search path; the program
    runs as a subprocess with stdin connected to the previous stage's
    output and stdout connected to the next stage's input. By default
    the program's standard error goes to the terminal. A leading
    `merge` or `mute` changes that — the only two dispositions anyone
    needs, since stdout and stderr are the only streams the shell
    models:

    - `{ merge command args… }` — standard error is folded into this
      stage's standard output, so the next stage (or the capture) sees
      both, interleaved. This is `2>&1` without file-descriptor
      numbers or the ordering trap.
    - `{ mute command args… }` — standard error is discarded.

  The first stage's input is empty. The last stage's output goes to
  the terminal at top level (interactive shell) or into a captured
  string when the call is wrapped as a sub-expression (`[pipe …]`).

  Stages run concurrently. Adjacent stages share an operating-system
  pipe; the kernel handles back-pressure, so a slow downstream stage
  blocks the upstream writer rather than buffering unbounded data.
  A stage that cannot start or process input returns an `Error` value
  located at that stage's source expression. A subprocess that starts
  and exits non-zero instead updates `last-exit-code`.

### Functions and types

- `func name { params… | body }` — define a function.
- `proc name { params } { body }` — define a function with parameter
  list and body separated.
- `type name return-type param-type …` — record a type signature for a
  function or built-in. A trailing `...` denotes a varargs tail. The
  completion-specific parameter types `file`, `directory`, `path`, and
  `executable` are runtime strings with a more precise editor meaning.
- `typeof v` — the runtime type of `v`.

### Interpreter state

- `eval tree` — evaluate a parsed tree.
- `start-eval-server port` — expose an evaluation endpoint over HTTP on
  the given port.
- `sleep ms` — pause for the specified number of milliseconds.

### Diagnostics

The interpreter emits five categories of message: trace, debug, inform,
warn, error, and helpful (extra context for users). Each can be enabled
or disabled independently.

- `tron`, `troff` — turn tracing on or off.
- `dron`, `droff` — turn debug output on or off.
- `trace on|off`, `debug on|off`, `inform on|off`, `warn on|off`,
  `errors on|off`, `helpful on|off` — equivalent toggles in long form.

### Help

- `help [topic]` — display introductory help. Topics include
  `scripting`, `advanced`, `builtins`, `flags`, and `shell`.


## Types

Type signatures are optional. They catch arity and type mismatches before the call proceeds. A mismatch emits a warning and returns an Error value, which propagates without terminating the interpreter.

A signature is a list whose first element is the return type and whose
remaining elements are the parameter types, optionally ending with
`...` to mark a varargs tail. The token `any` matches any type. The
signature for a user function is attached with `type`.


## Reduction

A program is a tree of nodes. Each node carries either a leaf value
(symbol, string, comment) or a list of child nodes (a list literal, a
call, or a lambda). Evaluation has three layers:

1. **`treeReduce`** walks each statement, reducing every sub-call
   (`[...]`) to its value before the surrounding call runs. List
   literals (`{...}`) are passed through unchanged. Variable references
   are resolved.

2. **`eval`** dispatches on the head of a fully-reduced call: lambda,
   user function, or named built-in (which falls through to external
   program lookup if no built-in matches).

3. **`blockReduce`** evaluates the statements of a block in order and
   returns the result of the last one. Multi-line lambdas and function
   bodies use this; single-line bodies are evaluated as a single
   expression.

Substitution is hygienic. When a parameter is replaced by an argument,
the argument's nodes are flagged with a scope barrier. Subsequent
substitution passes do not descend through that flag, so a value
captured from an outer scope is not rewritten by an inner binding.

`TreeToJson` serializes one program-tree node as JSON. Lists become JSON
arrays, symbols and strings become JSON strings with standard escaping, nested
lists retain their structure, and void children are omitted. The result is
compact and deterministic: elements retain source order and no insignificant
whitespace is emitted.


## Execution model: `xsh` vs `xshc`

XSH has two execution engines in this repository:

- **`xsh`** ([selfhost/xsh_interp.xsh](selfhost/xsh_interp.xsh)) — the interactive shell and interpreter.
- **`xshc`** ([selfhost/xshc.xsh](selfhost/xshc.xsh)) — the self-hosted ahead-of-time compiler, with a C11 backend ([compiler/runtime/xsh_rt.h](compiler/runtime/xsh_rt.h)) and a zero-dependency Rust `std` backend ([compiler/runtime/xsh_rt.rs](compiler/runtime/xsh_rt.rs), invoked via `-rs` / `-emit-rs`).

The interactive `xsh` binary is itself produced by compiling `selfhost/xsh_interp.xsh` with `xshc`. Both engines implement the same source syntax and core value semantics, but their execution models differ in several deliberate ways:

| Aspect | `xsh` (Interpreter) | `xshc` (AOT Compiler) |
|---|---|---|
| **Evaluation mechanism** | Parses source into a homoiconic AST and recursively evaluates statements and `[...]` sub-expressions at runtime (`eval_stmt`, `eval_expr`). | Lexes and parses once at compile time, lowers the AST directly to C11 or Rust source, and compiles to a native binary (`clang -O2` or `rustc -O`). |
| **Lexical binding (`func`, `with`, lambdas)** | Conceptual model is hygienic textual substitution with scope barriers; the self-hosted interpreter realizes this by threading an explicit lexical environment (`env`) and capturing it in first-class closure values. | Compiled directly to native C/Rust local `XVal` variables resolved statically via a compile-time symbol table (`env_lookup`). Zero runtime environment lookup. |
| **Global variables (`$NAME`, `set`)** | Dynamic process-environment namespace; `$NAME` resolves at evaluation time. | Same: `$NAME` emits a runtime environment lookup (`xsh_getenv_req`), and `set` mutates the process environment. |
| **Call dispatch & shadowing** | Dynamic lookup on every call: lexical `env` → runtime `fenv` (user `func`/`proc`, able to shadow built-ins and be redefined in the REPL) → built-in → `PATH` external command. | Static lookup at compile time: top-level `func`/`proc` definitions are collected upfront into a static table and emit direct native calls (`fn_<name>(...)`); known built-ins emit direct runtime calls; unknown heads emit external command execution. No runtime function redefinition. |
| **Recursion & stack** | Each recursive call consumes an interpreter evaluation frame. | **Self-tail-call optimization (TCO)**: tail-position self-recursion through `if`/`else`, `with`, and final statements compiles to a native loop (`goto xsh_tco` in C11, `loop { ... continue; }` in Rust) using O(1) stack space. |
| **Lambdas & higher-order functions** | First-class runtime closures: lambdas can be stored in lists, returned from functions, passed anywhere, and invoked in call head position. | `map`, `filter`, `fold`, and `foreach` with literal lambda blocks (`{ x \| ... }`) are lowered inline into native loops with zero closure allocation. General first-class closures escaping their call site are an interpreter feature rather than an AOT target. |
| **Runtime `eval` & REPL** | Full interactive REPL with fish-style autosuggestions, syntax highlighting, history, Tab completion, `try`-guarded line evaluation, and runtime `eval`. | Standalone ahead-of-time executable; no REPL loop unless the compiled program implements one (as `xsh_interp.xsh` does). |
| **Memory management** | Inherits the runtime of whichever backend compiled `xsh`. | **C11 backend**: per-context arena allocator (`XCtx.arena`) with tail-call live-root compaction (`xsh_tco_live_in` / `xsh_tco_live_out`). **Rust backend**: value-passed `XVal::Int(i64)`, `Rc<[u8]>` strings/symbols, and `Rc<Vec<XVal>>` lists for O(1) clones with no arena bookkeeping. |
| **Error handling (`try`)** | `try { body } { err \| handler }` catches runtime errors as strings; top-level REPL lines are wrapped in `try` so errors never kill the shell. | **C11 backend**: `setjmp`/`longjmp` + `pending_err` unwind to the nearest `try` handler (or `main` exit 1). **Rust backend**: `Result<XVal, String>` with `?` propagation and `match` on `try`. |
| **External commands & `pipe`** | Runs external commands directly via the runtime (`fork`/`execvp` and concurrent POSIX `pipe-exec`); top-level statements inherit stdout/stderr while `[...]` sub-expressions capture `{ exit-code stdout stderr }`. | Same direct OS execution (`fork`/`execvp` in C11, `std::process::Command` in Rust) and POSIX `pipe-exec`, with no guardian daemon. |
| **Boolean `and` / `or`** | Eager (functions built on `nand` in `stdlib.xsh`); both operands always evaluate. | Eager (operands evaluate before boolean combination); use nested `if` when short-circuiting is needed. |


## Interaction

The shell starts in interactive mode if no script argument is provided.
In file mode, the CLI resolves the script path to an absolute path before
evaluating it and sets `XSH_SCRIPT_DIR` to its containing directory. A launcher
starts with `cd $XSH_SCRIPT_DIR` to work from any caller directory, including
paths containing spaces. The value is derived from the selected file, overriding
an inherited value; changing directory later does not change it. This does not
change the caller's initial working directory automatically. Subprocesses inherit
the value through the normal environment. Failure to resolve the path or set
the directory is reported with the attempted script and exits nonzero.
The standard library is loaded first; then if a per-user configuration
file exists at the path the host operating system reports as the
user's home directory, joined with `.xshrc`, that file is evaluated.
A missing configuration file is silent. A runtime error inside the
configuration file is printed to the user but does not prevent the
shell from starting.
Sub-expression calls of external programs run with stdin disconnected
and stdout/stderr captured. Top-level calls run on a screen-sized
pseudo-terminal (the program behaves interactively: columns, colour)
with stdin disconnected, and their output is streamed into a scrollback
pane that fills the screen above the prompt — so command results stay
visible, in colour, in the interactive UI. A program that must own the
terminal (full-screen or input-reading) is launched with `run`, which
suspends the UI for its lifetime.

The scrollback pane keeps recent output and renders ANSI colour;
`PgUp`/`PgDn` scroll through it, and `clear` empties it.

A row above the prompt always shows the keys for the CURRENT editor
state — plain editing, completion popup (shown/engaged), and history
search each get their own instructions as they activate.

Completion popup: candidates for the word under the cursor appear in a
popup as you type. `Tab` engages the popup and then cycles the
highlight (`↓`/`↑` also move it once engaged); `Enter` inserts the
highlighted candidate into the line (an un-engaged popup never takes
`Enter` — that submits the line); `Esc` closes the popup; typing
refines the word and disengages. The popup's border titles show the
highlight position, the total, how many entries are clipped, and the
keys that operate on it.

The first word completes from built-ins, user functions, and executables
on the configured command path. Later words use the first word's recorded
type signature: `file` and `path` parameters list filesystem entries,
`directory` parameters list directories, and `executable` parameters list
executables. Parameters of other types do not offer unrelated filesystem
names. Optional and variadic parameter markers are honored.

Hot-key surface (interactive shell):

- `Tab` — show/engage the completion popup; cycle the highlight.
- `↓` / `↑` — move the highlight while the popup is engaged
  (otherwise: history).
- `Enter` — insert the highlighted completion (engaged popup only;
  otherwise submits the line).
- `Esc` — dismiss the completion popup.
- `F1` — context help.
- `F2`, `F3`, `F4` — insert the first, second, third VISIBLE popup row.
- `PgUp` / `PgDn` — scroll the output pane.
- `F5` — insert the highlighted completion (same as `Enter` on an
  engaged popup).
- `F6`–`F10` — run a user-defined command stored in the variable of the
  same name (e.g. `set F6 "puts hello"`).
- `Up`, `Down` — navigate history.
- `Ctrl-R` — reverse-incremental history search. Starts a search-mode
  prompt; subsequent characters extend the pattern, `Ctrl-R` again
  steps to an older match, `Enter` accepts the match into the input
  line, `Esc` (or `Ctrl-C` / `Ctrl-G`) abandons the search and
  restores the previous input.
- `Ctrl-D` — exit on an empty line.
- `Ctrl-C` — cancel the current input line.

Completions are drawn from three sources: built-in command names,
executables found in the search path, and files in the current
directory.



## Evaluation server

When `start-eval-server` is called with a port number, the interpreter
exposes an HTTP endpoint at `/eval`, bound to the loopback interface
only — the endpoint is unauthenticated remote code execution by
design, so it is deliberately unreachable from the network. `GET`
accepts a `code` query parameter; `POST` accepts a `code` form field.
The endpoint parses and evaluates the supplied code in the running
interpreter's state (the session's functions and variables are
visible, and code evaluated here mutates the session) and returns the
result as a textual representation of the resulting tree. A runtime
error is returned as the response body; an internal interpreter panic
is reported to the server's own console and answered with a generic
message.


## Embedding

The interpreter is embeddable. An embedder can:

- create a fresh interpreter state;
- supply an extra-built-ins callback that is consulted before the
  fallback to external-program execution, allowing the embedder to add
  domain-specific commands;
- evaluate code, run pre-parsed trees, and inspect the result.

The C shared-library interface owns one interpreter session and serializes calls into it. `XshInit` creates or resets the session. `XshEval` requires non-null code and filename strings; it returns a newly allocated result string on success and null on initialization, input, language-runtime, or internal-interpreter failure. `XshLastError` returns a newly allocated explanation for the most recent failed call. The caller releases every non-null string returned by `XshEval` or `XshLastError` with `XshFree`. `XshClose` releases the interpreter session; evaluation then fails until the next `XshInit`. No panic crosses the C boundary.


## Project website

Publish `website/` at https://xsh.graubl.com/ and https://graubl.com/xsh/. Keep copy curt, technical and written for experienced systems programmers, with downloads directly in the top section, verified runnable examples for both `xsh` (structured `[cmd ...]` capture, explicit `glob`, `pipe`, built-in `stdlib.xsh` dicts and JSON) and `xshc` (inlined higher-order loops and `O(1)`-stack tail recursion compiled to C11 and zero-dependency Rust), and an explicit table contrasting the `xsh` interpreter and `xshc` compiler.

`release-website.xsh` exports committed `HEAD` as `website/xsh-v0.1.1-source.tar.gz` and builds `website/xsh-v0.1.1-macos-universal2.tar.gz` (ad-hoc signed `arm64` + `x86_64` macOS 11+ `bin/xsh` and `bin/xshc`, `share/xsh/{xsh_rt.h,xsh_rt.rs,stdlib.xsh}`, and `LICENSE`) inside an isolated staging directory without reading uncommitted working-tree files. `Copy install command` copies `curl -fsSL https://xsh.graubl.com/install.sh | sh`, and `View command` discloses it. `website/install.sh` verifies SHA-256 checksums before extraction, installs the Universal 2 release on macOS 11+ (checking code signatures) or bootstraps from the C11 source archive with `${CC:-cc}` on Linux, BSD and other POSIX systems (or when `XSH_FROM_SOURCE=1`), places the release under `~/.local/libexec/xsh-0.1.1`, links `xsh` and `xshc` into `~/.local/bin` while backing up distinct existing files, updates the shell profile `PATH` once when required, and runs an arithmetic check on the installed binary. `test-website.xsh` exercises both installation paths in isolated temporary homes and verifies interpreted and `xshc`-compiled execution.
