# TODO

- [x] Dicts, string-find/replace and JSON encode/decode in stdlib.xsh; tests in tests/test_dict.xsh, tests/test_strings.xsh, tests/test_json.xsh, run on all backends by tests/check_backends.py.
- [ ] C backend reads a bare leading-zero number such as 02134 as octal (1116); the Rust backend reads 2134.
- [ ] tests/test_semantics.xsh, interpreter: `typeof foo` is `string` (the lexer makes every bare word a string).
- [ ] Interpreter: extra arguments to a function or lambda are ignored instead of being an arity error, and calling a list tries to run a program. A lambda turned into text shows the parameters of the compiled lambda that holds it.
- [ ] tests/test_eval.xsh, interpreter: `eval` of a tree runs its text as a program. tests/test.xsh stops at a `join` of a nested list.
- [ ] Interpreter: recursion between 2000 and 4000 calls deep overflows the stack, and stdlib `range`, `map` and `fold` recurse once per element.
- [ ] tests/test_semantics.xsh, Rust backend: the Rust runtime has no `glob` builtin.
- [ ] Review compatibility gaps against the pinned Go reference in SPEC.md under "Comparison with the Go implementation"; retain the intended contract rather than reproducing Go bugs.
- [ ] Close the gaps listed in SPEC.md under "Differences between this specification and `xshc`".
- [ ] String starts-with/ends-with/contains/lower-case.
- [ ] Non-copying array or faster lrange; stdlib map/fold and dict lookups are O(n²)/O(n) through lrange and lindex.
- [ ] Early return and catchable errors beyond try-exec-cmd.
- [ ] Unix time as an integer, date formatting, file append.
- [ ] General `serve port { request | … }` from the start-eval-server socket code.
- [ ] Regex via POSIX regcomp/regexec.
