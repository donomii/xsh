func in_chars {ch chars i |
	if [eq i [length chars]] {
		return 0
	} else {
		if [eq [lindex chars i] ch] {
			return 1
		} else {
			in_chars ch chars [+ i 1]
		}
	}
}

func soundex_code {c |
	if [in_chars c {"b" "f" "p" "v" "B" "F" "P" "V"} 0] {
		return 1
	} else {
		if [in_chars c {"c" "g" "j" "k" "q" "s" "x" "z" "C" "G" "J" "K" "Q" "S" "X" "Z"} 0] {
			return 2
		} else {
			if [in_chars c {"d" "t" "D" "T"} 0] {
				return 3
			} else {
				if [in_chars c {"l" "L"} 0] {
					return 4
				} else {
					if [in_chars c {"m" "n" "M" "N"} 0] {
						return 5
					} else {
						if [in_chars c {"r" "R"} 0] {
							return 6
						} else {
							if [in_chars c {"a" "e" "i" "o" "u" "A" "E" "I" "O" "U"} 0] {
								return -1
							} else {
								return 0
							}
						}
					}
				}
			}
		}
	}
}

func pad_zeros {out |
	if [lt [length out] 4] {
		pad_zeros [cons "0" out]
	} else {
		join [reverse out] ""
	}
}

func soundex_loop {chars idx prev out |
	if [eq [length out] 4] {
		join [reverse out] ""
	} else {
		if [eq idx [length chars]] {
			pad_zeros out
		} else {
			with {code} = { [soundex_code [lindex chars idx]] } {
				if [eq code prev] {
					soundex_loop chars [+ idx 1] prev out
				} else {
					if [eq code -1] {
						soundex_loop chars [+ idx 1] 0 out
					} else {
						if [gt code 0] {
							soundex_loop chars [+ idx 1] code [cons code out]
						} else {
							soundex_loop chars [+ idx 1] prev out
						}
					}
				}
			}
		}
	}
}

func soundex {name |
	with {chars} = { [split name ""] } {
		soundex_loop chars 1 [soundex_code [lindex chars 0]] [list [lindex chars 0]]
	}
}

puts "Soundex codes:"
foreach name {"Soundex" "Robert" "Rupert" "Ashcraft" "Tymczak" "Pfister" "Honeyman"} {
	puts [join [list "  " name " -> " [soundex name]] ""]
}
