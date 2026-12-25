# debug "on"

# increment a list

puts "Starting demo"

puts [join [ map {x| + x 1} {0 1 2 3 } ] " "]

func hello { name |
	puts "Hello" name
}

hello "user"
puts [join {1 2 3 4} " "]
