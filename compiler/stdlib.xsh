/*bits of srfi 1*/

func sayHello { name |
	puts "Hello " name
}

/*The classic lisp map*/

func map  { f alist|
	if [eq [length alist] 0] {
			return {}
        } else {
		if [eq [length alist] 1] {
			return [list [f [lindex alist 0]]]
	        } else {
			cons [f [lindex alist 0]] [map f [lrange alist 1 end]]
		}
	}
}



/* aka reduce, turns a list into a single value */
func fold { f accum alist |
	if [eq [length alist] 0] {
		return accum
        } else {
		if [eq [length alist] 1] {
			f accum [lindex alist 0]
		} else {
			fold f [f accum [lindex alist 0]] [lrange alist 1 end]
		}
	}
}

/* Reverse a list */
func reverse {alist |
       fold {a b| seq [cons b a]} {} alist
}

/* Keep the elements for which the predicate returns true (1). Pairs with
   `files`/`glob` for file selection: [filter {f| …} [files "."]]. */
func filter {pred alist |
	reverse [fold {acc x| if [pred x] { cons x acc } else { id acc }} {} alist]
}

/*Add some useful definitions for control codes */

func CR {| chr 13 }
func LF {| chr 10 }

func range_rec {start end step accum| if [gt start end] { return accum } else { range_rec [+ start step] end step [cons start accum] } }

/*Generate a list */
func range {start end step| reverse [range_rec start end step {} ] }


/* You can make every boolean function using just nand */
func not {A| nand A A}
func and {A B|
    nand [nand A B] [nand A B]
}
func or {A B|
    nand [nand A A] [nand B B]
}
func nor{A B|
    nand [not A] [not B]
}

func xor {A B|
    nand [nand A [nand A B]] [nand B [nand A B]]
}

/* A bare symbol in body position is a call, so the boolean constants
   need id to return their value (1/0) instead of running it as a
   command. */
func true {| id 1}

func false {| id 0}

func test {description expected actual |
    if [eq expected actual] {
        puts description ": OK"
    } else {
        puts description ": FAILED"
        puts "expected: "expected
        puts "actual:" actual
    }
}

type lines string list
func lines {x| split x [LF]}

func joinArgs {separator pieces ... | join pieces separator}

/* Default prompt: the current directory, then ` » ` — but if the last
   command failed, its exit code is shown first (e.g. ` ✗1 » `). The
   lambda runs each time a line is read, so last-exit-code is current.
   Override in ~/.xshrc with another `prompt { | … }` call. */
prompt { |
	if [eq [last-exit-code] 0] {
		join [list [cwd] " » "] ""
	} else {
		join [list [cwd] " ✗" [last-exit-code] " » "] ""
	}
}

/*done */
