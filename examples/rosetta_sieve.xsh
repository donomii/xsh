func mod {a b |
	- a [* [/ a b] b]
}

func sieve_step {candidates acc |
	if [empty? candidates] {
		reverse acc
	} else {
		with {p rest} = { [lindex candidates 0] [lrange candidates 1 end] } {
			sieve_step [filter {x | not [eq [mod x p] 0]} rest] [cons p acc]
		}
	}
}

with {primes} = { [sieve_step [range 2 100 1] {}] } {
	puts [join [list "[" [join primes ", "] "]"] ""]
}
