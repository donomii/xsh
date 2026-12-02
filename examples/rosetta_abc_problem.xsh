func block_has {blk ch |
	with {cs} = { [split blk ""] } {
		if [eq [lindex cs 0] ch] {
			return 1
		} else {
			if [eq [lindex cs 1] ch] {
				return 1
			} else {
				return 0
			}
		}
	}
}

func try_blocks {chars pos used blocks i |
	if [eq i [length blocks]] {
		return 0
	} else {
		if [eq [lindex used i] 0] {
			if [block_has [lindex blocks i] [lindex chars pos]] {
				if [can_make chars [+ pos 1] [lset used i 1] blocks] {
					return 1
				} else {
					try_blocks chars pos used blocks [+ i 1]
				}
			} else {
				try_blocks chars pos used blocks [+ i 1]
			}
		} else {
			try_blocks chars pos used blocks [+ i 1]
		}
	}
}

func can_make {chars pos used blocks |
	if [eq pos [length chars]] {
		return 1
	} else {
		try_blocks chars pos used blocks 0
	}
}

func can_make_word {word blocks |
	if [eq word ""] {
		return 1
	} else {
		can_make [split word ""] 0 {0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0} blocks
	}
}

with {blocks words} = { {"BO" "XK" "DQ" "CP" "NA" "GT" "RE" "TG" "QD" "FS" "JW" "HU" "VI" "AN" "OB" "ER" "FS" "LY" "PC" "ZM"} {"" "A" "BARK" "BOOK" "TREAT" "COMMON" "SQUAD" "CONFUSE"} } {
	foreach w words {
		if [can_make_word w blocks] {
			puts [join [list w " -> true"] ""]
		} else {
			puts [join [list w " -> false"] ""]
		}
	}
}
