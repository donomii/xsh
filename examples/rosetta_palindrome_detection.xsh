func is_palindrome {s |
	eq s [join [reverse [split s ""]] ""]
}

foreach t [list "" "a" "ada" "adad" "ingirumimusnocteetconsumimurigni" "人人為我,我為人人" "Я иду с мечем, судия" "아들딸들아" "The quick brown fox"] {
	if [is_palindrome t] {
		puts [join [list "'" t "': true"] ""]
	} else {
		puts [join [list "'" t "': false"] ""]
	}
}
