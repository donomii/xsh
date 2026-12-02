/* Lambda body shapes. The brace can hold any combination of:
   - empty params (`|` followed only by whitespace + body), or named params
   - body on the same line as `|`, or body on later lines
   - trailing newline before `}`, or no trailing newline
   All combinations should evaluate the body and return the last value. */

puts "--- lambda body shape tests ---"

/* single-line, single-statement body */
func b1 { | + 2 3 }
test "single line, single stmt"           5 [b1]

/* body on same line as |, trailing newline before } */
func b2 { | + 2 3
}
test "same-line body + trailing \\n"      5 [b2]

/* body on its own line below | */
func b3 { |
+ 2 3
}
test "body on next line"                  5 [b3]

/* multi-statement body */
func b4 { |
puts intermediate
+ 2 3
}
test "multi-statement, returns last"      5 [b4]

/* anonymous lambda with empty params */
test "anon lambda { | + 2 3 }"            5 [{ | + 2 3 }]

/* anonymous lambda, body on same line, trailing \n */
test "anon { | + 2 3 \\n }"               5 [{ | + 2 3
}]

/* one-arg lambda */
test "anon { x | + x 1 }"                 6 [{ x | + x 1 } 5]

puts "--- lambda body shape tests done ---"
