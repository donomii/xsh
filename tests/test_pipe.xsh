/* pipe tests
   Each pipe is wrapped in [...] so the last stage's output is captured.
   trimRight strips the trailing newline that echo produces.

   Identity in xsh is `return x`, not bare `x`: lambda bodies have an
   implicit [] call, so { x | x } would try to run the chunk as a command.
   { x | return x } is the chunk-passthrough.

   A pipe in statement position streams to the shell's stdout (script
   and interactive modes); wrapping it in [...] captures instead. */

puts "--- pipe tests ---"

/* external | external */
test "ext | ext (echo | tr upper)" "HELLO" [trimRight [pipe { echo hello } { tr a-z A-Z }]]

/* external | function (identity via return) */
test "ext | fn (echo | { x | return x })" "hello" [trimRight [pipe { echo hello } { x | return x }]]

/* a one-parameter first function still gets no upstream and runs zero times */
test "fn | fn (no upstream)" "" [pipe { x | return x } { x | return x }]

/* a zero-parameter first function is a one-shot generator */
test "generator | function" "seed!" [pipe { | return seed } { x | join [list x "!"] "" }]

test "each-line framing" "a|b|" [pipe { | join [list a [chr 10] b [chr 10]] "" } { each-line { x | join [list x "|"] "" } }]
test "each-record custom delimiter" "[aa][bb]" [pipe { | return "aa--bb" } { each-record "--" { x | join [list "[" x "]"] "" } }]
test "each-chunk framing" "<ab><cd><e>" [pipe { | return abcde } { each-chunk 2 { x | join [list "<" x ">"] "" } }]
test "slurp framing" "[abc]" [pipe { | return abc } { slurp { x | join [list "[" x "]"] "" } }]

/* external | function | external */
test "ext | fn | ext" "HELLO" [trimRight [pipe { echo hello } { x | return x } { tr a-z A-Z }]]

/* function returning void writes nothing — downstream sees empty.
   seq with no args returns void, so this filter discards every chunk. */
test "ext | fn(void) emits nothing" "" [trimRight [pipe { echo hello } { x | seq }]]

/* multi-stage external chain */
test "ext | ext | ext" "HELLO" [trimRight [pipe { echo hello } { tr a-z A-Z } { cat }]]

/* user-defined xsh function used as a stage via lambda wrapper.
   The chunk arrives with a trailing newline; trimRight strips it,
   join builds the prefixed string, the result flows downstream. */
func prefix { s | join [list "X:" s] "" }
test "ext | fn(user-defined via wrapper)" "X:hello" [trimRight [pipe { echo hello } { x | prefix [trimRight x] }]]

/* stderr handling: `merge` folds a stage's stderr into its stdout so a
   downstream stage sees both; `mute` drops it. The child prints O to
   stdout and E to stderr; merged + sorted, a downstream `sort` yields
   "E\nO". */
test "pipe merge (stderr joins stdout)" "E
O" [trimRight [pipe { merge /bin/sh -c "echo O; echo E 1>&2" } { sort }]]
test "pipe mute (stderr dropped)" "O" [trimRight [pipe { mute /bin/sh -c "echo O; echo E 1>&2" } { cat }]]

/* UTF-8 chunk boundaries: a multibyte rune must never be split across
   two lambda-stage calls. Build a payload that puts é exactly astride
   the 4096-byte read boundary (4095 a's, then the 2-byte é), run it
   through a per-chunk marker transform, and require that é survives
   intact and that the payload really did arrive in multiple chunks. */
func dup {s n | if [gt n 0] { dup [join [list s s] ""] [- n 1] } else { return s }}
with { big4096 } = { [dup a 12] } {
	with { big4095 } = { [join [lrange [split big4096 ""] 0 4095] ""] } {
		with { payload } = { [join [list big4095 "éEND"] ""] } {
			with { out } = { [pipe {/bin/echo payload} {x | join [list x "|"] ""}] } {
				test "pipe-utf8-rune-intact" 2 [length [split out "é"]]
				test "pipe-utf8-multi-chunk" 1 [gt [length [split out "|"]] 2]
			}
		}
	}
}

puts "--- pipe tests done ---"
