# TODO

- [x] Dict type (`dict`, `dict-get`, `dict-set`, `dict-del`, `dict-has?`, `dict-keys`, `dict-values`, `dict-pairs`) in both runtimes, the compiler, the interpreter and SPEC.md; tests in tests/test_dict.xsh.
- [ ] Dict set and delete copy the whole dict (O(n)); a trie would make them O(log n).
- [ ] Compiled C programs print only `error` for runtime errors; the interpreter and Rust backend print the message.
- [x] `string-find` and `string-replace`; tests in tests/test_strings.xsh.
- [ ] String starts-with/ends-with/contains/lower-case.
- [ ] Non-copying array or faster lrange; stdlib map/fold are O(n²) through lrange.
- [ ] Early return and catchable errors beyond try-exec-cmd.
- [ ] JSON encode/decode.
- [ ] Unix time as an integer, date formatting, file append.
- [ ] General `serve port { request | … }` from the start-eval-server socket code.
- [ ] Regex via POSIX regcomp/regexec.
