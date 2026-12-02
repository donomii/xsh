func fib_acc {a b limit acc |
	if [gt a limit] {
		reverse acc
	} else {
		fib_acc b [+ a b] limit [cons a acc]
	}
}

with {seq_vals} = { [fib_acc 0 1 144 {}] } {
	puts [join [list "Fibonacci values through 144 = [" [join seq_vals ", "] "]"] ""]
}
