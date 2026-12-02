func min2 {a b |
	if [lt a b] { return a } else { return b }
}

func spiral_value {n r c |
	with {k} = { [min2 [min2 r c] [min2 [- [- n 1] r] [- [- n 1] c]]] } {
		with {m} = { [- n [* 2 k]] } {
			with {start} = { [- [* n n] [* m m]] } {
				if [eq r k] {
					+ start [- c k]
				} else {
					if [eq c [- [- n 1] k]] {
						+ [+ start [- m 1]] [- r k]
					} else {
						if [eq r [- [- n 1] k]] {
							+ [+ start [* 2 [- m 1]]] [- [- [- n 1] k] c]
						} else {
							+ [+ start [* 3 [- m 1]]] [- [- [- n 1] k] r]
						}
					}
				}
			}
		}
	}
}

func pad3 {v |
	if [lt v 10] {
		join [list "  " v] ""
	} else {
		if [lt v 100] {
			join [list " " v] ""
		} else {
			join [list "" v] ""
		}
	}
}

func build_row {n r c acc |
	if [eq c n] {
		join [reverse acc] ""
	} else {
		build_row n r [+ c 1] [cons [pad3 [spiral_value n r c]] acc]
	}
}

func print_spiral {n |
	puts [join [list "spiral matrix " n " x " n] ""]
	foreach r [range 0 [- n 1] 1] {
		puts [build_row n r 0 {}]
	}
	puts ""
}

print_spiral 3
print_spiral 5
print_spiral 6
