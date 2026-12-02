/*bits of srfi 1*/

func sayHello { name |
	puts "Hello " name
}

/*The classic lisp map*/

func map  { f alist|
	if [eq [length alist] 0] {
			return {}
        } else {
		if [eq [length alist] 1] {
			return [list [f [lindex alist 0]]]
	        } else {
			cons [f [lindex alist 0]] [map f [lrange alist 1 end]]
		}
	}
}



/* aka reduce, turns a list into a single value */
func fold { f accum alist |
	if [eq [length alist] 0] {
		return accum
        } else {
		if [eq [length alist] 1] {
			f accum [lindex alist 0]
		} else {
			fold f [f accum [lindex alist 0]] [lrange alist 1 end]
		}
	}
}

/* Reverse a list */
func reverse {alist |
       fold {a b| seq [cons b a]} {} alist
}

/* Keep the elements for which the predicate returns true (1). Pairs with
   `files`/`glob` for file selection: [filter {f| …} [files "."]]. */
func filter {pred alist |
	reverse [fold {acc x| if [pred x] { cons x acc } else { id acc }} {} alist]
}

/*Add some useful definitions for control codes */

func CR {| chr 13 }
func LF {| chr 10 }

func range_rec {start end step accum| if [gt start end] { return accum } else { range_rec [+ start step] end step [cons start accum] } }

/*Generate a list */
func range {start end step| reverse [range_rec start end step {} ] }


/* You can make every boolean function using just nand */
func not {A| nand A A}
func and {A B|
    nand [nand A B] [nand A B]
}
func or {A B|
    nand [nand A A] [nand B B]
}
func nor{A B|
    nand [not A] [not B]
}

func xor {A B|
    nand [nand A [nand A B]] [nand B [nand A B]]
}

/* A bare symbol in body position is a call, so the boolean constants
   need id to return their value (1/0) instead of running it as a
   command. */
func true {| id 1}

func false {| id 0}

func test {description expected actual |
    if [eq expected actual] {
        puts description ": OK"
    } else {
        puts description ": FAILED"
        puts "expected: "expected
        puts "actual:" actual
    }
}

type lines string list
func lines {x| split x [LF]}

func joinArgs {separator pieces ... | join pieces separator}

/* Print the message to stderr and stop with exit code 1. */
func error {message |
	seq [writefile "/dev/stderr" [join [list message [LF]] ""]] [exit 1]
}

/* Append two lists. */
func list_concat {a b | reverse [fold {acc x | cons x acc} [reverse a] b] }

/* ---------------------------------------------------------------------
   Dicts: a list {dict k1 v1 k2 v2 ...}, keys in insertion order.
   dict-set and dict-del return a new dict.
   --------------------------------------------------------------------- */

func dict? {d |
	if [eq [typeof d] "list"] {
		if [empty? d] { id 0 } else { and [eq [lindex d 0] "dict"] [eq [- [length d] [* 2 [/ [length d] 2]]] 1] }
	} else {
		id 0
	}
}

func dict_check {d op | if [dict? d] { id 1 } else { error [join [list op ": expected a dict, got " [typeof d]] ""] } }

func dict_key_check {k op | if [eq [typeof k] "list"] { error [join [list op ": key must be a string, got list"] ""] } else { id 1 } }

/* Index of key k in d, or -1. */
func dict_index {d k i | if [gt i [- [length d] 1]] { id -1 } else { if [eq [lindex d i] k] { return i } else { dict_index d k [+ i 2] } } }

func dict_from {d xs i |
	if [eq i [length xs]] {
		return d
	} else {
		if [eq [+ i 1] [length xs]] {
			error "dict-from: expected key value pairs, got an odd number of items"
		} else {
			if [gt [dict_index d [lindex xs i] 1] -1] {
				error [join [list "dict-from: key \"" [lindex xs i] "\" given twice"] ""]
			} else {
				dict_from [dict-set d [lindex xs i] [lindex xs [+ i 1]]] xs [+ i 2]
			}
		}
	}
}

/* A dict from a flat key value list: [dict-from {a 1 b 2}]; [dict-from {}] is empty. */
func dict-from {pairs | dict_from {dict} pairs 0 }

/* Index of key k in dict d, or -1, after checking d and k. */
func dict_find {d k op |
	with {c1 c2} = {[dict_check d op] [dict_key_check k op]} { dict_index d k 1 }
}

func dict-get {d k |
	with {i} = {[dict_find d k "dict-get"]} {
		if [gt i -1] { lindex d [+ i 1] } else { error [join [list "dict-get: key \"" k "\" not found"] ""] }
	}
}

func dict-get-or {d k default |
	with {i} = {[dict_find d k "dict-get-or"]} {
		if [gt i -1] { lindex d [+ i 1] } else { return default }
	}
}

func dict-set {d k v |
	with {i} = {[dict_find d k "dict-set"]} {
		if [gt i -1] { lset d [+ i 1] v } else { reverse [cons v [cons k [reverse d]]] }
	}
}

func dict-del {d k |
	with {i} = {[dict_find d k "dict-del"]} {
		if [gt i -1] { list_concat [lrange d 0 i] [lrange d [+ i 2] end] } else { return d }
	}
}

func dict-has? {d k | gt [dict_find d k "dict-has?"] -1 }

func dict-size {d | with {c} = {[dict_check d "dict-size"]} { / [- [length d] 1] 2 } }

func dict_every {d i acc | if [gt i [- [length d] 1]] { reverse acc } else { dict_every d [+ i 2] [cons [lindex d i] acc] } }

func dict-keys {d | with {c} = {[dict_check d "dict-keys"]} { dict_every d 1 {} } }

func dict-values {d | with {c} = {[dict_check d "dict-values"]} { dict_every d 2 {} } }

func dict_pairs_loop {d i acc | if [gt i [- [length d] 1]] { reverse acc } else { dict_pairs_loop d [+ i 2] [cons [list [lindex d i] [lindex d [+ i 1]]] acc] } }

func dict-pairs {d | with {c} = {[dict_check d "dict-pairs"]} { dict_pairs_loop d 1 {} } }

/* ---------------------------------------------------------------------
   Strings. Indexes are bytes, like substr.
   --------------------------------------------------------------------- */

/* Byte length of s (length counts characters). */
func string_bytes_search {s lo hi |
	if [eq lo hi] {
		return lo
	} else {
		with {mid} = {[/ [+ lo [+ hi 1]] 2]} {
			if [eq [substr s [- mid 1] 1] ""] { string_bytes_search s lo [- mid 1] } else { string_bytes_search s mid hi }
		}
	}
}
func string-bytes {s | string_bytes_search s 0 [* [length s] 4] }

/* Byte index of the first sub in s at or after byte start, or -1. */
func string-find-from {s sub start |
	with {n} = {[string-bytes s]} {
		if [gt start n] {
			id -1
		} else {
			if [empty? sub] {
				return start
			} else {
				with {pieces} = {[split [substr s start n] sub]} {
					if [eq [length pieces] 1] { id -1 } else { + start [string-bytes [lindex pieces 0]] }
				}
			}
		}
	}
}

/* Byte index of the first sub in s, or -1. */
func string-find {s sub | string-find-from s sub 0 }

/* s with every non-overlapping old replaced by new, left to right. */
func string-replace {s old new |
	if [empty? old] {
		error "string-replace: the text to replace must not be empty"
	} else {
		join [split s old] new
	}
}

/* ---------------------------------------------------------------------
   JSON. Objects are dicts, arrays are lists, numbers stay as their text,
   true and false are 1 and 0, null is the word null. On encoding, text
   that is a JSON number literal is written as a number, and void or the
   word null is written as null.
   --------------------------------------------------------------------- */

func json_is_digit {c | if [eq c ""] { id 0 } else { and [gt [ord c] 47] [lt [ord c] 58] } }
func json_digits_end {s i | if [json_is_digit [substr s i 1]] { json_digits_end s [+ i 1] } else { return i } }

/* Byte index just past a JSON number starting at i, or -1. */
func json_number_end {s i |
	with {i0} = {[if [eq [substr s i 1] "-"] { + i 1 } else { return i }]} {
		with {i1} = {[if [eq [substr s i0 1] "0"] { + i0 1 } else { if [json_is_digit [substr s i0 1]] { json_digits_end s i0 } else { id -1 } }]} {
			if [lt i1 0] {
				id -1
			} else {
				with {i2} = {[if [eq [substr s i1 1] "."] { with {e} = {[json_digits_end s [+ i1 1]]} { if [eq e [+ i1 1]] { id -1 } else { return e } } } else { return i1 }]} {
					if [lt i2 0] {
						id -1
					} else {
						with {ec} = {[substr s i2 1]} {
							if [or [eq ec "e"] [eq ec "E"]] {
								with {j} = {[if [or [eq [substr s [+ i2 1] 1] "+"] [eq [substr s [+ i2 1] 1] "-"]] { + i2 2 } else { + i2 1 }]} {
									with {e} = {[json_digits_end s j]} { if [eq e j] { id -1 } else { return e } }
								}
							} else {
								return i2
							}
						}
					}
				}
			}
		}
	}
}

func json_is_number {s | if [empty? s] { id 0 } else { eq [json_number_end s 0] [string-bytes s] } }

func json_hex2 {c | join [list [substr "0123456789abcdef" [/ c 16] 1] [substr "0123456789abcdef" [- c [* 16 [/ c 16]]] 1]] "" }

func json_escape_controls {s c |
	if [gt c 31] {
		return s
	} else {
		json_escape_controls [string-replace s [chr c] [join [list "\\u00" [json_hex2 c]] ""]] [+ c 1]
	}
}

func json_quote {s |
	with {a} = {[string-replace [string-replace s "\\" "\\\\"] "\"" "\\\""]} {
		with {b} = {[string-replace [string-replace [string-replace a [chr 10] "\\n"] [chr 13] "\\r"] [chr 9] "\\t"]} {
			with {c} = {[string-replace [string-replace b [chr 8] "\\b"] [chr 12] "\\f"]} {
				join [list "\"" [json_escape_controls c 1] "\""] ""
			}
		}
	}
}

func json-encode {v |
	with {t} = {[typeof v]} {
		if [dict? v] {
			join [list "{" [join [map {p | join [list [json_quote [lindex p 0]] ":" [json-encode [lindex p 1]]] ""} [dict-pairs v]] ","] "}"] ""
		} else {
			if [eq t "list"] {
				join [list "[" [join [map {x | json-encode x} v] ","] "]"] ""
			} else {
				if [or [eq t "void"] [eq v "null"]] {
					return "null"
				} else {
					if [eq t "lambda"] {
						error "json-encode: a lambda cannot be encoded"
					} else {
						if [json_is_number v] { return v } else { json_quote v }
					}
				}
			}
		}
	}
}

func json_fail {what pos | error [join [list "json-decode: " what " at byte " pos] ""] }

func json_ws {s i |
	with {c} = {[substr s i 1]} {
		if [or [or [eq c " "] [eq c [chr 9]]] [or [eq c [chr 10]] [eq c [chr 13]]]] { json_ws s [+ i 1] } else { return i }
	}
}

func json_hex_digit {c pos |
	with {k} = {[string-find "0123456789abcdefABCDEF" c]} {
		if [or [lt k 0] [eq c ""]] { json_fail "bad \\u escape" pos } else { if [gt k 15] { - k 6 } else { return k } }
	}
}

func json_hex4 {s i |
	+ [* 4096 [json_hex_digit [substr s i 1] i]] [+ [* 256 [json_hex_digit [substr s [+ i 1] 1] i]] [+ [* 16 [json_hex_digit [substr s [+ i 2] 1] i]] [json_hex_digit [substr s [+ i 3] 1] i]]]
}

/* Decodes the escape at i (just after the backslash); returns {text next-index}. */
func json_escape {s i |
	with {e} = {[substr s i 1]} {
		if [eq e "u"] {
			with {cp} = {[json_hex4 s [+ i 1]]} {
				if [and [gt cp 55295] [lt cp 56320]] {
					if [eq [substr s [+ i 5] 2] "\\u"] {
						with {lo} = {[json_hex4 s [+ i 7]]} {
							if [and [gt lo 56319] [lt lo 57344]] {
								list [chr [+ 65536 [+ [* 1024 [- cp 55296]] [- lo 56320]]]] [+ i 11]
							} else {
								json_fail "unpaired surrogate" [+ i 7]
							}
						}
					} else {
						json_fail "unpaired surrogate" [+ i 5]
					}
				} else {
					if [and [gt cp 56319] [lt cp 57344]] { json_fail "unpaired surrogate" [+ i 1] } else { list [chr cp] [+ i 5] }
				}
			}
		} else {
			with {k} = {[string-find "\"\\/bfnrt" e]} {
				if [or [lt k 0] [eq e ""]] {
					json_fail "bad escape" i
				} else {
					list [lindex [list "\"" "\\" "/" [chr 8] [chr 12] [chr 10] [chr 13] [chr 9]] k] [+ i 1]
				}
			}
		}
	}
}

/* Reads string content from i (after the opening quote); returns {text next-index}. */
func json_string_body {s i acc |
	with {q b} = {[string-find-from s "\"" i] [string-find-from s "\\" i]} {
		if [lt q 0] {
			json_fail "unterminated string" [string-bytes s]
		} else {
			if [or [lt b 0] [lt q b]] {
				list [join [reverse [cons [substr s i [- q i]] acc]] ""] [+ q 1]
			} else {
				with {r} = {[json_escape s [+ b 1]]} {
					json_string_body s [lindex r 1] [cons [lindex r 0] [cons [substr s i [- b i]] acc]]
				}
			}
		}
	}
}

func json_array_items {s i acc |
	with {r} = {[json_value s i]} {
		with {j} = {[json_ws s [lindex r 1]]} {
			with {c} = {[substr s j 1]} {
				if [eq c ","] {
					json_array_items s [+ j 1] [cons [lindex r 0] acc]
				} else {
					if [eq c "]"] { list [reverse [cons [lindex r 0] acc]] [+ j 1] } else { json_fail "expected ',' or ']'" j }
				}
			}
		}
	}
}

func json_object_items {s i d |
	with {k} = {[json_ws s i]} {
		if [eq [substr s k 1] "\""] {
			with {kr} = {[json_string_body s [+ k 1] {}]} {
				with {c} = {[json_ws s [lindex kr 1]]} {
					if [eq [substr s c 1] ":"] {
						with {vr} = {[json_value s [+ c 1]]} {
							with {j} = {[json_ws s [lindex vr 1]]} {
								with {d2 sep} = {[dict-set d [lindex kr 0] [lindex vr 0]] [substr s j 1]} {
									if [eq sep ","] {
										json_object_items s [+ j 1] d2
									} else {
										if [eq sep "}"] { list d2 [+ j 1] } else { json_fail "expected ',' or '}'" j }
									}
								}
							}
						}
					} else {
						json_fail "expected ':'" c
					}
				}
			}
		} else {
			json_fail "expected a string key" k
		}
	}
}

/* Decodes the value at i; returns {value next-index}. */
func json_value {s i |
	with {p} = {[json_ws s i]} {
		with {c} = {[substr s p 1]} {
			if [eq c ""] { json_fail "unexpected end of input" p } else {
			if [eq c "{"] {
				with {q} = {[json_ws s [+ p 1]]} {
					if [eq [substr s q 1] "}"] { list [dict-from {}] [+ q 1] } else { json_object_items s q [dict-from {}] }
				}
			} else {
			if [eq c "["] {
				with {q} = {[json_ws s [+ p 1]]} {
					if [eq [substr s q 1] "]"] { list {} [+ q 1] } else { json_array_items s q {} }
				}
			} else {
			if [eq c "\""] { json_string_body s [+ p 1] {} } else {
			if [eq [substr s p 4] "true"] { list 1 [+ p 4] } else {
			if [eq [substr s p 5] "false"] { list 0 [+ p 5] } else {
			if [eq [substr s p 4] "null"] { list "null" [+ p 4] } else {
			if [or [eq c "-"] [json_is_digit c]] {
				with {e} = {[json_number_end s p]} {
					if [lt e 0] { json_fail "bad number" p } else { list [substr s p [- e p]] e }
				}
			} else {
				json_fail "unexpected character" p
			}}}}}}}}
		}
	}
}

func json-decode {s |
	with {r} = {[json_value s 0]} {
		with {e} = {[json_ws s [lindex r 1]]} {
			if [eq e [string-bytes s]] { lindex r 0 } else { json_fail "unexpected text after the value" e }
		}
	}
}

/* Default prompt: the current directory, then ` » ` — but if the last
   command failed, its exit code is shown first (e.g. ` ✗1 » `). The
   lambda runs each time a line is read, so last-exit-code is current.
   Override in ~/.xshrc with another `prompt { | … }` call. */
prompt { |
	if [eq [last-exit-code] 0] {
		join [list [cwd] " » "] ""
	} else {
		join [list [cwd] " ✗" [last-exit-code] " » "] ""
	}
}

/*done */
