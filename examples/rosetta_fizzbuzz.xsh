func mod {a b |
	- a [* [/ a b] b]
}

foreach i [range 1 100 1] {
	if [eq [mod i 15] 0] {
		puts "FizzBuzz"
	} else {
		if [eq [mod i 3] 0] {
			puts "Fizz"
		} else {
			if [eq [mod i 5] 0] {
				puts "Buzz"
			} else {
				puts i
			}
		}
	}
}
