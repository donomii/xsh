func concat {a b |
	fold {acc x | cons x acc} b [reverse a]
}

func quicksort {values |
	if [lt [length values] 2] {
		return values
	} else {
		with {pivot rest} = { [lindex values 0] [lrange values 1 end] } {
			with {smaller bigger} = { [filter {x | lt x pivot} rest] [filter {x | not [lt x pivot]} rest] } {
				concat [quicksort smaller] [cons pivot [quicksort bigger]]
			}
		}
	}
}

func print_sort {values |
	puts [join [list "input  = [" [join values ", "] "]"] ""]
	puts [join [list "sorted = [" [join [quicksort values] ", "] "]"] ""]
}

print_sort {5 1 4 2 8}
print_sort {10 -2 5 0 -1 7}
print_sort {64 25 12 22 11}
print_sort {3 1 4 1 5 9 2 6 5 3 5 8 9 7 9 3 2 3 8 4}
