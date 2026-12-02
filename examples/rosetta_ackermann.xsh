func ack {m n |
	if [eq m 0] {
		+ n 1
	} else {
		if [eq n 0] {
			ack [- m 1] 1
		} else {
			ack [- m 1] [ack m [- n 1]]
		}
	}
}

foreach pair {{0 0} {1 2} {2 2} {3 4}} {
	with {m n} = { [lindex pair 0] [lindex pair 1] } {
		puts [join [list "A(" m ", " n ") = " [ack m n]] ""]
	}
}
