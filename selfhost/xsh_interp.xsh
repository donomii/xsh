# xsh_interp.xsh — Self-hosted XSH interpreter & interactive command shell written in XSH
# SPEC.md compliant: stdlib, XSH_SCRIPT_DIR, ~/.xshrc, custom prompt, try/catch error survival,
# REPL value printing, multi-line continuation, POSIX pipe, tilde expansion, isatty?,
# and raw-mode line editor with history, Ctrl-R search, Tab completion popup, and F1-F10 hotkeys.

# === Character & String Utilities ===

func is_space {c |
	if [eq c 32] { return 1 } else {
		if [eq c 9] { return 1 } else {
			if [eq c 13] { return 1 } else { return 0 }
		}
	}
}

func is_delim {c |
	if [is_space c] { return 1 } else {
		if [eq c 10] { return 1 } else {
			if [eq c 59] { return 1 } else {
				if [eq c 123] { return 1 } else {
					if [eq c 125] { return 1 } else {
						if [eq c 91] { return 1 } else {
							if [eq c 93] { return 1 } else {
								if [eq c 124] { return 1 } else {
									if [eq c 34] { return 1 } else {
										if [eq c 35] { return 1 } else { return 0 }
									}
								}
							}
						}
					}
				}
			}
		}
	}
}

func byte_len_loop {s i |
	if [eq [substr s i 1] ""] { return i } else { byte_len_loop s [+ i 1] }
}

func byte_len {s | byte_len_loop s 0 }

func starts_with {s pfx |
	with {pn} = { [byte_len pfx] } {
		if [eq pn 0] { return 1 } else {
			eq [substr s 0 pn] pfx
		}
	}
}

func contains_loop {s sub i sl nl |
	if [gt [+ i nl] sl] { return 0 } else {
		if [eq [substr s i nl] sub] { return 1 } else {
			contains_loop s sub [+ i 1] sl nl
		}
	}
}

func str_contains {s sub |
	with {nl} = { [byte_len sub] } {
		if [eq nl 0] { return 1 } else {
			contains_loop s sub 0 [byte_len s] nl
		}
	}
}

func expand_tilde {s |
	if [eq s "~"] {
		with {h} = { [getenv "HOME"] } {
			if [eq h ""] { return s } else { return h }
		}
	} else {
		if [starts_with s "~/"] {
			with {h} = { [getenv "HOME"] } {
				if [eq h ""] { return s } else {
					join [list h [substr s 1 [- [byte_len s] 1]]] ""
				}
			}
		} else { return s }
	}
}

# === Lexer ===

func skip_comment {src pos |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] { return pos } else {
			if [eq [ord ch] 10] { return pos } else {
				skip_comment src [+ pos 1]
			}
		}
	}
}

func skip_block_comment {src pos |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] { return pos } else {
			if [eq [ord ch] 42] {
				if [eq [ord [substr src [+ pos 1] 1]] 47] {
					return [+ pos 2]
				} else {
					skip_block_comment src [+ pos 1]
				}
			} else {
				skip_block_comment src [+ pos 1]
			}
		}
	}
}

func lex_string {src pos acc |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] {
			list [join [reverse acc] ""] pos
		} else {
			with {c} = { [ord ch] } {
				if [eq c 34] {
					list [join [reverse acc] ""] [+ pos 1]
				} else {
					if [eq c 92] {
						with {nch} = { [substr src [+ pos 1] 1] } {
							if [eq nch ""] {
								list [join [reverse acc] ""] [+ pos 1]
							} else {
								lex_string src [+ pos 2] [cons nch acc]
							}
						}
					} else {
						lex_string src [+ pos 1] [cons ch acc]
					}
				}
			}
		}
	}
}

func scan_sym_end {src pos |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] { return pos } else {
			if [is_delim [ord ch]] { return pos } else {
				scan_sym_end src [+ pos 1]
			}
		}
	}
}

func lex_loop {src pos acc |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] {
			reverse acc
		} else {
			with {c} = { [ord ch] } {
				if [is_space c] {
					lex_loop src [+ pos 1] acc
				} else {
					if [eq c 35] {
						lex_loop src [skip_comment src [+ pos 1]] acc
					} else {
						if [and [eq c 47] [eq [ord [substr src [+ pos 1] 1]] 42]] {
							lex_loop src [skip_block_comment src [+ pos 2]] acc
						} else {
							if [eq c 10] {
								lex_loop src [+ pos 1] [cons {"NL" ""} acc]
							} else {
								if [eq c 59] {
									lex_loop src [+ pos 1] [cons {"NL" ""} acc]
								} else {
									if [eq c 123] {
										lex_loop src [+ pos 1] [cons {"LBRACE" ""} acc]
									} else {
										if [eq c 125] {
											lex_loop src [+ pos 1] [cons {"RBRACE" ""} acc]
										} else {
											if [eq c 91] {
												lex_loop src [+ pos 1] [cons {"LBRACK" ""} acc]
											} else {
												if [eq c 93] {
													lex_loop src [+ pos 1] [cons {"RBRACK" ""} acc]
												} else {
													if [eq c 124] {
														lex_loop src [+ pos 1] [cons {"PIPE" ""} acc]
													} else {
														if [eq c 34] {
															with {sr} = { [lex_string src [+ pos 1] {}] } {
																lex_loop src [lindex sr 1] [cons [list "STR" [lindex sr 0]] acc]
															}
														} else {
															with {end} = { [scan_sym_end src pos] } {
																lex_loop src end [cons [list "SYM" [substr src pos [- end pos]]] acc]
															}
														}
													}
												}
											}
										}
									}
								}
							}
						}
					}
				}
			}
		}
	}
}

func lex {src | lex_loop src 0 {} }

# Multi-line balance checker for REPL continuation
func balance_loop {src pos bd kd instr |
	with {ch} = { [substr src pos 1] } {
		if [eq ch ""] {
			if [eq instr 1] { return 1 } else {
				if [gt bd 0] { return 1 } else {
					if [gt kd 0] { return 1 } else { return 0 }
				}
			}
		} else {
			with {c} = { [ord ch] } {
				if [eq instr 1] {
					if [eq c 92] {
						balance_loop src [+ pos 2] bd kd 1
					} else {
						if [eq c 34] {
							balance_loop src [+ pos 1] bd kd 0
						} else {
							balance_loop src [+ pos 1] bd kd 1
						}
					}
				} else {
					if [eq c 34] {
						balance_loop src [+ pos 1] bd kd 1
					} else {
						if [eq c 35] {
							balance_loop src [skip_comment src [+ pos 1]] bd kd 0
						} else {
							if [and [eq c 47] [eq [ord [substr src [+ pos 1] 1]] 42]] {
								balance_loop src [skip_block_comment src [+ pos 2]] bd kd 0
							} else {
								if [eq c 123] {
									balance_loop src [+ pos 1] [+ bd 1] kd 0
								} else {
									if [eq c 125] {
										balance_loop src [+ pos 1] [- bd 1] kd 0
									} else {
										if [eq c 91] {
											balance_loop src [+ pos 1] bd [+ kd 1] 0
										} else {
											if [eq c 93] {
												balance_loop src [+ pos 1] bd [- kd 1] 0
											} else {
												balance_loop src [+ pos 1] bd kd 0
											}
										}
									}
								}
							}
						}
					}
				}
			}
		}
	}
}

func is_unbalanced {src | balance_loop src 0 0 0 0 }

# === Parser ===

func skip_nls {toks pos n |
	if [eq pos n] { return pos } else {
		if [eq [lindex [lindex toks pos] 0] "NL"] {
			skip_nls toks [+ pos 1] n
		} else { return pos }
	}
}

func parse_expr {toks pos n |
	with {tk} = { [lindex toks pos] } {
		with {k v} = { [lindex tk 0] [lindex tk 1] } {
			if [eq k "STR"] {
				list [list "str" v] [+ pos 1]
			} else {
				if [eq k "SYM"] {
					list [list "sym" v] [+ pos 1]
				} else {
					if [eq k "PIPE"] {
						list {"pipe" ""} [+ pos 1]
					} else {
						if [eq k "LBRACE"] {
							with {br} = { [parse_stmts toks [+ pos 1] n "RBRACE" {}] } {
								list [list "block" [lindex br 0]] [lindex br 1]
							}
						} else {
							if [eq k "LBRACK"] {
								with {sr} = { [parse_sub_items toks [+ pos 1] n {}] } {
									list [list "sub" [lindex sr 0]] [lindex sr 1]
								}
							} else {
								list [list "sym" v] [+ pos 1]
							}
						}
					}
				}
			}
		}
	}
}

func parse_sub_items {toks pos n acc |
	if [eq pos n] {
		list [reverse acc] pos
	} else {
		with {k} = { [lindex [lindex toks pos] 0] } {
			if [eq k "RBRACK"] {
				list [reverse acc] [+ pos 1]
			} else {
				if [eq k "NL"] {
					parse_sub_items toks [+ pos 1] n acc
				} else {
					with {er} = { [parse_expr toks pos n] } {
						parse_sub_items toks [lindex er 1] n [cons [lindex er 0] acc]
					}
				}
			}
		}
	}
}

func parse_stmt_items {toks pos n end_tok acc |
	if [eq pos n] {
		list [reverse acc] pos
	} else {
		with {k} = { [lindex [lindex toks pos] 0] } {
			if [eq k "NL"] {
				list [reverse acc] [+ pos 1]
			} else {
				if [eq k end_tok] {
					list [reverse acc] pos
				} else {
					with {er} = { [parse_expr toks pos n] } {
						parse_stmt_items toks [lindex er 1] n end_tok [cons [lindex er 0] acc]
					}
				}
			}
		}
	}
}

func parse_stmts {toks pos n end_tok acc |
	with {p} = { [skip_nls toks pos n] } {
		if [eq p n] {
			list [reverse acc] p
		} else {
			if [eq [lindex [lindex toks p] 0] end_tok] {
				list [reverse acc] [+ p 1]
			} else {
				with {sr} = { [parse_stmt_items toks p n end_tok {}] } {
					with {items np} = { [lindex sr 0] [lindex sr 1] } {
						if [empty? items] {
							parse_stmts toks np n end_tok acc
						} else {
							parse_stmts toks np n end_tok [cons items acc]
						}
					}
				}
			}
		}
	}
}

# === AST & Environment Helpers ===

func find_pipe_idx {items i n |
	if [eq i n] { return -1 } else {
		if [eq [lindex [lindex items i] 0] "pipe"] { return i } else {
			find_pipe_idx items [+ i 1] n
		}
	}
}

func extract_sym_names {items i n acc |
	if [eq i n] {
		reverse acc
	} else {
		extract_sym_names items [+ i 1] n [cons [lindex [lindex items i] 1] acc]
	}
}

func split_lambda_block {stmts |
	if [empty? stmts] {
		list 0 {} {}
	} else {
		with {first rest} = { [lindex stmts 0] [lrange stmts 1 end] } {
			with {pi} = { [find_pipe_idx first 0 [length first]] } {
				if [eq pi -1] {
					list 0 {} stmts
				} else {
					with {pitems bfirst} = { [lrange first 0 pi] [lrange first [+ pi 1] end] } {
						with {params} = { [extract_sym_names pitems 0 [length pitems] {}] } {
							if [empty? bfirst] {
								list 1 params rest
							} else {
								list 1 params [cons bfirst rest]
							}
						}
					}
				}
			}
		}
	}
}

func push_all {xs i n acc |
	if [eq i n] { return acc } else {
		push_all xs [+ i 1] n [cons [lindex xs i] acc]
	}
}

func flatten_stmts_loop {stmts i n acc |
	if [eq i n] {
		reverse acc
	} else {
		with {st} = { [lindex stmts i] } {
			flatten_stmts_loop stmts [+ i 1] n [push_all st 0 [length st] acc]
		}
	}
}

func flatten_block {blk |
	flatten_stmts_loop [lindex blk 1] 0 [length [lindex blk 1]] {}
}

func env_get {env name i |
	if [eq i [length env]] {
		list 0 ""
	} else {
		with {e} = { [lindex env i] } {
			if [eq [lindex e 0] name] {
				list 1 [lindex e 1]
			} else {
				env_get env name [+ i 1]
			}
		}
	}
}

func bind_pairs {params vals i n env |
	if [eq i n] { return env } else {
		with {p} = { [lindex params i] } {
			if [lt [+ i 1] n] {
				if [eq [lindex params [+ i 1]] "..."] {
					cons [list p [lrange vals i end]] env
				} else {
					bind_pairs params vals [+ i 1] n [cons [list p [lindex vals i]] env]
				}
			} else {
				bind_pairs params vals [+ i 1] n [cons [list p [lindex vals i]] env]
			}
		}
	}
}

# === Evaluator ===

func eval_list_nodes {nodes i n env fenv acc |
	if [eq i n] {
		list [reverse acc] fenv
	} else {
		with {r} = { [eval_expr [lindex nodes i] env fenv] } {
			eval_list_nodes nodes [+ i 1] n env [lindex r 1] [cons [lindex r 0] acc]
		}
	}
}

func eval_expr {node env fenv |
	with {k v} = { [lindex node 0] [lindex node 1] } {
		if [eq k "str"] {
			list v fenv
		} else {
			if [eq k "sym"] {
				with {lu} = { [env_get env v 0] } {
					if [eq [lindex lu 0] 1] {
						list [lindex lu 1] fenv
					} else {
						if [gt [length v] 1] {
							if [eq [ord [substr v 0 1]] 36] {
								list [getenv [substr v 1 [- [length v] 1]]] fenv
							} else {
								list [expand_tilde v] fenv
							}
						} else {
							list [expand_tilde v] fenv
						}
					}
				}
			} else {
				if [eq k "block"] {
					with {lp} = { [split_lambda_block v] } {
						if [eq [lindex lp 0] 1] {
							list [make_closure [lindex lp 1] [lindex lp 2] env] fenv
						} else {
							with {elems} = { [flatten_block node] } {
								eval_list_nodes elems 0 [length elems] env fenv {}
							}
						}
					}
				} else {
					if [eq k "sub"] {
						eval_stmt v env fenv 1
					} else {
						list "" fenv
					}
				}
			}
		}
	}
}

func eval_stmts {stmts i n env fenv cap last_val |
	if [eq i n] {
		list last_val fenv
	} else {
		with {r} = { [eval_stmt [lindex stmts i] env fenv cap] } {
			eval_stmts stmts [+ i 1] n env [lindex r 1] cap [lindex r 0]
		}
	}
}

# An interpreted lambda is a compiled lambda holding its parameters, its body and copies of the variables around it.
func make_closure {params body env |
	return {args fenv | eval_stmts body 0 [length body] [bind_pairs params args 0 [length params] env] fenv 1 ""}
}

func is_closure {v | eq [typeof v] "lambda" }

func apply_closure {clos args fenv | clos args fenv }

func eval_foreach_loop {vname xs i n body env fenv cap last_val |
	if [eq i n] {
		list last_val fenv
	} else {
		with {r} = { [eval_stmts body 0 [length body] [cons [list vname [lindex xs i]] env] fenv cap ""] } {
			eval_foreach_loop vname xs [+ i 1] n body env [lindex r 1] cap [lindex r 0]
		}
	}
}

func eval_map_loop {fn xs i n fenv acc |
	if [eq i n] {
		list [reverse acc] fenv
	} else {
		with {r} = { [apply_val fn [list [lindex xs i]] fenv 1] } {
			eval_map_loop fn xs [+ i 1] n [lindex r 1] [cons [lindex r 0] acc]
		}
	}
}

func eval_filter_loop {fn xs i n fenv acc |
	if [eq i n] {
		list [reverse acc] fenv
	} else {
		with {el} = { [lindex xs i] } {
			with {r} = { [apply_val fn [list el] fenv 1] } {
				if [eq [lindex r 0] 0] {
					eval_filter_loop fn xs [+ i 1] n [lindex r 1] acc
				} else {
					eval_filter_loop fn xs [+ i 1] n [lindex r 1] [cons el acc]
				}
			}
		}
	}
}

func eval_fold_loop {fn acc xs i n fenv |
	if [eq i n] {
		list acc fenv
	} else {
		with {r} = { [apply_val fn [list acc [lindex xs i]] fenv 1] } {
			eval_fold_loop fn [lindex r 0] xs [+ i 1] n [lindex r 1]
		}
	}
}

func pipe_result {v | if [eq v "__silent__"] { when 0 { id 0 } } else { return v } }

# A pipe stage that calls an interpreted function.
func pipe_lambda {fn arity fenv |
	if [eq arity 0] {
		return {| pipe_result [lindex [apply_val fn {} fenv 1] 0]}
	} else {
		return {chunk | pipe_result [lindex [apply_val fn [list chunk] fenv 1] 0]}
	}
}

func eval_pipe_stage {node env fenv |
	with {is_block lp} = { [eq [lindex node 0] "block"] [if [eq [lindex node 0] "block"] { split_lambda_block [lindex node 1] } else { list 0 }] } {
		if [eq [lindex lp 0] 1] {
			list [pipe_lambda [make_closure [lindex lp 1] [lindex lp 2] env] [length [lindex lp 1]] fenv] fenv
		} else {
			if [eq is_block 1] {
				with {elems} = { [flatten_block node] } {
					with {er} = { [eval_list_nodes elems 0 [length elems] env fenv {}] } {
						list [map {w | if [is_closure w] { pipe_lambda w 1 fenv } else { return w }} [lindex er 0]] [lindex er 1]
					}
				}
			} else {
				with {er} = { [eval_expr node env fenv] } {
					with {v} = { [lindex er 0] } {
						if [or [is_closure v] [lindex [env_get fenv v 0] 0]] {
							list [pipe_lambda v 1 fenv] [lindex er 1]
						} else {
							list [if [eq [typeof v] "list"] { return v } else { list v }] [lindex er 1]
						}
					}
				}
			}
		}
	}
}

func eval_pipe_stages {rest i n env fenv acc |
	if [eq i n] {
		list [reverse acc] fenv
	} else {
		with {er} = { [eval_pipe_stage [lindex rest i] env fenv] } {
			eval_pipe_stages rest [+ i 1] n env [lindex er 1] [cons [lindex er 0] acc]
		}
	}
}

func apply_val {fn args fenv cap |
	if [is_closure fn] {
		apply_closure fn args fenv
	} else {
		apply_name fn args fenv cap
	}
}

func apply_name {name args fenv cap |
	with {flu} = { [env_get fenv name 0] } {
		if [eq [lindex flu 0] 1] {
			apply_closure [lindex flu 1] args fenv
		} else {
			apply_builtin name args fenv cap
		}
	}
}

func apply_builtin {name args fenv cap |
	if [eq name "+"] { list [+ [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "-"] { list [- [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "*"] { list [* [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "/"] { list [/ [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "+."] { list [+. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "-."] { list [-. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "*."] { list [*. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "/."] { list [/. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "eq"] { list [eq [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "lt"] { list [lt [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "gt"] { list [gt [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "lt."] { list [lt. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "gt."] { list [gt. [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "nand"] { list [nand [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "and"] { list [and [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "or"] { list [or [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "not"] { list [not [lindex args 0]] fenv } else {
	if [eq name "list"] { list args fenv } else {
	if [eq name "cons"] { list [cons [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "empty?"] { list [empty? [lindex args 0]] fenv } else {
	if [eq name "length"] { list [length [lindex args 0]] fenv } else {
	if [eq name "lindex"] { list [lindex [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "lset"] { list [lset [lindex args 0] [lindex args 1] [lindex args 2]] fenv } else {
	if [eq name "lrange"] { list [lrange [lindex args 0] [lindex args 1] [lindex args 2]] fenv } else {
	if [eq name "range"] { list [range [lindex args 0] [lindex args 1] [lindex args 2]] fenv } else {
	if [eq name "reverse"] { list [reverse [lindex args 0]] fenv } else {
	if [eq name "split"] { list [split [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "join"] { list [join [lindex args 0] [lindex args 1]] fenv } else {
	if [eq name "chr"] { list [chr [lindex args 0]] fenv } else {
	if [eq name "ord"] { list [ord [lindex args 0]] fenv } else {
	if [eq name "substr"] { list [substr [lindex args 0] [lindex args 1] [lindex args 2]] fenv } else {
	if [eq name "trimRight"] { list [trimRight [lindex args 0]] fenv } else {
	if [eq name "typeof"] { list [typeof [lindex args 0]] fenv } else {
	if [eq name "puts"] {
		with {s} = { [if [empty? args] { return "" } else { join args " " }] } {
			puts s
			if [eq cap 1] { list s fenv } else { list "__silent__" fenv }
		}
	} else {
	if [eq name "put"] {
		with {s} = { [if [empty? args] { return "" } else { join args " " }] } {
			put s
			if [eq cap 1] { list s fenv } else { list "__silent__" fenv }
		}
	} else {
	if [eq name "format"] { list [if [empty? args] { return "" } else { join args " " }] fenv } else {
	if [eq name "dump"] { list [dump [lindex args 0]] fenv } else {
	if [eq name "set"] {
		set [lindex args 0] [lindex args 1]
		list "__silent__" fenv
	} else {
	if [eq name "getenv"] { list [getenv [lindex args 0]] fenv } else {
	if [eq name "cd"] {
		if [empty? args] { cd } else { cd [lindex args 0] }
		list "__silent__" fenv
	} else {
	if [eq name ".."] {
		..
		list "__silent__" fenv
	} else {
	if [or [eq name "cwd"] [eq name "pwd"]] { list [cwd] fenv } else {
	if [eq name "dirs"] { list [dirs] fenv } else {
	if [eq name "clear"] { clear; list "__silent__" fenv } else {
	if [eq name "now"] { list [if [empty? args] { now } else { now [lindex args 0] }] fenv } else {
	if [eq name "hostname"] { list [hostname] fenv } else {
	if [eq name "user"] { list [user] fenv } else {
	if [eq name "sleep"] { sleep [lindex args 0]; list "__silent__" fenv } else {
	if [eq name "files"] {
		if [empty? args] { list [files "."] fenv } else { list [files [lindex args 0]] fenv }
	} else {
	if [eq name "glob"] { list [glob [lindex args 0]] fenv } else {
	if [eq name "loadfile"] { list [loadfile [lindex args 0]] fenv } else {
	if [eq name "writefile"] {
		writefile [lindex args 0] [lindex args 1]
		list "__silent__" fenv
	} else {
	if [eq name "file-exists?"] { list [file-exists? [lindex args 0]] fenv } else {
	if [eq name "realpath"] { list [realpath [lindex args 0]] fenv } else {
	if [eq name "isatty?"] { list [isatty?] fenv } else {
	if [eq name "last-exit-code"] { list [last-exit-code] fenv } else {
	if [eq name "jobs"] { list [jobs] fenv } else {
	if [eq name "exit"] {
		if [empty? args] { exit 0 } else { exit [lindex args 0] }
		list "__silent__" fenv
	} else {
	if [eq name "prompt"] {
		list "__silent__" [cons [list "__prompt__" [lindex args 0]] fenv]
	} else {
	if [eq name "type"] {
		list "__silent__" [cons [list [join [list "__type__" [lindex args 0]] ""] [lrange args 1 end]] fenv]
	} else {
	if [or [eq name "help"] [eq name "builtins"]] {
		puts "xsh builtins: + - * / +. -. *. /. eq lt gt lt. gt. nand and or not list cons empty? length lindex lset lrange range reverse split join chr ord substr trimRight typeof puts put format dump set getenv cd .. cwd pwd dirs clear now hostname user sleep files glob loadfile writefile file-exists? realpath isatty? last-exit-code jobs exit prompt type pipe map filter fold eval"
		list "__silent__" fenv
	} else {
	if [eq name "map"] { eval_map_loop [lindex args 0] [lindex args 1] 0 [length [lindex args 1]] fenv {} } else {
	if [eq name "filter"] { eval_filter_loop [lindex args 0] [lindex args 1] 0 [length [lindex args 1]] fenv {} } else {
	if [eq name "fold"] { eval_fold_loop [lindex args 0] [lindex args 1] [lindex args 2] 0 [length [lindex args 2]] fenv } else {
	if [eq name "eval"] { eval_source [lindex args 0] {} fenv 1 } else {
		with {tr} = { [try-exec-cmd name args cap] } {
			if [eq [lindex tr 0] 1] {
				if [eq cap 1] { list [lindex tr 1] fenv } else { list "__silent__" fenv }
			} else {
				puts [join [list "xsh: " [lindex tr 1]] ""]
				list "__silent__" fenv
			}
		}
	}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}}
}

func eval_stmt {items env fenv cap |
	if [empty? items] {
		list "__silent__" fenv
	} else {
		with {head rest} = { [lindex items 0] [lrange items 1 end] } {
			with {hk hv} = { [lindex head 0] [lindex head 1] } {
				if [eq hk "sym"] {
					if [or [eq hv "func"] [eq hv "proc"]] {
						with {fname blk} = { [lindex [lindex rest 0] 1] [lindex rest 1] } {
							with {lp} = { [split_lambda_block [lindex blk 1]] } {
								with {clos} = { [make_closure [lindex lp 1] [lindex lp 2] env] } {
									list "__silent__" [cons [list fname clos] fenv]
								}
							}
						}
					} else {
						if [eq hv "pipe"] {
							if [empty? rest] { list [pipe] fenv } else {
							with {pr} = { [eval_pipe_stages rest 0 [length rest] env fenv {}] } {
								with {res} = { [pipe-exec [lindex pr 0] cap] } {
									if [eq cap 1] { list [lindex res 1] [lindex pr 1] } else { list "__silent__" [lindex pr 1] }
								}
							}
							}
						} else {
							if [or [eq hv "return"] [eq hv "id"]] {
								if [empty? rest] { list "" fenv } else { eval_expr [lindex rest 0] env fenv }
							} else {
								if [eq hv "if"] {
									with {cr} = { [eval_expr [lindex rest 0] env fenv] } {
										with {cv f1} = { [lindex cr 0] [lindex cr 1] } {
											if [eq cv 0] {
												if [gt [length rest] 3] {
													with {es} = { [lindex [lindex rest 3] 1] } {
														eval_stmts es 0 [length es] env f1 cap ""
													}
												} else { list "__silent__" f1 }
											} else {
												with {ts} = { [lindex [lindex rest 1] 1] } {
													eval_stmts ts 0 [length ts] env f1 cap ""
												}
											}
										}
									}
								} else {
									if [eq hv "try"] {
										with {bs lp} = { [lindex [lindex rest 0] 1] [split_lambda_block [lindex [lindex rest 1] 1]] } {
											try {
												eval_stmts bs 0 [length bs] env fenv cap ""
											} { err |
												apply_closure [make_closure [lindex lp 1] [lindex lp 2] env] [list err] fenv
											}
										}
									} else {
									if [eq hv "when"] {
										with {cr} = { [eval_expr [lindex rest 0] env fenv] } {
											if [eq [lindex cr 0] 0] {
												list [when 0 { id 0 }] [lindex cr 1]
											} else {
												with {bs} = { [lindex [lindex rest 1] 1] } {
													eval_stmts bs 0 [length bs] env [lindex cr 1] cap ""
												}
											}
										}
									} else {
										if [eq hv "with"] {
											with {vnodes enodes bstmts} = { [flatten_block [lindex rest 0]] [flatten_block [lindex rest 2]] [lindex [lindex rest 3] 1] } {
												with {names er} = { [extract_sym_names vnodes 0 [length vnodes] {}] [eval_list_nodes enodes 0 [length enodes] env fenv {}] } {
													with {env2} = { [bind_pairs names [lindex er 0] 0 [length names] env] } {
														eval_stmts bstmts 0 [length bstmts] env2 [lindex er 1] cap ""
													}
												}
											}
										} else {
											if [eq hv "foreach"] {
												with {vname lr bstmts} = { [lindex [lindex rest 0] 1] [eval_expr [lindex rest 1] env fenv] [lindex [lindex rest 2] 1] } {
													eval_foreach_loop vname [lindex lr 0] 0 [length [lindex lr 0]] bstmts env [lindex lr 1] cap ""
												}
											} else {
												if [eq hv "seq"] {
													with {er} = { [eval_list_nodes rest 0 [length rest] env fenv {}] } {
														with {vs} = { [lindex er 0] } {
															if [empty? vs] { list "" [lindex er 1] } else { list [lindex vs [- [length vs] 1]] [lindex er 1] }
														}
													}
												} else {
													with {ar} = { [eval_list_nodes rest 0 [length rest] env fenv {}] } {
														with {lu} = { [env_get env hv 0] } {
															if [eq [lindex lu 0] 1] {
																apply_val [lindex lu 1] [lindex ar 0] [lindex ar 1] cap
															} else {
																apply_name hv [lindex ar 0] [lindex ar 1] cap
															}
														}
													}
												}
											}
										}
									}
								}
							}
						}
					}
					}
				} else {
					if [and [eq hk "sub"] [empty? rest]] {
						eval_expr head env fenv
					} else {
						with {hr} = { [eval_expr head env fenv] } {
							with {ar} = { [eval_list_nodes rest 0 [length rest] env [lindex hr 1] {}] } {
								apply_val [lindex hr 0] [lindex ar 0] [lindex ar 1] cap
							}
						}
					}
				}
			}
		}
	}
}

func eval_source {src env fenv cap |
	with {toks} = { [lex src] } {
		with {pr} = { [parse_stmts toks 0 [length toks] "EOF" {}] } {
			with {stmts} = { [lindex pr 0] } {
				eval_stmts stmts 0 [length stmts] env fenv cap "__silent__"
			}
		}
	}
}

# === Value Display for REPL ===

func format_list_elems {xs i n acc |
	if [eq i n] {
		join [list "{" [join [reverse acc] " "] "}"] ""
	} else {
		format_list_elems xs [+ i 1] n [cons [format_repl_val [lindex xs i]] acc]
	}
}

func format_repl_val {v |
	if [is_closure v] { return "<closure>" } else {
		if [eq [typeof v] "list"] { format_list_elems v 0 [length v] {} } else { return v }
	}
}

func maybe_print_val {v |
	if [eq [typeof v] "list"] {
		puts [format_repl_val v]
	} else {
		if [or [is_closure v] [eq [typeof v] "void"]] { return "" } else {
			if [or [eq v "__silent__"] [eq v ""]] { return "" } else {
				puts v
			}
		}
	}
}

# === Interactive Line Editor (fish-style lined in XSH) ===

func builtin_names_list {|
	list "+" "-" "*" "/" "eq" "lt" "gt" "nand" "and" "or" "not" "list" "cons" "empty?" "length" "lindex" "lset" "lrange" "range" "reverse" "split" "join" "chr" "ord" "substr" "trimRight" "typeof" "puts" "put" "format" "dump" "set" "getenv" "cd" ".." "cwd" "pwd" "dirs" "clear" "now" "hostname" "user" "sleep" "files" "glob" "loadfile" "writefile" "file-exists?" "realpath" "isatty?" "last-exit-code" "jobs" "exit" "prompt" "type" "pipe" "map" "filter" "fold" "eval" "func" "proc" "with" "if" "when" "foreach" "seq" "help" "builtins"
}

func collect_fenv_names {fenv i n acc |
	if [eq i n] { reverse acc } else {
		with {nm} = { [lindex [lindex fenv i] 0] } {
			if [starts_with nm "__"] {
				collect_fenv_names fenv [+ i 1] n acc
			} else {
				collect_fenv_names fenv [+ i 1] n [cons nm acc]
			}
		}
	}
}

func list_contains {xs v i |
	if [eq i [length xs]] { return 0 } else {
		if [eq [lindex xs i] v] { return 1 } else { list_contains xs v [+ i 1] }
	}
}

func filter_prefix_uniq {xs pfx i n acc |
	if [eq i n] { reverse acc } else {
		with {el} = { [lindex xs i] } {
			if [starts_with el pfx] {
				if [list_contains acc el 0] {
					filter_prefix_uniq xs pfx [+ i 1] n acc
				} else {
					filter_prefix_uniq xs pfx [+ i 1] n [cons el acc]
				}
			} else {
				filter_prefix_uniq xs pfx [+ i 1] n acc
			}
		}
	}
}

func concat_lists {a b i n acc |
	if [eq i n] { reverse acc } else {
		concat_lists a b [+ i 1] n [cons [lindex b i] acc]
	}
}

func merge2 {a b | concat_lists a b 0 [length b] [reverse a] }

func is_word_break {c |
	if [is_space c] { return 1 } else {
		if [eq c 91] { return 1 } else {
			if [eq c 93] { return 1 } else {
				if [eq c 123] { return 1 } else {
					if [eq c 125] { return 1 } else {
						if [eq c 59] { return 1 } else { return 0 }
					}
				}
			}
		}
	}
}

func find_word_start {buf pos |
	if [eq pos 0] { return 0 } else {
		with {c} = { [ord [substr buf [- pos 1] 1]] } {
			if [is_word_break c] { return pos } else {
				find_word_start buf [- pos 1]
			}
		}
	}
}

func skip_breaks_left {buf pos |
	if [eq pos 0] { return 0 } else {
		if [is_word_break [ord [substr buf [- pos 1] 1]]] {
			skip_breaks_left buf [- pos 1]
		} else { return pos }
	}
}

func find_word_prev {buf pos |
	find_word_start buf [skip_breaks_left buf pos]
}

func skip_word_right {buf pos blen |
	if [eq pos blen] { return blen } else {
		if [is_word_break [ord [substr buf pos 1]]] {
			return pos
		} else {
			skip_word_right buf [+ pos 1] blen
		}
	}
}

func skip_breaks_right {buf pos blen |
	if [eq pos blen] { return blen } else {
		if [is_word_break [ord [substr buf pos 1]]] {
			skip_breaks_right buf [+ pos 1] blen
		} else { return pos }
	}
}

func find_word_next {buf pos |
	with {blen} = { [byte_len buf] } {
		skip_word_right buf [skip_breaks_right buf pos blen] blen
	}
}

func count_words_before {buf pos |
	with {sub} = { [substr buf 0 pos] } {
		with {toks} = { [lex sub] } {
			length toks
		}
	}
}

func first_word_of {buf |
	with {toks} = { [lex buf] } {
		if [empty? toks] { return "" } else { lindex [lindex toks 0] 1 }
	}
}

func last_slash_loop {s i |
	if [lt i 0] { return -1 } else {
		if [eq [ord [substr s i 1]] 47] { return i } else {
			last_slash_loop s [- i 1]
		}
	}
}

func last_slash {s | last_slash_loop s [- [byte_len s] 1] }

func format_path_cands {entries dirs dir_disp pfx i n acc |
	if [eq i n] { reverse acc } else {
		with {el} = { [lindex entries i] } {
			if [starts_with el pfx] {
				with {suf} = { [if [list_contains dirs el 0] { return "/" } else { return "" }] } {
					with {full} = { [join [list dir_disp el suf] ""] } {
						if [list_contains acc full 0] {
							format_path_cands entries dirs dir_disp pfx [+ i 1] n acc
						} else {
							format_path_cands entries dirs dir_disp pfx [+ i 1] n [cons full acc]
						}
					}
				}
			} else {
				format_path_cands entries dirs dir_disp pfx [+ i 1] n acc
			}
		}
	}
}

func complete_paths {tok dirs_only |
	with {sl tlen} = { [last_slash tok] [byte_len tok] } {
		with {dir_disp base} = {
			[if [lt sl 0] { return "" } else { substr tok 0 [+ sl 1] }]
			[if [lt sl 0] { return tok } else { substr tok [+ sl 1] [- tlen [+ sl 1]] }]
		} {
			with {dir_fs} = { [if [eq dir_disp ""] { return "." } else { expand_tilde dir_disp }] } {
				with {ds} = { [list-dirs dir_fs] } {
					if [eq dirs_only 1] {
						format_path_cands ds ds dir_disp base 0 [length ds] {}
					} else {
						with {fs} = { [files dir_fs] } {
							format_path_cands fs ds dir_disp base 0 [length fs] {}
						}
					}
				}
			}
		}
	}
}

func common_prefix2_loop {a b i lim |
	if [eq i lim] { substr a 0 i } else {
		if [eq [substr a i 1] [substr b i 1]] {
			common_prefix2_loop a b [+ i 1] lim
		} else { substr a 0 i }
	}
}

func common_prefix2 {a b |
	with {la lb} = { [byte_len a] [byte_len b] } {
		common_prefix2_loop a b 0 [if [lt la lb] { return la } else { return lb }]
	}
}

func common_prefix_list_loop {xs i n cur |
	if [eq i n] { return cur } else {
		common_prefix_list_loop xs [+ i 1] n [common_prefix2 cur [lindex xs i]]
	}
}

func common_prefix_list {xs |
	if [empty? xs] { return "" } else {
		common_prefix_list_loop xs 1 [length xs] [lindex xs 0]
	}
}

func get_completions {buf cur fenv execs |
	with {ws} = { [find_word_start buf cur] } {
		with {pfx wcnt} = { [substr buf ws [- cur ws]] [count_words_before buf ws] } {
			if [and [eq wcnt 0] [lt [last_slash pfx] 0]] {
				with {pool} = { [merge2 [merge2 [builtin_names_list] [collect_fenv_names fenv 0 [length fenv] {}]] execs] } {
					filter_prefix_uniq pool pfx 0 [length pool] {}
				}
			} else {
				if [eq wcnt 0] {
					complete_paths pfx 0
				} else {
					with {cmd} = { [first_word_of buf] } {
						with {tlu} = { [env_get fenv [join [list "__type__" cmd] ""] 0] } {
							if [eq [lindex tlu 0] 1] {
								with {sig} = { [lindex tlu 1] } {
									with {idx} = { [- wcnt 1] } {
										with {pt} = { [if [lt idx [length sig]] { lindex sig idx } else { return "file" }] } {
											if [eq pt "directory"] {
												complete_paths pfx 1
											} else {
												if [eq pt "executable"] {
													filter_prefix_uniq execs pfx 0 [length execs] {}
												} else {
													complete_paths pfx 0
												}
											}
										}
									}
								}
							} else {
								if [eq cmd "cd"] {
									complete_paths pfx 1
								} else {
									complete_paths pfx 0
								}
							}
						}
					}
				}
			}
		}
	}
}

# === Fish-style History Autosuggestions & Prefix Search ===

func find_autosugg_loop {hist buf blen i |
	if [lt i 0] { return "" } else {
		with {h} = { [lindex hist i] } {
			with {hlen} = { [byte_len h] } {
				if [gt hlen blen] {
					if [starts_with h buf] {
						substr h blen [- hlen blen]
					} else {
						find_autosugg_loop hist buf blen [- i 1]
					}
				} else {
					find_autosugg_loop hist buf blen [- i 1]
				}
			}
		}
	}
}

func find_autosuggestion {hist buf |
	with {blen} = { [byte_len buf] } {
		if [eq blen 0] { return "" } else {
			find_autosugg_loop hist buf blen [- [length hist] 1]
		}
	}
}

func find_hist_match {hist q i skip |
	if [lt i 0] { return "" } else {
		with {h} = { [lindex hist i] } {
			if [str_contains h q] {
				if [eq skip 0] { return h } else {
					find_hist_match hist q [- i 1] [- skip 1]
				}
			} else {
				find_hist_match hist q [- i 1] skip
			}
		}
	}
}

func hist_prev_match {hist pfx i |
	if [lt i 0] { return -1 } else {
		if [eq pfx ""] { return i } else {
			if [starts_with [lindex hist i] pfx] { return i } else {
				hist_prev_match hist pfx [- i 1]
			}
		}
	}
}

func hist_next_match {hist pfx i n |
	if [eq i n] { return n } else {
		if [eq pfx ""] { return i } else {
			if [starts_with [lindex hist i] pfx] { return i } else {
				hist_next_match hist pfx [+ i 1] n
			}
		}
	}
}

# === Real-time Fish-style Syntax Highlighting ===

func is_valid_cmd {w cmd_pool |
	if [list_contains cmd_pool w 0] { return 1 } else {
		if [gt [last_slash w] -1] {
			file-exists? [expand_tilde w]
		} else { return 0 }
	}
}

func hl_scan_str {buf pos blen |
	if [eq pos blen] { return blen } else {
		with {c} = { [ord [substr buf pos 1]] } {
			if [eq c 92] {
				if [lt [+ pos 1] blen] { hl_scan_str buf [+ pos 2] blen } else { return blen }
			} else {
				if [eq c 34] { return [+ pos 1] } else {
					hl_scan_str buf [+ pos 1] blen
				}
			}
		}
	}
}

func hl_scan_word {buf pos blen |
	if [eq pos blen] { return blen } else {
		with {c} = { [ord [substr buf pos 1]] } {
			if [is_delim c] { return pos } else {
				hl_scan_word buf [+ pos 1] blen
			}
		}
	}
}

func hl_loop {buf pos blen expect_cmd cmd_pool esc acc |
	if [eq pos blen] {
		join [reverse acc] ""
	} else {
		with {ch} = { [substr buf pos 1] } {
			with {c} = { [ord ch] } {
				if [or [is_space c] [eq c 10]] {
					hl_loop buf [+ pos 1] blen expect_cmd cmd_pool esc [cons ch acc]
				} else {
					if [eq c 35] {
						with {rest} = { [substr buf pos [- blen pos]] } {
							join [reverse [cons [join [list esc "[90m" rest esc "[0m"] ""] acc]] ""
						}
					} else {
						if [eq c 34] {
							with {ep} = { [hl_scan_str buf [+ pos 1] blen] } {
								with {seg} = { [substr buf pos [- ep pos]] } {
									hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[33m" seg esc "[0m"] ""] acc]
								}
							}
						} else {
							if [or [eq c 91] [or [eq c 59] [eq c 124]]] {
								hl_loop buf [+ pos 1] blen 1 cmd_pool esc [cons [join [list esc "[1;32m" ch esc "[0m"] ""] acc]
							} else {
								if [or [eq c 93] [or [eq c 123] [eq c 125]]] {
									hl_loop buf [+ pos 1] blen 0 cmd_pool esc [cons [join [list esc "[1;32m" ch esc "[0m"] ""] acc]
								} else {
									with {ep} = { [hl_scan_word buf pos blen] } {
										with {w} = { [substr buf pos [- ep pos]] } {
											if [eq expect_cmd 1] {
												if [is_valid_cmd w cmd_pool] {
													hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[36m" w esc "[0m"] ""] acc]
												} else {
													hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[31m" w esc "[0m"] ""] acc]
												}
											} else {
												if [eq [ord [substr w 0 1]] 36] {
													hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[35m" w esc "[0m"] ""] acc]
												} else {
													if [eq [ord [substr w 0 1]] 45] {
														hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[94m" w esc "[0m"] ""] acc]
													} else {
														if [file-exists? [expand_tilde w]] {
															hl_loop buf ep blen 0 cmd_pool esc [cons [join [list esc "[4m" w esc "[0m"] ""] acc]
														} else {
															hl_loop buf ep blen 0 cmd_pool esc [cons w acc]
														}
													}
												}
											}
										}
									}
								}
							}
						}
					}
				}
			}
		}
	}
}

func highlight_buf {buf cmd_pool |
	hl_loop buf 0 [byte_len buf] 1 cmd_pool [chr 27] {}
}

func render_popup_rows {cands sel start i lim acc |
	if [or [eq i lim] [eq [+ start i] [length cands]]] {
		join [reverse acc] ""
	} else {
		with {idx} = { [+ start i] } {
			with {item} = { [lindex cands idx] } {
				with {esc} = { [chr 27] } {
					with {nl} = { [chr 10] } {
						if [eq idx sel] {
							render_popup_rows cands sel start [+ i 1] lim [cons [join [list nl esc "[2K  " esc "[7m " item " " esc "[0m"] ""] acc]
						} else {
							render_popup_rows cands sel start [+ i 1] lim [cons [join [list nl esc "[2K   " item] ""] acc]
						}
					}
				}
			}
		}
	}
}

func draw_editor {prompt_str buf cur mode search_q search_match cands csel sugg cmd_pool |
	with {esc cr nl} = { [chr 27] [chr 13] [chr 10] } {
		if [eq mode "search"] {
			tty-write [join [list cr esc "[0J" esc "[36m(search)" esc "[0m '" search_q "': " esc "[1m" search_match esc "[0m"] ""]
		} else {
			with {blen slen hl} = { [byte_len buf] [byte_len sugg] [highlight_buf buf cmd_pool] } {
				with {sugg_str back} = {
					[if [gt slen 0] { join [list esc "[90m" sugg esc "[0m"] "" } else { return "" }]
					[+ [- blen cur] slen]
				} {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {tot} = { [length cands] } {
							with {vis} = { [if [gt tot 8] { return 8 } else { return tot }] } {
								with {start} = { [if [gt csel 7] { - csel 7 } else { return 0 }] } {
									with {hdr} = { [join [list nl esc "[2K" esc "[2m[" [+ csel 1] "/" tot "] Tab/Shift+Tab/Arrows:select Enter:insert Esc:close" esc "[0m"] ""] } {
										with {rows} = { [render_popup_rows cands csel start 0 vis {}] } {
											with {up_n} = { [+ vis 1] } {
												tty-write [join [list cr esc "[0J" prompt_str hl sugg_str hdr rows esc "[" up_n "A" cr prompt_str hl sugg_str] ""]
												if [gt back 0] { tty-write [join [list esc "[" back "D"] ""] }
											}
										}
									}
								}
							}
						}
					} else {
						tty-write [join [list cr esc "[0J" prompt_str hl sugg_str] ""]
						if [gt back 0] { tty-write [join [list esc "[" back "D"] ""] }
					}
				}
			}
		}
	}
}

func insert_candidate {buf cur cand add_space |
	with {ws blen clen} = { [find_word_start buf cur] [byte_len buf] [byte_len cand] } {
		with {before after} = { [substr buf 0 ws] [substr buf cur [- blen cur]] } {
			with {ends_slash} = { [if [gt clen 0] { eq [ord [substr cand [- clen 1] 1]] 47 } else { return 0 }] } {
				with {sp} = { [if [and [eq add_space 1] [and [eq ends_slash 0] [eq after ""]]] { return " " } else { return "" }] } {
					with {nbuf} = { [join [list before cand sp after] ""] } {
						list nbuf [+ [+ ws clen] [byte_len sp]]
					}
				}
			}
		}
	}
}

func lined_loop {prompt_str buf cur hist hidx saved mode search_q search_off cands csel killbuf fenv execs cmd_pool |
	with {smatch sugg} = {
		[if [eq mode "search"] { find_hist_match hist search_q [- [length hist] 1] search_off } else { return "" }]
		[if [eq mode "edit"] { find_autosuggestion hist buf } else { return "" }]
	} {
		draw_editor prompt_str buf cur mode search_q smatch cands csel sugg cmd_pool
		with {k} = { [tty-read-key] } {
			with {kind ch} = { [lindex k 0] [lindex k 1] } {
				if [eq kind "EOF"] {
					tty-write [join [list [chr 27] "[0J" [chr 13] [chr 10]] ""]
					list 0 ""
				} else {
				if [eq mode "search"] {
					if [eq kind "ENTER"] {
						with {res} = { [if [eq smatch ""] { return buf } else { return smatch }] } {
							lined_loop prompt_str res [byte_len res] hist [length hist] saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					} else {
					if [or [eq kind "ESC"] [or [eq kind "CTRL_C"] [eq kind "CTRL_G"]]] {
						lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
					} else {
					if [eq kind "CTRL_R"] {
						lined_loop prompt_str buf cur hist hidx saved "search" search_q [+ search_off 1] {} 0 killbuf fenv execs cmd_pool
					} else {
					if [eq kind "BACKSPACE"] {
						with {qn} = { [byte_len search_q] } {
							with {nq} = { [if [gt qn 0] { substr search_q 0 [- qn 1] } else { return "" }] } {
								lined_loop prompt_str buf cur hist hidx saved "search" nq 0 {} 0 killbuf fenv execs cmd_pool
							}
						}
					} else {
					if [eq kind "CHAR"] {
						lined_loop prompt_str buf cur hist hidx saved "search" [join [list search_q ch] ""] 0 {} 0 killbuf fenv execs cmd_pool
					} else {
						lined_loop prompt_str buf cur hist hidx saved "search" search_q search_off {} 0 killbuf fenv execs cmd_pool
					}}}}}
				} else {
				# Edit / Popup mode
				if [eq kind "ENTER"] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {ir} = { [insert_candidate buf cur [lindex cands csel] 1] } {
							lined_loop prompt_str [lindex ir 0] [lindex ir 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					} else {
						# Redraw cleanly without ghost autosuggestion before newline
						draw_editor prompt_str buf [byte_len buf] "edit" "" "" {} 0 "" cmd_pool
						tty-write [join [list [chr 27] "[0J" [chr 13] [chr 10]] ""]
						list 1 buf
					}
				} else {
				if [eq kind "CTRL_C"] {
					tty-write [join [list [chr 27] "[0J^C" [chr 13] [chr 10]] ""]
					list 1 ""
				} else {
				if [eq kind "CTRL_L"] {
					tty-write [join [list [chr 27] "[2J" [chr 27] "[H"] ""]
					lined_loop prompt_str buf cur hist hidx saved mode search_q search_off cands csel killbuf fenv execs cmd_pool
				} else {
				if [eq kind "CTRL_D"] {
					if [eq [byte_len buf] 0] {
						tty-write [join [list [chr 27] "[0J" [chr 13] [chr 10]] ""]
						list 0 ""
					} else {
						with {blen} = { [byte_len buf] } {
							if [lt cur blen] {
								lined_loop prompt_str [join [list [substr buf 0 cur] [substr buf [+ cur 1] [- blen [+ cur 1]]]] ""] cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							} else {
								lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							}
						}
					}
				} else {
				if [eq kind "CTRL_R"] {
					lined_loop prompt_str buf cur hist hidx saved "search" "" 0 {} 0 killbuf fenv execs cmd_pool
				} else {
				if [eq kind "TAB"] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {nc} = { [if [lt [+ csel 1] [length cands]] { + csel 1 } else { return 0 }] } {
							lined_loop prompt_str buf cur hist hidx saved "popup" "" 0 cands nc killbuf fenv execs cmd_pool
						}
					} else {
						with {cs} = { [get_completions buf cur fenv execs] } {
							if [eq [length cs] 0] {
								lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							} else {
								if [eq [length cs] 1] {
									with {ir} = { [insert_candidate buf cur [lindex cs 0] 1] } {
										lined_loop prompt_str [lindex ir 0] [lindex ir 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
									}
								} else {
									with {ws} = { [find_word_start buf cur] } {
										with {pfx lcp} = { [substr buf ws [- cur ws]] [common_prefix_list cs] } {
											if [gt [byte_len lcp] [byte_len pfx]] {
												with {ir} = { [insert_candidate buf cur lcp 0] } {
													lined_loop prompt_str [lindex ir 0] [lindex ir 1] hist hidx saved "popup" "" 0 cs 0 killbuf fenv execs cmd_pool
												}
											} else {
												lined_loop prompt_str buf cur hist hidx saved "popup" "" 0 cs 0 killbuf fenv execs cmd_pool
											}
										}
									}
								}
							}
						}
					}
				} else {
				if [eq kind "BTAB"] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {nc} = { [if [gt csel 0] { - csel 1 } else { - [length cands] 1 }] } {
							lined_loop prompt_str buf cur hist hidx saved "popup" "" 0 cands nc killbuf fenv execs cmd_pool
						}
					} else {
						lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
					}
				} else {
				if [eq kind "ESC"] {
					lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
				} else {
				if [eq kind "F5"] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {ir} = { [insert_candidate buf cur [lindex cands csel] 1] } {
							lined_loop prompt_str [lindex ir 0] [lindex ir 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					} else {
						lined_loop prompt_str buf cur hist hidx saved mode "" 0 cands csel killbuf fenv execs cmd_pool
					}
				} else {
				if [or [eq kind "F2"] [or [eq kind "F3"] [eq kind "F4"]]] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {start off} = { [if [gt csel 7] { - csel 7 } else { return 0 }] [if [eq kind "F2"] { return 0 } else { if [eq kind "F3"] { return 1 } else { return 2 } }] } {
							with {pick} = { [+ start off] } {
								if [lt pick [length cands]] {
									with {ir} = { [insert_candidate buf cur [lindex cands pick] 1] } {
										lined_loop prompt_str [lindex ir 0] [lindex ir 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
									}
								} else {
									lined_loop prompt_str buf cur hist hidx saved mode "" 0 cands csel killbuf fenv execs cmd_pool
								}
							}
						}
					} else {
						lined_loop prompt_str buf cur hist hidx saved mode "" 0 cands csel killbuf fenv execs cmd_pool
					}
				} else {
				if [eq kind "F1"] {
					tty-write [join [list [chr 27] "[0J" [chr 13] [chr 10]] ""]
					list 1 "help"
				} else {
				if [or [eq kind "F6"] [or [eq kind "F7"] [or [eq kind "F8"] [or [eq kind "F9"] [eq kind "F10"]]]]] {
					with {fk} = { [getenv kind] } {
						if [eq fk ""] {
							lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						} else {
							tty-write [join [list [chr 27] "[0J" [chr 13] [chr 10]] ""]
							list 1 fk
						}
					}
				} else {
				if [or [eq kind "UP"] [eq kind "CTRL_P"]] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {nc} = { [if [gt csel 0] { - csel 1 } else { - [length cands] 1 }] } {
							lined_loop prompt_str buf cur hist hidx saved "popup" "" 0 cands nc killbuf fenv execs cmd_pool
						}
					} else {
						with {nsaved} = { [if [eq hidx [length hist]] { return buf } else { return saved }] } {
							with {nh} = { [hist_prev_match hist nsaved [- hidx 1]] } {
								if [lt nh 0] {
									lined_loop prompt_str buf cur hist hidx nsaved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
								} else {
									with {hb} = { [lindex hist nh] } {
										lined_loop prompt_str hb [byte_len hb] hist nh nsaved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
									}
								}
							}
						}
					}
				} else {
				if [or [eq kind "DOWN"] [eq kind "CTRL_N"]] {
					if [and [eq mode "popup"] [gt [length cands] 0]] {
						with {nc} = { [if [lt [+ csel 1] [length cands]] { + csel 1 } else { return 0 }] } {
							lined_loop prompt_str buf cur hist hidx saved "popup" "" 0 cands nc killbuf fenv execs cmd_pool
						}
					} else {
						if [lt hidx [length hist]] {
							with {nh} = { [hist_next_match hist saved [+ hidx 1] [length hist]] } {
								if [eq nh [length hist]] {
									lined_loop prompt_str saved [byte_len saved] hist nh saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
								} else {
									with {hb} = { [lindex hist nh] } {
										lined_loop prompt_str hb [byte_len hb] hist nh saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
									}
								}
							}
						} else {
							lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					}
				} else {
				if [or [eq kind "LEFT"] [eq kind "CTRL_B"]] {
					lined_loop prompt_str buf [if [gt cur 0] { - cur 1 } else { return 0 }] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
				} else {
				if [or [eq kind "RIGHT"] [eq kind "CTRL_F"]] {
					with {blen} = { [byte_len buf] } {
						if [lt cur blen] {
							lined_loop prompt_str buf [+ cur 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						} else {
							if [gt [byte_len sugg] 0] {
								with {nbuf} = { [join [list buf sugg] ""] } {
									lined_loop prompt_str nbuf [byte_len nbuf] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
								}
							} else {
								lined_loop prompt_str buf blen hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							}
						}
					}
				} else {
				if [eq kind "ALT_LEFT"] {
					lined_loop prompt_str buf [find_word_prev buf cur] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
				} else {
				if [eq kind "ALT_RIGHT"] {
					with {blen} = { [byte_len buf] } {
						if [lt cur blen] {
							lined_loop prompt_str buf [find_word_next buf cur] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						} else {
							if [gt [byte_len sugg] 0] {
								with {wn} = { [find_word_next sugg 0] } {
									with {part} = { [substr sugg 0 wn] } {
										with {nbuf} = { [join [list buf part] ""] } {
											lined_loop prompt_str nbuf [byte_len nbuf] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
										}
									}
								}
							} else {
								lined_loop prompt_str buf blen hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							}
						}
					}
				} else {
				if [or [eq kind "HOME"] [eq kind "CTRL_A"]] {
					lined_loop prompt_str buf 0 hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
				} else {
				if [or [eq kind "END"] [eq kind "CTRL_E"]] {
					with {blen} = { [byte_len buf] } {
						if [and [eq cur blen] [gt [byte_len sugg] 0]] {
							with {nbuf} = { [join [list buf sugg] ""] } {
								lined_loop prompt_str nbuf [byte_len nbuf] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
							}
						} else {
							lined_loop prompt_str buf blen hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "CTRL_K"] {
					with {blen} = { [byte_len buf] } {
						with {killed} = { [substr buf cur [- blen cur]] } {
							lined_loop prompt_str [substr buf 0 cur] cur hist hidx saved "edit" "" 0 {} 0 killed fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "CTRL_U"] {
					with {blen} = { [byte_len buf] } {
						with {killed} = { [substr buf 0 cur] } {
							lined_loop prompt_str [substr buf cur [- blen cur]] 0 hist hidx saved "edit" "" 0 {} 0 killed fenv execs cmd_pool
						}
					}
				} else {
				if [or [eq kind "CTRL_W"] [eq kind "ALT_BACKSPACE"]] {
					with {ws blen} = { [find_word_prev buf cur] [byte_len buf] } {
						with {killed} = { [substr buf ws [- cur ws]] } {
							lined_loop prompt_str [join [list [substr buf 0 ws] [substr buf cur [- blen cur]]] ""] ws hist hidx saved "edit" "" 0 {} 0 killed fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "ALT_D"] {
					with {wn blen} = { [find_word_next buf cur] [byte_len buf] } {
						with {killed} = { [substr buf cur [- wn cur]] } {
							lined_loop prompt_str [join [list [substr buf 0 cur] [substr buf wn [- blen wn]]] ""] cur hist hidx saved "edit" "" 0 {} 0 killed fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "CTRL_Y"] {
					with {blen klen} = { [byte_len buf] [byte_len killbuf] } {
						with {nbuf} = { [join [list [substr buf 0 cur] killbuf [substr buf cur [- blen cur]]] ""] } {
							lined_loop prompt_str nbuf [+ cur klen] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "BACKSPACE"] {
					if [gt cur 0] {
						with {blen} = { [byte_len buf] } {
							lined_loop prompt_str [join [list [substr buf 0 [- cur 1]] [substr buf cur [- blen cur]]] ""] [- cur 1] hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					} else {
						lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
					}
				} else {
				if [eq kind "DELETE"] {
					with {blen} = { [byte_len buf] } {
						if [lt cur blen] {
							lined_loop prompt_str [join [list [substr buf 0 cur] [substr buf [+ cur 1] [- blen [+ cur 1]]]] ""] cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						} else {
							lined_loop prompt_str buf cur hist hidx saved "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					}
				} else {
				if [eq kind "CHAR"] {
					with {blen} = { [byte_len buf] } {
						with {nbuf} = { [join [list [substr buf 0 cur] ch [substr buf cur [- blen cur]]] ""] } {
							lined_loop prompt_str nbuf [+ cur [byte_len ch]] hist [length hist] "" "edit" "" 0 {} 0 killbuf fenv execs cmd_pool
						}
					}
				} else {
					lined_loop prompt_str buf cur hist hidx saved mode "" 0 cands csel killbuf fenv execs cmd_pool
				}}}}}}}}}}}}}}}}}}}}}}}}}}}}}
				}
			}
		}
	}
}

func read_line_interactive {prompt_str hist fenv execs |
	if [eq [tty-raw-enter] 1] {
		with {cmd_pool} = { [merge2 [merge2 [builtin_names_list] [collect_fenv_names fenv 0 [length fenv] {}]] execs] } {
			with {r} = { [lined_loop prompt_str "" 0 hist [length hist] "" "edit" "" 0 {} 0 "" fenv execs cmd_pool] } {
				tty-raw-exit
				return r
			}
		}
	} else {
		put prompt_str
		readline
	}
}

# === History Persistence ===

func history_path {|
	with {h} = { [getenv "HOME"] } {
		if [eq h ""] { return "" } else { join [list h "/.xsh/history"] "" }
	}
}

func load_history {|
	with {hp} = { [history_path] } {
		if [eq hp ""] { return {} } else {
			if [file-exists? hp] {
				filter {x | not [eq x ""]} [split [loadfile hp] [chr 10]]
			} else { return {} }
		}
	}
}

func save_history {hist |
	with {h hp} = { [getenv "HOME"] [history_path] } {
		if [eq hp ""] { return "" } else {
			mkdir-p [join [list h "/.xsh"] ""]
			writefile hp [join [list [join hist [chr 10]] [chr 10]] ""]
		}
	}
}

func append_hist {hist line |
	if [eq line ""] { return hist } else {
		with {n} = { [length hist] } {
			if [gt n 0] {
				if [eq [lindex hist [- n 1]] line] {
					return hist
				} else {
					reverse [cons line [reverse hist]]
				}
			} else {
				list line
			}
		}
	}
}

# === Startup, Prompt & REPL Loop ===

func load_stdlib {fenv |
	with {p0 p1 p2} = { [join [list $XSH_SCRIPT_DIR "/stdlib.xsh"] ""] [join [list $XSH_SCRIPT_DIR "/../stdlib.xsh"] ""] [join [list $XSH_SCRIPT_DIR "/../share/xsh/stdlib.xsh"] ""] } {
		if [file-exists? p0] {
			lindex [eval_source [loadfile p0] {} fenv 1] 1
		} else {
			if [file-exists? p1] {
				lindex [eval_source [loadfile p1] {} fenv 1] 1
			} else {
				if [file-exists? p2] {
					lindex [eval_source [loadfile p2] {} fenv 1] 1
				} else {
					return fenv
				}
			}
		}
	}
}

func load_xshrc {fenv |
	with {home} = { [getenv "HOME"] } {
		if [eq home ""] { return fenv } else {
			with {rc} = { [join [list home "/.xshrc"] ""] } {
				if [file-exists? rc] {
					try {
						lindex [eval_source [loadfile rc] {} fenv 0] 1
					} { err |
						puts [join [list "xshrc error: " err] ""]
						return fenv
					}
				} else { return fenv }
			}
		}
	}
}

func short_cwd {|
	with {d h} = { [cwd] [getenv "HOME"] } {
		if [eq h ""] { return d } else {
			if [eq d h] { return "~" } else {
				if [starts_with d [join [list h "/"] ""]] {
					with {hl dl} = { [byte_len h] [byte_len d] } {
						join [list "~" [substr d hl [- dl hl]]] ""
					}
				} else { return d }
			}
		}
	}
}

func parent_dir_of {d |
	with {sl} = { [last_slash d] } {
		if [lt sl 1] { return "" } else { substr d 0 sl }
	}
}

func git_branch_loop {dir depth |
	if [or [eq dir ""] [eq depth 0]] { return "" } else {
		with {hf} = { [join [list dir "/.git/HEAD"] ""] } {
			if [file-exists? hf] {
				with {txt} = { [trimRight [loadfile hf]] } {
					if [starts_with txt "ref: refs/heads/"] {
						substr txt 16 [- [byte_len txt] 16]
					} else {
						if [gt [byte_len txt] 7] { substr txt 0 7 } else { return txt }
					}
				}
			} else {
				git_branch_loop [parent_dir_of dir] [- depth 1]
			}
		}
	}
}

func compute_prompt {fenv |
	with {plu esc} = { [env_get fenv "__prompt__" 0] [chr 27] } {
		if [eq [lindex plu 0] 1] {
			try {
				lindex [apply_closure [lindex plu 1] {} fenv] 0
			} { err |
				join [list esc "[1;34m" [short_cwd] esc "[0m " esc "[32m❯" esc "[0m "] ""
			}
		} else {
			with {rc dir br} = { [last-exit-code] [short_cwd] [git_branch_loop [cwd] 8] } {
				with {br_str} = { [if [eq br ""] { return "" } else { join [list " " esc "[32m(" br ")" esc "[0m"] "" }] } {
					if [eq rc 0] {
						join [list esc "[1;34m" dir esc "[0m" br_str " " esc "[32m❯" esc "[0m "] ""
					} else {
						join [list esc "[1;34m" dir esc "[0m" br_str " " esc "[1;31m[" rc "] ❯" esc "[0m "] ""
					}
				}
			}
		}
	}
}

func read_full_stmt {is_tty pstr acc hist fenv execs |
	with {pr} = { [if [eq acc ""] { return pstr } else { return "... » " }] } {
		with {rl} = { [if [eq is_tty 1] { read_line_interactive pr hist fenv execs } else { readline }] } {
			if [eq [lindex rl 0] 0] {
				if [eq acc ""] { list 0 "" } else { list 1 acc }
			} else {
				with {line} = { [lindex rl 1] } {
					with {combined} = { [if [eq acc ""] { return line } else { join [list acc [chr 10] line] "" }] } {
						if [eq combined ""] {
							list 1 ""
						} else {
							if [is_unbalanced combined] {
								read_full_stmt is_tty pstr combined hist fenv execs
							} else {
								list 1 combined
							}
						}
					}
				}
			}
		}
	}
}

func repl_loop {is_tty fenv hist execs |
	with {pstr} = { [if [eq is_tty 1] { compute_prompt fenv } else { return "" }] } {
		with {rd} = { [read_full_stmt is_tty pstr "" hist fenv execs] } {
			if [eq [lindex rd 0] 0] {
				return fenv
			} else {
				with {code} = { [lindex rd 1] } {
					if [eq code ""] {
						repl_loop is_tty fenv hist execs
					} else {
						with {nhist} = { [if [eq is_tty 1] { with {nh} = { [append_hist hist code] } { save_history nh; return nh } } else { return hist }] } {
							with {res} = { [try {
								eval_source code {} fenv 0
							} { err |
								puts [join [list "xsh: " err] ""]
								list "__silent__" fenv
							}] } {
								maybe_print_val [lindex res 0]
								repl_loop is_tty [lindex res 1] nhist execs
							}
						}
					}
				}
			}
		}
	}
}

with {args fenv0} = { [argv] [load_stdlib {}] } {
	if [empty? args] {
		with {is_tty fenv1} = { [isatty?] [load_xshrc fenv0] } {
			if [eq is_tty 1] {
				repl_loop 1 fenv1 [load_history] [path-execs]
			} else {
				repl_loop 0 fenv1 {} {}
			}
		}
	} else {
		if [eq [lindex args 0] "-c"] {
			with {res} = { [eval_source [lindex args 1] {} fenv0 0] } {
				maybe_print_val [lindex res 0]
			}
		} else {
			with {rp} = { [realpath [lindex args 0]] } {
				if [eq [lindex rp 0] 0] {
					puts [join [list "resolve XSH script path: " [lindex args 0]] ""]
					exit 1
				} else {
					set "XSH_SCRIPT_DIR" [lindex rp 2]
					with {src} = { [loadfile [lindex rp 1]] } {
						eval_source src {} fenv0 0
					}
				}
			}
		}
	}
}
