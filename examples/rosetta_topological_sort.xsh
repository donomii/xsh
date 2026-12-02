func build_indegree {edges idx indeg |
	if [eq idx [length edges]] {
		return indeg
	} else {
		with {to} = { [lindex [lindex edges idx] 1] } {
			build_indegree edges [+ idx 1] [lset indeg to [+ [lindex indeg to] 1]]
		}
	}
}

func find_ready {i n used indeg |
	if [eq i n] {
		return -1
	} else {
		if [eq [lindex used i] 0] {
			if [eq [lindex indeg i] 0] {
				return i
			} else {
				find_ready [+ i 1] n used indeg
			}
		} else {
			find_ready [+ i 1] n used indeg
		}
	}
}

func dec_neighbors {edges idx src indeg |
	if [eq idx [length edges]] {
		return indeg
	} else {
		with {e} = { [lindex edges idx] } {
			if [eq [lindex e 0] src] {
				with {dst} = { [lindex e 1] } {
					dec_neighbors edges [+ idx 1] src [lset indeg dst [- [lindex indeg dst] 1]]
				}
			} else {
				dec_neighbors edges [+ idx 1] src indeg
			}
		}
	}
}

func topo_loop {nodes edges used indeg out |
	if [eq [length out] [length nodes]] {
		reverse out
	} else {
		with {nxt} = { [find_ready 0 [length nodes] used indeg] } {
			topo_loop nodes edges [lset used nxt 1] [dec_neighbors edges 0 nxt indeg] [cons [lindex nodes nxt] out]
		}
	}
}

with {nodes edges indeg0 used0} = { {"des_system_lib" "std" "collections" "compiler" "app"} {{0 1} {1 2} {2 3} {3 4}} {0 0 0 0 0} {0 0 0 0 0} } {
	with {indeg} = { [build_indegree edges 0 indeg0] } {
		with {order} = { [topo_loop nodes edges used0 indeg {}] } {
			puts [join [list "topological order = " [join order " -> "]] ""]
		}
	}
}
