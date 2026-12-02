func concat2 {a b |
	if [empty? a] {
		return b
	} else {
		cons [lindex a 0] [concat2 [lrange a 1 end] b]
	}
}

func preorder {tree |
	if [empty? tree] {
		return {}
	} else {
		concat2 [list [lindex tree 0]] [concat2 [preorder [lindex tree 1]] [preorder [lindex tree 2]]]
	}
}

func inorder {tree |
	if [empty? tree] {
		return {}
	} else {
		concat2 [inorder [lindex tree 1]] [concat2 [list [lindex tree 0]] [inorder [lindex tree 2]]]
	}
}

func postorder {tree |
	if [empty? tree] {
		return {}
	} else {
		concat2 [postorder [lindex tree 1]] [concat2 [postorder [lindex tree 2]] [list [lindex tree 0]]]
	}
}

func fmt_list {xs |
	join [list "[" [join xs ", "] "]"] ""
}

with {tree} = { {3 {1 {} {4 {} {}}} {6 {7 {} {}} {}}} } {
	puts [join [list "preorder  = " [fmt_list [preorder tree]]] ""]
	puts [join [list "inorder   = " [fmt_list [inorder tree]]] ""]
	puts [join [list "postorder = " [fmt_list [postorder tree]]] ""]
}
