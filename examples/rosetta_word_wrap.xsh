func str_len {s |
	if [eq s ""] {
		return 0
	} else {
		length [split s ""]
	}
}

func wrap_step {words idx width current lines |
	if [eq idx [length words]] {
		if [eq current ""] {
			reverse lines
		} else {
			reverse [cons current lines]
		}
	} else {
		with {w} = { [lindex words idx] } {
			if [eq current ""] {
				wrap_step words [+ idx 1] width w lines
			} else {
				if [gt [+ [+ [str_len current] 1] [str_len w]] width] {
					wrap_step words [+ idx 1] width w [cons current lines]
				} else {
					wrap_step words [+ idx 1] width [join [list current " " w] ""] lines
				}
			}
		}
	}
}

func print_wrapped {text width |
	foreach line [wrap_step [split text " "] 0 width "" {}] {
		puts line
	}
}

with {text} = { "the quick brown fox jumped over the lazy dog" } {
	puts "Word wrap at 15 chars:"
	print_wrapped text 15
	puts "  ---"
	puts "Word wrap at 25 chars:"
	print_wrapped text 25
}
