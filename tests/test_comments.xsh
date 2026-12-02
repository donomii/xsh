/* Tests that comments are removed from the parse tree before the
   runtime sees them. Hash is line-scoped (terminates at newline);
   block comments are inline. Both should be invisible to surrounding
   calls — no spurious void args. */

puts "--- comment tests ---"

/* baseline: no comment */
func baseline { | + 2 3 }
test "baseline (no comment)" 5 [baseline]

/* trailing block-comment in a function body (single-line form). The
   multi-line form with the closing brace on its own line is broken
   regardless of the comment because the trailing newline before the
   brace confuses the body parser — pre-existing bug, recorded in
   TODO.md. */
func trail_block { | + 2 3 /* answer */ }
test "trailing /* */ comment in body" 5 [trail_block]

/* block-comment inline inside an [...] expression */
test "/* */ inline in []" 5 [+ 2 /* middle */ 3]

/* block-comment inline between args of a top-level call returning a value */
func id_two { a b | + a b }
test "/* */ inline between user-fn args" 7 [id_two 3 /* and */ 4]

/* multiple block-comments on a line */
test "multiple /* */ inline" 6 [+ /* first */ 2 /* second */ 4]

/* comment-only line followed by code */
#standalone comment line
test "comment-only line then test" 1 1

/* trailing hash-comment on a non-function-body line */
set commented_var 42 #remember this
test "trailing # on a set call" "42" $commented_var

puts "--- comment tests done ---"
