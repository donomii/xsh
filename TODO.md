# TODO

- [x] Dicts, string-find/replace and JSON encode/decode in stdlib.xsh; tests in tests/test_dict.xsh, tests/test_strings.xsh, tests/test_json.xsh, run on all backends by tests/check_backends.py.
- [ ] Varargs (`name ...`) in the compiler: xshc treats `...` as an ordinary parameter, so stdlib functions avoid varargs.
- [ ] C backend reads a bare leading-zero number such as 02134 as octal (1116); the Rust backend reads 2134.
- [ ] Compiled C programs print only `error` for native runtime errors; the interpreter and Rust backend print the message.
- [ ] tests/test_semantics.xsh, interpreter: `typeof foo` is `string` (the lexer makes every bare word a string), `typeof {x | id x}` is `list` (lambdas are lists), `typeof [pipe]` is `void` (no error value).
- [ ] tests/test_semantics.xsh, C backend: calling a returned lambda, `[[make-adder 3] 4]`, compiles as an external command ("could not find {y void + y 3} in PATH").
- [ ] tests/test_semantics.xsh, Rust backend: the Rust runtime has no `glob` builtin.
- [ ] Both compilers: a `/* … */` comment inside `[ … ]` (`[+ 1 2 /* inline */]`) makes the whole program fail with "could not find  in PATH".
- [ ] String starts-with/ends-with/contains/lower-case.
- [ ] Non-copying array or faster lrange; stdlib map/fold and dict lookups are O(n²)/O(n) through lrange and lindex.
- [ ] Early return and catchable errors beyond try-exec-cmd.
- [ ] Unix time as an integer, date formatting, file append.
- [ ] General `serve port { request | … }` from the start-eval-server socket code.
- [ ] Regex via POSIX regcomp/regexec.
