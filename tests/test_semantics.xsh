# Broad semantics tests. Every line uses the stdlib `test` helper:
#   test description expected actual
# A failure prints FAILED; runtests.sh greps for it.

# --- integer arithmetic ---
test "add" 4 [+ 2 2]
test "sub-negative" -1 [- 1 2]
test "mul" 6 [* 2 3]
test "div" 3 [/ 12 4]
test "div-truncates" 2 [/ 5 2]

# --- float arithmetic ---
test "addf" 3.75 [+. 1.5 2.25]
test "subf" 0.5 [-. 1 0.5]
test "mulf" 5 [*. 2 2.5]
test "divf" 2.5 [/. 5 2]

# --- number forms that must keep working under strict parsing ---
test "neg-add" -3 [+ -1 -2]
test "plus-prefix" 7 [+ +3 4]
test "quoted-number" 6 [+ "2" "4"]
test "if-nonzero-true" yes [if 2 { id yes } else { id no }]
test "if-negative-true" yes [if -1 { id yes } else { id no }]
test "if-zero-false" no [if 0 { id yes } else { id no }]

# --- comparisons ---
test "gt-true" 1 [gt 3 2]
test "gt-false" 0 [gt 2 3]
test "lt-true" 1 [lt 2 3]
test "lt-false" 0 [lt 3 2]
test "gtf" 1 [gt. 2.5 1.5]
test "ltf" 1 [lt. 1.5 2.5]

# --- eq: scalars and structural lists ---
test "eq-sym" 1 [eq foo foo]
test "eq-sym-ne" 0 [eq foo bar]
test "eq-str" 1 [eq "a b" "a b"]
test "eq-list" 1 [eq {1 2 3} {1 2 3}]
test "eq-list-ne" 0 [eq {1 2 3} {1 2 4}]
test "eq-list-len" 0 [eq {1 2} {1 2 3}]
test "eq-nested" 1 [eq {1 {2 3}} {1 {2 3}}]
test "eq-nested-ne" 0 [eq {1 {2 3}} {1 {2 4}}]
test "eq-list-scalar" 0 [eq {1} 1]
test "eq-empty" 1 [eq {} {}]

# --- strings ---
test "split" {a b c} [split "a,b,c" ","]
test "join" "a-b-c" [join {a b c} "-"]
test "chr" A [chr 65]
test "trimRight" hi [trimRight "hi   "]
test "percent-literal" "100% done" [id "100% done"]

# --- lists ---
test "cons" {0 1 2} [cons 0 {1 2}]
test "lindex" b [lindex {a b c} 1]
test "lset" {a X c} [lset {a b c} 1 X]
test "lrange" {b c} [lrange {a b c d} 1 3]
test "lrange-end" {b c d} [lrange {a b c d} 1 end]
test "lrange-start" {a b} [lrange {a b c d} start 2]
test "range" {1 2 3 4} [range 1 4 1]
test "length" 3 [length {a b c}]
test "length-empty" 0 [length {}]
test "empty-yes" 1 [empty? {}]
test "empty-no" 0 [empty? {a}]
# length / empty? are polymorphic over strings (rune-counted)
test "length-string" 5 [length "hello"]
test "length-string-rune" 4 [length "café"]
test "length-string-empty" 0 [length ""]
test "empty-string-yes" 1 [empty? ""]
test "empty-string-no" 0 [empty? "x"]

# --- stdlib map/fold/reverse ---
test "map" {2 3 4} [map {x| + x 1} {1 2 3}]
test "map-empty" {} [map {x| + x 1} {}]
test "map-one" {5} [map {x| + x 1} {4}]
test "fold" 10 [fold {a b| + a b} 0 {1 2 3 4}]
test "fold-empty" 0 [fold {a b| + a b} 0 {}]
test "reverse" {3 2 1} [reverse {1 2 3}]
test "reverse-empty" {} [reverse {}]
test "filter" {3 4} [filter {x| gt x 2} {1 2 3 4}]
test "filter-none" {} [filter {x| gt x 9} {1 2 3}]
test "filter-all" {1 2 3} [filter {x| gt x 0} {1 2 3}]
test "glob-no-match" {} [glob "zzz-no-such-file-*.qqq"]

# --- closures (enclosing params captured by nested lambdas) ---
func make-adder {n | return {y | + y n}}
test "closure-make-adder" 7 [[make-adder 3] 4]
test "closure-nested-map" {{11 12} {21 22}} [map {x| map {y| + x y} {1 2}} {10 20}]
func adder2 {a | id {b | id {c | + a [+ b c]}}}
test "closure-two-level" 6 [[[adder2 1] 2] 3]
func shadowf {x | id {x | + x 1}}
test "closure-shadow-inner-wins" 6 [[shadowf 100] 5]

# --- hygiene: user names colliding with stdlib internals ---
test "hygiene-alist" {2 3 4} [map {alist| + alist 1} {1 2 3}]
test "hygiene-f" {11 12 13} [map {f| + f 10} {1 2 3}]
test "hygiene-accum" 6 [fold {accum b| + accum b} 0 {1 2 3}]
func applyit {g x | g x}
test "hygiene-apply" 49 [applyit {x | * x x} 7]
func len1 {x | length x}
test "hygiene-head" 3 [len1 {a b c}]

# --- variadics ---
func vtest {first rest ... | list first rest}
test "varargs" {1 {2 3}} [vtest 1 2 3]
test "varargs-empty-tail" {1 {}} [vtest 1]

# --- with (destructuring bind) ---
with {a b} = {3 4} {
	test "with" 7 [+ a b]
}
with {x} = {[+ 20 22]} {
	test "with-evaluated" 42 x
}

# --- foreach ---
test "foreach-last" 3 [foreach v [list 1 2 3] { id v }]

# --- if ---
test "if-true" yes [if [gt 2 1] { id yes } else { id no }]
test "if-false" no [if [gt 1 2] { id yes } else { id no }]

# when: one-armed conditional, runs body only when true
test "when-true" ran [when 1 { id ran }]
test "when-false-void" void [typeof [when 0 { id ran }]]
test "when-cond-expr" hit [when [gt 3 2] { id hit }]

# --- seq ---
test "seq-last" 3 [seq [+ 1 1] [+ 1 2]]

# --- blocks ---
func trailing-stmt {|
	id 1
	id 2}
test "block-trailing-stmt" 2 [trailing-stmt]
func multi-stmt {|
	id 1
	id 2
}
test "block-multi-stmt" 2 [multi-stmt]
func blank-last {|
	id 5

}
test "block-blank-line-keeps-value" 5 [blank-last]

# --- booleans (stdlib on nand) ---
test "and" 1 [and 1 1]
test "and-f" 0 [and 1 0]
test "or" 1 [or 0 1]
test "or-f" 0 [or 0 0]
test "not" 1 [not 0]
test "nand" 0 [nand 1 1]
test "xor" 1 [xor 1 0]
test "xor-f" 0 [xor 1 1]
test "true" 1 [true]
test "false" 0 [false]

# --- typeof ---
test "typeof-symbol" symbol [typeof foo]
test "typeof-string" string [typeof "foo"]
test "typeof-list" list [typeof {1 2}]
test "typeof-lambda" lambda [typeof {x | id x}]
test "typeof-error" error [typeof [pipe]]

# --- dump / format surface ---
test "dump-list" "{1 2}" [dump {1 2}]

# --- capture triples from external commands ---
with { trip } = { [/bin/echo hi] } {
	test "capture-code" 0 [lindex trip 0]
	test "capture-stdout" hi [trimRight [lindex trip 1]]
	test "capture-stderr" "" [lindex trip 2]
}
/usr/bin/false
test "last-exit-code-capture" 1 [seq [lindex [/usr/bin/false] 0] [last-exit-code]]

# a command that LAUNCHES but exits non-zero returns its triple — it
# must not raise (only failures to start at all raise)
test "capture-nonzero-exit-is-a-value" 1 [lindex [/usr/bin/false] 0]

# loadfile reads real files (this suite runs from the repo directory)
test "loadfile-reads" 1 [gt [length [split [loadfile stdlib.xsh] [chr 10]]] 10]

# --- optional args in type sigs ---
# Go layout "2006" is the year placeholder, so this renders the current
# year; assert it is a sane year rather than pinning one.
test "now-layout" 1 [gt [now "2006"] 2025]

# --- user type declarations don't self-destruct ---
type mytyped any list
func mytyped {x | length x}
test "typed-func-works" 2 [mytyped {a b}]
type another any symbol symbol
func another {a b | + a b}
test "second-type-decl-works" 3 [another 1 2]

# --- comments ---
test "inline-comment" 3 [+ 1 2 /* inline */]
# a full-line comment between statements
test "after-line-comment" 1 [id 1]

puts semantics-suite-complete
