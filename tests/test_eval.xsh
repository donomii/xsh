# eval / code-as-data tests. The core invariant: whether a tree
# evaluates must not depend on how it was reached. A substituted
# argument carries a scope barrier (re-substitution protection); that
# flag must not also suppress evaluation when the program explicitly
# asks for it with `eval`.

# --- eval of a directly-written tree ---
test "eval-direct" 3 [eval {+ 1 2}]

# --- eval of a substituted argument (the F1.4 bug: returned unevaluated) ---
func runit {c | eval c}
test "eval-substituted-arg" 3 [runit {+ 1 2}]

# --- same tree via lindex (strips the barrier by accident; must agree) ---
func runfirst {c | eval [lindex c 0]}
test "eval-via-lindex" 3 [runfirst {{+ 1 2}}]

# --- eval of a constructed tree (metaprogramming) ---
test "eval-cons-built" 3 [eval [cons + {1 2}]]

# --- eval where the tree contains values from an OUTER substitution.
#     The internal barrier on 42 must survive (hygiene) while the tree
#     itself still evaluates. ---
func gwrap {v | runit {id v}}
test "eval-inner-barrier-atom" 42 [gwrap 42]
func hwrap {v | runit {length v}}
test "eval-inner-barrier-list" 3 [hwrap {a b c}]

# --- nested eval through the substitution path ---
test "eval-nested" 5 [runit {eval {+ 2 3}}]

# --- eval of a multi-expression tree via seq ---
test "eval-seq" 2 [eval {seq [id 1] [id 2]}]

# --- eval result feeding another call ---
test "eval-composes" 6 [+ 3 [runit {+ 1 2}]]

# --- a lambda evaluated as data stays applicable after eval returns it ---
func lam-maker {| id {y | * y 3}}
test "eval-lambda-value" 9 [[lam-maker] 3]

puts eval-suite-complete
