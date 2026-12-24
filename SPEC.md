# XSH

A cross-platform shell and scripting language. Homoiconic: source code and
runtime data share one tree representation. Evaluation is tree rewriting:
the interpreter recursively reduces subtrees into atoms, then folds them
into the parent. Not Lisp.

This document specifies the intended language and shell contract. It is not a
claim that every implementation already conforms. The original Go interpreter
lives in `donomii/racketprogs/xsh`; this repository contains the self-hosted
interpreter and compiler. The sections "Comparison with the Go implementation"
and "Differences between this specification and `xshc`" distinguish observed
implementation behavior from the contract. In particular, the Go execution,
embedding and editor APIs described below are not APIs exported by the
self-hosted interpreter.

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
- `"text"` — a string literal. It may span lines. A backslash makes the
  next character literal, so `\"` is a quote and `\n` is the letter `n`;
  use `[chr 10]` for a newline. Variables are not expanded inside it.
- `#…<newline>` and `/* … */` — comments.
- `$NAME` — read the variable `NAME`.

Whitespace and newlines are significant only as separators. Line breaks
inside `{ … }` introduce new statements; on a single line, `seq` is used
to chain expressions. Spaces around a lambda's `|` are optional, and its
body may start on the same line as the `|` or on a later one.


## Atoms

The interpreter distinguishes:

- **Symbol** — a bare word. Numbers are symbols; the language does not
  promote between integer and floating types. Operations on integers and
  floats are spelled differently (e.g. `+` vs `+.`). A quoted number is
  accepted wherever a number is expected.
- **String** — a quoted text value.
- **List** — an ordered collection of atoms, written `{ … }`.
- **Lambda** — a parameterised, unevaluated body, with copies of the outer
  variables it uses. It can be stored, passed to any function, returned
  and called like any other value.
- **Void** — "nothing happened". Returned by statements with no useful
  result and filtered out of result lists in some contexts.
- **Error** — a value carrying a message and a source location.


## Variables

There is one global namespace. It is shared with the operating system's
process environment: writing a variable from xsh updates the corresponding
environment variable, and reading a variable falls back to the environment
if no in-shell value is set. Subprocesses inherit the variables their
parent has set. A variable holds a string: setting one to a list is an
error. Use `join` to make a string, or bind the list with `with`.

Variable references (`$NAME`) resolve at the moment of evaluation, not
when an enclosing lambda is constructed. A `$NAME` inside a lambda body
therefore tracks whatever the variable holds at call time.

Parameters and `with` names from an outer scope are different. Their
values are copied into a lambda when it is made, and the lambda can only
read them. Binding the same name again, inside or outside the lambda,
does not change the copy.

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

Every function accepts lambdas as arguments and can call them. A call's
head may be a variable or a `[...]` expression that holds a lambda, and
the name of a function or built-in can be used wherever a lambda can. A
bracket that holds only another `[...]` has that value and does not call
it; to call a lambda that takes no arguments, bind it with `with` or
write it as the head.

Each call computes in its own arena. Arguments are passed in as copies
or as pointers to values that cannot change, the result is copied out to
the caller, and the arena is destroyed.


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
standard error, and returns a list `{ exit-code stdout stderr }`. A
program that starts and exits non-zero still returns this list; only a
program that cannot be started is an error.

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

`run-tests.xsh` runs the Go unit suites from any working directory.
`cross-build.xsh` uses native Go tools with CGO disabled to build the CLI and
guardian for Windows amd64 and Linux arm64 under `build/<platform>/`. It also
compiles the Windows guardian test executable without running it. The scripts
need no arguments, use XSH_SCRIPT_DIR for paths, and stop at the first failed
command with that command's exit status. Generated cross-build outputs stay out
of Git. These are compilation checks; running the Windows test executable and
checking real console interrupts remain separate verification steps.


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
  false. `eq` is structural on lists, compares other values by their
  text, and is `0` for a list and a non-list.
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

- `+ a b`, `- a b`, `* a b`, `/ a b` — integer arithmetic. `/` discards
  the fraction. A leading `+` or `-` is allowed; any other text that is
  not an integer, including a float, is an error, as is division by zero.
- `+. a b`, `-. a b`, `*. a b`, `/. a b` — floating-point arithmetic.

### Lists

- `list a b …` — construct a list, evaluating its elements.
- `cons x list` — prepend `x` to `list`; returns a new list. The second
  argument must be a list.
- `empty? seq` — `1` if `seq` is empty, `0` otherwise. Polymorphic: a
  list with no elements or the empty string.
- `length seq` — number of elements in a list, or number of runes in a
  string.
- `lindex list i` — element at position `i`, counting from 0. A position
  outside the list is an error, here and in `lset` and `lrange`.
- `lset list i v` — set element at position `i` to `v`; returns the
  list.
- `lrange list start end` — sublist; the symbols `start` and `end` are
  accepted as the corresponding bounds. The element at `end` is not
  included.
- `range start end step` — generate an integer list that includes `end`
  when the steps reach it.
- `split string delimiter` — break a string into a list of pieces. An
  empty delimiter splits it into characters.
- `join list separator` — assemble a list into a string. A nested list is
  an error.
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
- `typeof v` — the runtime type of `v`: `symbol`, `string`, `list`,
  `lambda`, `void` or `error`.

### Interpreter state

- `eval tree` — evaluate a parsed tree. The result does not depend on how
  the tree was reached: a literal, a function argument and a list built
  with `cons` all evaluate alike.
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


## Comparison with the Go implementation

The reference reviewed here is [`donomii/racketprogs` at
`a5a31e8a80099a543720b13d090fbe43cfdcf765`][go-revision], the repository HEAD
when this comparison was made. It is the older Go implementation, not the
self-hosted `xsh` binary built by this repository. The findings below come from
source inspection; they are not claims that the Go CLI passed the tests in
this repository. A direct `GO111MODULE=off go test ./xsh ./autoparser` could
compile `autoparser`, but could not build `xsh` without its unvendored
`github.com/donomii/goof` and `github.com/pterm/pterm` dependencies. The checkout
uses relative imports and has no `xsh/go.mod`.

**Shared design and implementation boundaries**

The Go [evaluator][go-evaluator] implements `treeReduce`, `eval`,
`blockReduce`, argument substitution and `ScopeBarrier` directly. Brace lists
are left unevaluated, bracket calls reduce before their enclosing call, and
`func`/`proc` definitions are installed dynamically. Named functions are looked
up before built-ins; redefining one replaces its map entry. `return` and `id`
are identities, not early exits. `$NAME` is resolved when its node is reduced,
so an unevaluated function body reads the value at call time. The self-hosted
interpreter instead uses explicit environments and closure values; shared
syntax does not establish identical scoping or error behavior.

| Contract or feature | Go implementation at the reference revision |
|---|---|
| String escapes and comments | [The parser][go-parser] removes a backslash before the next character, so `"\n"` contains `n`. It recognizes `#` comments, but `ParseXSH` does not install a `/* … */` comment rule. `Stringify` also prints `Found string: …` diagnostics to stdout. |
| No variable expansion in quoted strings | `treeReduce` checks `S(v)` for a leading `$` without checking whether the node was quoted. Thus a whole quoted value beginning with `$` is also treated as a variable reference; this is not interpolation within arbitrary text. |
| Numbers retain their spelling | Bare numbers remain raw text until an operation converts them. `010` is not an octal literal. [Integer conversion][go-converters] uses decimal `strconv.Atoi`, with host-sized `int`, and ignores its error; floating conversion also ignores errors. |
| Strict arithmetic and conditions | Invalid integer text such as `1.5` converts to zero, so `[+ 1.5 2]` produces `2`. Integer division by zero panics. `if` uses the same unchecked integer conversion, so non-numeric conditions are false. These are not recoverable language error values. |
| `if` requires `else` | A two-argument `if` is accepted. A false condition without an else returns void and emits a warning. `when` is not provided. |
| Structural `eq` | [The built-in][go-builtins] compares `S(a)` and `S(b)` only. Ordinary brace lists have empty string/raw fields, so distinct lists such as `{a}` and `{b}` compare equal. |
| Boolean and floating results | `nand` is false only when both operands have the exact text `1`; `[nand 2 2]` is `1`. Floating results use Go's `%v` formatting, including `0.30000000000000004` for `[+. 0.1 0.2]`. |
| Named and anonymous varargs | Named `func`/`proc` calls collect a trailing `rest ...` parameter into a list. Direct lambda calls only check exact parameter count and do not implement that collection. Arity failures can exit the process; `ReplaceArg` itself panics on unequal counts. |
| Hygienic substitution and `eval` | Substitution marks copied arguments with scope barriers, and reduction stops at a barrier. `RunTree` does not remove those barriers, so source inspection does not establish the contract that literal and substituted trees always behave alike under `eval`. `checkArgs` also rejects overlapping nested lambda parameter names by exiting. |
| Type signatures and `typeof` | Built-in signatures check arity, but type mismatches only warn and execution continues. The `type` built-in calls `SetType(s, f, types)` with `f == "type"`, so it overwrites the signature for `type`, not the named target. There is no `typeof` built-in. Internal `typeOf` calls both raw words and nonempty quoted values `string`, and empty quoted text falls through to `void`. |
| String-only globals and unset variables | `set` uses `S(value)` without rejecting lists, so a normal brace list stores an empty string. A missing variable exits 1; an empty environment variable also counts as missing unless present in `State.Globals`. |
| String/list `length` and `empty?` | Signatures expect lists. `length` counts `Node.List`, so a string yields zero after a type warning. `empty?` treats every node with a nil list, including a nonempty string, as empty. |
| Checked list bounds | `lindex`, `lset` and `lrange` directly index/slice Go arrays. Out-of-range access panics. `lrange` supports `start` and exclusive `end`; `lset` mutates the list's backing slice. |
| `join` rejects nested lists | `ListToStrings` detects a nested list, but `join` discards its error and joins the returned nil slice, yielding an empty string. |
| Standard library | [The Go stdlib][go-stdlib] provides `map`, `fold`, `reverse`, `range` and Boolean helpers. It lacks `filter`, dicts, string-find/replace and JSON encode/decode. Its `map` only stops at length one, so an empty input reaches an out-of-range `lindex`. |
| `TreeToJson` produces valid JSON | The Go serializer manually concatenates values, omits commas and does not correctly escape strings. Its output is not the JSON contract above. |

**Processes, interactive use and embedding**

| Contract or feature | Go implementation at the reference revision |
|---|---|
| Captured `{exit-code stdout stderr}` | `runWithGuardianCapture` returns one stdout string; the external-command fallback wraps it as a string node. There is no result triple. On Unix, the [guardian][go-guardian] noninteractive path prints the capture and exits 0 even when the child call reports an error. Interpreter-side launch errors can exit 1. |
| Statement-position PTY and disconnected stdin | `ShellEval` selects interactive execution at the appropriate reduction level; file execution uses `Eval` and capture mode. The [Unix PTY helper][go-pty] puts the terminal in raw mode and copies stdin to the child. There is no specified scrollback-pane routing or disconnected-input policy. `run` uses the interactive guardian path. |
| List arguments splice into external argv | `ListToStrings(command)` rejects list arguments; the fallback logs the conversion error and returns void. It does not flatten lists into argv. |
| Shell and process vocabulary | `run`, `cd`, `..`, `shell` and `sleep` exist. `pipe`, `glob`, `files`, `cwd`, `pwd`, `dirs`, `prompt`, `now`, `hostname`, `user`, `clear`, `last-exit-code`, `background`, `jobs`, `wait`, `follow`, `kill`, `stop`, `cont`, `bg` and `fg` have no built-in or stdlib definition. Such names fall through to external-command lookup; a system program with the same name does not implement the specified xsh contract. Auto-cd is absent. |
| Startup and script paths | [The CLI][go-cli] loads its embedded stdlib and evaluates the supplied filename directly. It does not set `XSH_SCRIPT_DIR` or load `.xshrc`. `run-tests.xsh` and `cross-build.xsh` are absent from this Go checkout as well as this repository. |
| Interactive completion | The Go CLI uses `lined`, history and completion callbacks. Its TAB handler inserts a completion immediately, F5 recomputes completion, and F2 has an empty handler; it does not implement the popup engagement and key contract in the Interaction section. |
| Platform guarantees | Both Linux and Darwin have PTY helpers. The guardian's Windows branch uses a different raw-console/start path; the described post-start console-ignore policy is not implemented here. These source observations do not verify Windows console behavior or cross-buildability. |
| Evaluation server | There is no `start-eval-server` definition or HTTP evaluation endpoint in the Go xsh sources. |
| Go embedding | `New`, `Eval`, `Parse`, `RunTree` and `State.ExtraBuiltins` exist. The extra-built-ins callback runs after named-function lookup but **before** ordinary built-ins, so it can intercept built-in names as well as external fallback. |
| C embedding contract | [The Go C bridge][go-bridge] exports only `XshInit` and `XshEval`, using one global state pointer. It has no `XshLastError`, `XshFree`, `XshClose`, mutex or panic recovery; evaluating before initialization panics. Returned `C.CString` allocations have no exported release helper. The safer interface described below is a target contract, not this bridge's current ABI. |

The comparison records compatibility gaps; it does not redefine the intended
contract to preserve accidental Go behavior. In particular, Go's permissive
numeric conversion, list equality and process exits should not be used as
conformance expectations for the compiler.

[go-revision]: https://github.com/donomii/racketprogs/tree/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh
[go-evaluator]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/main.go
[go-builtins]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/builtins.go
[go-converters]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/typeconverters.go
[go-parser]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/autoparser/main.go
[go-stdlib]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/stdlib.xsh
[go-guardian]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/cmd/xshguardian/main.go
[go-pty]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/cmd/xshguardian/platform_darwin.go
[go-cli]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/cmd/xsh/main.go
[go-bridge]: https://github.com/donomii/racketprogs/blob/a5a31e8a80099a543720b13d090fbe43cfdcf765/xsh/cmd/libxsh/libxsh.go


## Execution model: `xsh` vs `xshc`

XSH has two execution engines in this repository:

- **`xsh`** ([selfhost/xsh_interp.xsh](selfhost/xsh_interp.xsh)) — the interactive shell and interpreter.
- **`xshc`** ([selfhost/xshc.xsh](selfhost/xshc.xsh)) — the self-hosted ahead-of-time compiler, with a C11 backend ([compiler/runtime/xsh_rt.h](compiler/runtime/xsh_rt.h)) and a zero-dependency Rust `std` backend ([compiler/runtime/xsh_rt.rs](compiler/runtime/xsh_rt.rs), invoked via `-rs` / `-emit-rs`).

The interactive `xsh` binary is itself produced by compiling `selfhost/xsh_interp.xsh` with `xshc`. The table compares how they run a program; the places where compiled programs depart from this specification are listed after it.

| Aspect | `xsh` (Interpreter) | `xshc` (AOT Compiler) |
|---|---|---|
| **Evaluation mechanism** | Parses source into a homoiconic AST and recursively evaluates statements and `[...]` sub-expressions at runtime (`eval_stmt`, `eval_expr`). | Lexes and parses once at compile time, lowers the AST directly to C11 or Rust source, and compiles to a native binary (`clang -O2` or `rustc -O`). |
| **Lexical binding (`func`, `with`, lambdas)** | Conceptual model is hygienic textual substitution with scope barriers; the self-hosted interpreter realizes this by threading an explicit lexical environment (`env`) and capturing it in first-class closure values. | Compiled directly to native C/Rust local `XVal` variables resolved statically via a compile-time symbol table (`env_lookup`). Zero runtime environment lookup. |
| **Global variables (`$NAME`, `set`)** | Dynamic process-environment namespace; `$NAME` resolves at evaluation time. | Same: `$NAME` emits a runtime environment lookup (`xsh_getenv_req`), and `set` mutates the process environment. |
| **Call dispatch & shadowing** | Dynamic lookup on every call: lexical `env` → runtime `fenv` (user `func`/`proc`, able to shadow built-ins and be redefined in the REPL) → built-in → `PATH` external command. | A head that is a local variable or a `[...]` expression is called as a value at run time (`xsh_call_value`). Other heads are looked up at compile time: top-level `func` definitions emit direct native calls and shadow built-ins; known built-ins emit direct runtime calls; unknown heads run an external command. Functions are also registered by name, so a name can be passed as a value. No runtime function redefinition. |
| **Recursion & stack** | Each recursive call consumes an interpreter evaluation frame. | **Self-tail-call optimization (TCO)**: tail-position self-recursion through `if`/`else`, `with`, and final statements compiles to a native loop (`goto xsh_tco` in C11, `loop { ... continue; }` in Rust) using O(1) stack space. |
| **Lambdas & higher-order functions** | First-class values. An interpreted lambda is a compiled lambda that holds its parameters, body and environment. | First-class values. Each lambda becomes a native function and a closure value holding copies of the outer variables it uses. `map`, `filter` and `fold` call whatever function value they are given. |
| **Runtime `eval` & REPL** | Full interactive REPL with fish-style autosuggestions, syntax highlighting, history, Tab completion, `try`-guarded line evaluation, and runtime `eval`. | Standalone ahead-of-time executable; no REPL loop unless the compiled program implements one (as `xsh_interp.xsh` does). |
| **Memory management** | Inherits the runtime of whichever backend compiled `xsh`. | **C11 backend**: every function and lambda call has its own arena, destroyed when the call returns, with compaction of live values in tail-call loops and `fold`. **Rust backend**: value-passed `XVal::Int(i64)`, `Rc<[u8]>` strings/symbols, `Rc<Vec<XVal>>` lists and `Rc<XClosure>` lambdas for O(1) clones with no arena bookkeeping. |
| **Error handling (`try`)** | `try { body } { err \| handler }` catches runtime errors as strings; top-level REPL lines are wrapped in `try` so errors never kill the shell. | **C11 backend**: `setjmp`/`longjmp` + `pending_err` unwind to the nearest `try` handler (or `main` exit 1). **Rust backend**: `Result<XVal, String>` with `?` propagation and `match` on `try`. |
| **External commands & `pipe`** | Runs external commands directly via the runtime (`fork`/`execvp` and concurrent POSIX `pipe-exec`); top-level statements inherit stdout/stderr while `[...]` sub-expressions capture `{ exit-code stdout stderr }`. | Same direct OS execution (`fork`/`execvp` in C11, `std::process::Command` in Rust), without the guardian for ordinary external calls. The C runtime's `run` built-in uses `xshguardian`. `pipe` takes lambda and program stages; the Rust backend runs them one after another. |
| **Boolean `and` / `or`** | Eager (functions built on `nand` in `stdlib.xsh`); both operands always evaluate. | Eager (operands evaluate before boolean combination); use nested `if` when short-circuiting is needed. |

In C-compiled programs, a function or lambda passes small values directly and larger immutable values by pointer.
Each call releases its own arena. When a call returns, it copies only the parts of the return value
stored in its arena into the caller's arena. When a tail-call loop resets its arena, it copies only live
storage that arena owns. A new list or closure retains pointers to values created by its caller.

In the C backend, a built-in `eq` used directly as an `if` or `when` condition compares its operands
without allocating a result string. A one-byte `substr` result uses immutable shared storage.
For lists, `fold {acc item | cons item acc} right [reverse left]` constructs the combined element array
in one allocation when `cons` resolves to the built-in. An empty left list returns the accumulator directly.

### Differences between this specification and `xshc`

Each entry was checked by compiling and running a small program on both backends. Entries marked "Not specified" record where the two backends disagree and this specification does not say which is right. A name the compiler does not know is compiled as an external command, so a missing built-in either fails with `could not find NAME in PATH` or runs a system program of the same name.

**Functions and lambdas**

| Specification | C11 backend | Rust backend |
|---|---|---|
| `proc` defines a function. | Not supported: `proc` is run as an external command. | Same as C11. |
| A `func` inside another body defines the function when it runs. | Ignored. Only top-level definitions are compiled, and they can be called before the line that defines them. | Same as C11. |
| A later definition replaces an earlier one, including one from the standard library. | The build fails with a duplicate definition error. | Same as C11. |

**Values and variables**

| Specification | C11 backend | Rust backend |
|---|---|---|
| The contents of `{a b c}` are not evaluated. | They are evaluated: `{[+ 1 2] $HOME}` holds `3` and the home directory. | Same as C11. |
| A number keeps its text. | Leading zeros mean octal: `010` prints `8` and `02134` prints `1116`. `-0` prints `0`. | Leading zeros are dropped: `010` prints `10`. `-0` prints `0`. |
| A bare number may have any size. | One outside the signed 64-bit range fails to build. | Same as C11. |
| Reading an unset variable is an error that does not end the interpreter. | Raises a catchable error; without `try`, ends the program with exit code 1 and a message. | Gives an empty string and no error. |
| `set` accepts only a string value. | Matches. | Accepts a list and stores its printed text. |
| Not specified: `puts` of void. | Prints `void`. | Prints nothing. |

**Control flow and errors**

| Specification | C11 backend | Rust backend |
|---|---|---|
| `if` without `else` is an error. | Accepted: a false condition does nothing. | Same as C11. |
| Type signatures are checked before a call. | `type` is run as an external command and no signature is checked: `[length 5]` gives `1`. | Same as C11. |
| `eval` evaluates a tree. | Not supported. | Not supported. |
| `with` reports too few values. | The compiler itself stops with `lindex: index 1 out of range for list of length 1`. | Same as C11. |

**Arithmetic and logic**

| Specification | C11 backend | Rust backend |
|---|---|---|
| `+` and `-` take two arguments. | Matches. | Accept other counts: `[+ 1 2 3]` is `6` and `[- 5]` is `-5`. |
| Not specified: `nand` of numbers other than `0` and `1`. | True unless both arguments are `1`: `[nand 2 2]` is `1`. | False for any two nonzero numbers: `[nand 2 2]` is `0`. |
| Not specified: how floating-point results are printed. | Rounded to 15 significant digits: `[+. 0.1 0.2]` is `0.3`. | Shortest exact form: `0.30000000000000004`. |
| Not specified: the message when an integer operation is given a float. | Names the matching float operators. | Says only that the value is not an integer. |

**Commands and the shell**

| Specification | C11 backend | Rust backend |
|---|---|---|
| `pipe` stages run at the same time. | Matches. | Stages run one after another, each with its whole input ready. |
| `prompt`, `help`, `start-eval-server` | Not supported. | Not supported. |
| `tron`, `troff`, `dron`, `droff`, and `trace`, `debug`, `inform`, `warn`, `errors`, `helpful` | Not supported. | Not supported. |
| `glob`, `now`, `hostname`, `user`, `dirs`, `clear`, `sleep` | Supported, but `now` honours only the layouts `15:04:05`, `2006` and `2006-01-02`; any other gives the full date and time. | Not built in. `hostname`, `clear` and `sleep` run the system programs, so `sleep` counts seconds instead of milliseconds. The rest fail. |
| `run`, `background`, `jobs`, `wait`, `follow`, `kill`, `stop`, `cont`, `bg`, `fg` | Supported. `run` needs `xshguardian` and a terminal. | Not built in. |
| A bare directory name changes into it. | Matches. | Not supported. |
| A top-level external program runs on a pseudo-terminal through the guardian. | Runs directly and shares the program's own input and output. | Same as C11. |

The compiler does not load the standard library. `map`, `filter`, `fold`, `reverse`, `range`, `and`, `or` and `not` are built in. A program that uses any other library function, such as those for dicts and JSON, must include `stdlib.xsh` in its source, without the line `type lines string list`.

Both backends also provide words that this specification does not otherwise define, including `try`, `argv`, `getenv`, `readline`, `writefile`, `ord`, `substr`, `realpath`, `file-exists?`, `exec-cmd`, `try-exec-cmd` and `pipe-exec`. `try { body } { err | handler }` catches a missing external command on the Rust backend but not on the C11 backend.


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
