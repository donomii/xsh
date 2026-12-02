# debug "on"

# increment a list

puts "Starting demo"

puts [ map {x| + x 1} {0 1 2 3 } ]

func hello { name |
	puts "Hello" name
}

hello "user"
puts {1 2 3 4}
