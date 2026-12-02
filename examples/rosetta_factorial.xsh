func factorial_recursive {n |
	if [lt n 1] {
		return 1
	} else {
		* n [factorial_recursive [- n 1]]
	}
}

func factorial_tail {n acc |
	if [lt n 1] {
		return acc
	} else {
		factorial_tail [- n 1] [* acc n]
	}
}

func factorial_iterative {n |
	factorial_tail n 1
}

foreach i [range 1 9 1] {
	puts [factorial_recursive i]
}
foreach i [range 1 9 1] {
	puts [factorial_iterative i]
}
