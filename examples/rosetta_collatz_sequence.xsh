func mod {a b |
	- a [* [/ a b] b]
}

func collatz_acc {n acc |
	if [eq n 1] {
		reverse [cons 1 acc]
	} else {
		if [eq [mod n 2] 0] {
			collatz_acc [/ n 2] [cons n acc]
		} else {
			collatz_acc [+ [* 3 n] 1] [cons n acc]
		}
	}
}

with {seq_vals} = { [collatz_acc 27 {}] } {
	puts [join [list "Collatz sequence from 27 (length=" [length seq_vals] "):"] ""]
	puts [join [list "[" [join seq_vals ", "] "]"] ""]
}
