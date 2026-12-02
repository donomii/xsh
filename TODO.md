# TODO

- [x] Dicts, string-find/replace and JSON encode/decode in stdlib.xsh; tests in tests/test_dict.xsh, tests/test_strings.xsh, tests/test_json.xsh, run on all backends by tests/check_backends.py.
- [ ] Varargs (`name ...`) in the compiler: xshc treats `...` as an ordinary parameter, so stdlib functions avoid varargs.
- [ ] C backend reads a bare leading-zero number such as 02134 as octal (1116); the Rust backend reads 2134.
- [ ] Compiled C programs print only `error` for native runtime errors; the interpreter and Rust backend print the message.
- [ ] String starts-with/ends-with/contains/lower-case.
- [ ] Non-copying array or faster lrange; stdlib map/fold and dict lookups are O(n²)/O(n) through lrange and lindex.
- [ ] Early return and catchable errors beyond try-exec-cmd.
- [ ] Unix time as an integer, date formatting, file append.
- [ ] General `serve port { request | … }` from the start-eval-server socket code.
- [ ] Regex via POSIX regcomp/regexec.
