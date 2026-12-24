/* Lambdas as values. Needs stdlib.xsh for `test`. */

# --- making, storing, returning and calling ---
test "typeof lambda" lambda [typeof {x | id x}]
test "call in head position" 7 [{a b | + a b} 3 4]
test "call through with" 9 [with {square} = { {x | * x x} } { square 3 }]
func make-adder2 {n | return {y | + y n}}
test "call a returned lambda" 7 [[make-adder2 3] 4]
test "call from a list" 10 [[lindex [list {x | + x 1} {x | * x 2}] 1] 5]
test "no parameters" 5 [{| + 2 3}]
test "varargs" {1 {2 3}} [{first rest ... | list first rest} 1 2 3]
test "varargs with none left" {1 {}} [{first rest ... | list first rest} 1]
test "lambda in a dict" 12 [[dict-get [dict-set [dict-from {}] double {x | * x 2}] double] 6]
test "lambda returned from if" 6 [[if 1 { return {x | + x 1} } else { return {x | - x 1} }] 5]

# --- every function takes lambdas ---
func apply1 {f x | f x}
func twice {f x | f [f x]}
func compose {f g | return {x | f [g x]}}
func pass-on {f x | apply1 {y | f [f y]} x}
func apply-all {fs x | map {f | f x} fs}
func count-down {f n | if [eq n 0] { f n } else { count-down f [- n 1] }}
func call-each {x fs ... | map {f | f x} fs}
test "user function calls a lambda" 49 [apply1 {x | * x x} 7]
test "user function calls it twice" 12 [twice {x | * x 2} 3]
test "compose" 7 [[compose {x | + x 1} {x | * x 2}] 3]
test "pass a lambda on" 7 [pass-on {x | + x 2} 3]
test "list of lambdas" {6 10} [apply-all [list {x | + x 1} {x | * x 2}] 5]
test "lambda through a loop" done [count-down {n | id done} 1000]
test "lambdas as varargs" {6 10} [call-each 5 {x | + x 1} {x | * x 2}]
test "lambda takes a lambda" 16 [{f x | f [f x]} {x | * x 2} 4]
test "id returns a lambda" 8 [[id {x | + x 1}] 7]
test "cons, length and lindex" 4 [[lindex [cons {x | + x 1} {a}] 0] 3]

# --- names of functions and builtins are values too ---
func add1 {x | + x 1}
test "map a function name" {2 3 4} [map add1 {1 2 3}]
test "fold a builtin name" 6 [fold + 0 {1 2 3}]
test "filter with a passed lambda" {3 4} [{keep | filter keep {1 2 3 4}} {x | gt x 2}]
test "builtin through a function" 3 [apply1 length {a b c}]
test "reverse by name" {{2 1} {4 3}} [map reverse {{1 2} {3 4}}]

# --- outer variables are copied in and cannot be changed ---
with {n} = {1} {
	with {f} = { {x | + x n} } {
		with {n} = {100} {
			test "keeps the value it was made with" 6 [f 5]
			test "inner variable is separate" 105 [+ 5 n]
		}
	}
}
with {xs} = { {1 2 3} } {
	with {change} = { {i v | lset xs i v} } {
		test "lambda returns a changed copy" {9 2 3} [change 0 9]
		test "outer list is unchanged" {1 2 3} xs
		test "each call starts from the same value" {1 9 3} [change 1 9]
	}
}
test "one value per iteration" {11 12 13} [map {f | f 10} [map {n | id {x | + x n}} {1 2 3}]]
test "parameter hides outer variable" 6 [[{x | id {x | + x 1}} 100] 5]
test "three levels" 6 [[[{a | id {b | id {c | + a [+ b c]}}} 1] 2] 3]
test "captured lambda" 11 [[{f | id {x | f [f x]}} {x | + x 3}] 5]

# --- results survive the arena they were made in ---
func make-many {n acc | if [eq n 0] { return acc } else { make-many [- n 1] [cons {x | list n x [join [list n x] "-"]} acc] }}
test "lambdas built in a loop" {{1 a 1-a} {2 a 2-a} {3 a 3-a}} [map {f | f a} [make-many 3 {}]]
test "long fold" 1000 [length [fold {acc x | join [list acc "y"] ""} "" [range 1 1000 1]]]

# --- errors ---
test "errors in a lambda reach try" caught [try { {x | / x 0} 1 } { err | id caught }]
test "work continues after try" 3 [seq [try { {x | / x 0} 1 } { err | id caught }] [+ 1 2]]

# --- pipes ---
func shout {s | join [list [trimRight s] "!"] ""}
test "pipe through a lambda" "hello!" [pipe { echo hello } { x | shout x }]
with {mark} = {"?"} {
	test "pipe stage keeps outer variables" "a?b?" [pipe { | join [list a [chr 10] b] "" } { each-line { x | join [list x mark] "" } }]
}

puts lambda-suite-complete
