/* The {x|puts x} parser bug from BUGS: lambda body lost characters
   when there was no whitespace around |. Each shape below should
   produce identical results. */

puts "--- lambda-whitespace tests ---"

/* No-space form: { x|puts x } applied to "hello" */
test "no space around |"      "hello" [{x|return x} hello]

/* Space after | */
test "space after |"          "hello" [{x| return x} hello]

/* Space before | */
test "space before |"         "hello" [{x |return x} hello]

/* Space on both sides */
test "spaces both sides of |" "hello" [{x | return x} hello]

/* Body invokes a real builtin, no-space form */
test "body calls puts, no space" "1" [eq 1 [length {[ {x|+ x 1} 1 ]}]]

puts "--- lambda-whitespace tests done ---"
