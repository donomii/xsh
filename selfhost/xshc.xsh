# xshc.xsh — Self-hosting XSH -> C11 native compiler written in XSH
# Targets xsh/compiler/runtime/xsh_rt.h with per-function arenas & self-tail loops.

# === Character & String Utilities ===

func is_space {c |
	if [eq c 32] { return 1 } else {
		if [eq c 9] { return 1 } else {
			if [eq c 13] { return 1 } else { return 0 }
		}
	}
}

func is_digit {c |
	if [gt c 47] {
		if [lt c 58] { return 1 } else { return 0 }
	} else { return 0 }
}

func is_ident_char {c |
	if [gt c 96] {
		if [lt c 123] { return 1 } else { return 0 }
	} else {
		if [gt c 64] {
			if [lt c 91] { return 1 } else { return 0 }
		} else {
			if [is_digit c] { return 1 } else {
				if [eq c 95] { return 1 } else { return 0 }
			}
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

func is_int_digits {s i n |
	if [eq i n] { return 1 } else {
		if [is_digit [ord [substr s i 1]]] {
			is_int_digits s [+ i 1] n
		} else { return 0 }
	}
}

func is_int_lit {s |
	with {n} = { [length s] } {
		if [eq n 0] { return 0 } else {
			if [eq [ord [substr s 0 1]] 45] {
				if [gt n 1] { is_int_digits s 1 n } else { return 0 }
			} else {
				is_int_digits s 0 n
			}
		}
	}
}

func mangle_loop {s i n acc |
	if [eq i n] {
		join [reverse acc] ""
	} else {
		with {ch} = { [substr s i 1] } {
			with {c} = { [ord ch] } {
				if [is_ident_char c] {
					mangle_loop s [+ i 1] n [cons ch acc]
				} else {
					mangle_loop s [+ i 1] n [cons [join [list "_" c "_"] ""] acc]
				}
			}
		}
	}
}

func c_ident {s |
	mangle_loop s 0 [length s] {}
}

func c_escape_loop {s i acc |
	with {ch} = { [substr s i 1] } {
		if [eq ch ""] {
			join [list [chr 34] [join [reverse acc] ""] [chr 34]] ""
		} else {
			with {c} = { [ord ch] } {
				if [eq c 92] {
					c_escape_loop s [+ i 1] [cons [join [list [chr 92] [chr 92]] ""] acc]
				} else {
					if [eq c 34] {
						c_escape_loop s [+ i 1] [cons [join [list [chr 92] [chr 34]] ""] acc]
					} else {
						if [eq c 10] {
							c_escape_loop s [+ i 1] [cons [join [list [chr 92] "n"] ""] acc]
						} else {
							if [eq c 13] {
								c_escape_loop s [+ i 1] [cons [join [list [chr 92] "r"] ""] acc]
							} else {
								if [eq c 9] {
									c_escape_loop s [+ i 1] [cons [join [list [chr 92] "t"] ""] acc]
								} else {
									c_escape_loop s [+ i 1] [cons ch acc]
								}
							}
						}
					}
				}
			}
		}
	}
}

func c_str {s |
	c_escape_loop s 0 {}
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

# Returns up to 500 tokens and the position after them.
func lex_loop {src pos acc |
	with {ch} = { [if [eq [length acc] 500] { id "" } else { substr src pos 1 }] } {
		if [eq ch ""] {
			list [reverse acc] pos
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

func lex_groups {src pos groups |
	if [eq [substr src pos 1] ""] { reverse groups } else {
		with {r} = { [lex_loop src pos {}] } { lex_groups src [lindex r 1] [cons [lindex r 0] groups] }
	}
}

# Tokens are kept in groups of 500, because adding to a list copies it.
func lex {src |
	lex_groups src 0 {}
}

func token_count {toks |
	with {n} = { [length toks] } {
		if [eq n 0] { return 0 } else { + [* 500 [- n 1]] [length [lindex toks [- n 1]]] }
	}
}

func token_at {toks pos |
	with {g} = { [/ pos 500] } { lindex [lindex toks g] [- pos [* 500 g]] }
}

# === Parser ===

func skip_nls {toks pos n |
	if [eq pos n] { return pos } else {
		if [eq [lindex [token_at toks pos] 0] "NL"] {
			skip_nls toks [+ pos 1] n
		} else { return pos }
	}
}

func parse_expr {toks pos n |
	with {tk} = { [token_at toks pos] } {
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
		with {k} = { [lindex [token_at toks pos] 0] } {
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
		with {k} = { [lindex [token_at toks pos] 0] } {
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
			if [eq [lindex [token_at toks p] 0] end_tok] {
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

# === AST Helpers ===

func list_has {xs item i |
	if [eq i [length xs]] { return 0 } else {
		if [eq [lindex xs i] item] { return 1 } else {
			list_has xs item [+ i 1]
		}
	}
}

func env_lookup {env name i |
	if [eq i [length env]] { return "" } else {
		with {entry} = { [lindex env i] } {
			if [eq [lindex entry 0] name] {
				return [lindex entry 1]
			} else {
				env_lookup env name [+ i 1]
			}
		}
	}
}

func params_to_env {params i n acc |
	if [eq i n] {
		reverse acc
	} else {
		with {p} = { [lindex params i] } {
			params_to_env params [+ i 1] n [cons [list p [join [list "v_" [c_ident p]] ""]] acc]
		}
	}
}

func lookup_func {funcs name i |
	if [eq i [length funcs]] { return -1 } else {
		with {f} = { [lindex funcs i] } {
			if [eq [lindex f 0] name] {
				return [lindex f 1]
			} else {
				lookup_func funcs name [+ i 1]
			}
		}
	}
}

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

func is_lambda_block {stmts |
	if [empty? stmts] { return 0 } else { gt [find_pipe_idx [lindex stmts 0] 0 [length [lindex stmts 0]]] -1 }
}

# Whether a word names a variable in scope or a function of the program.
func is_bound {name env funcs |
	or [not [eq [env_lookup env name 0] ""]] [not [eq [lookup_func funcs name 0] -1]]
}

func names_in_node {acc node |
	with {k v} = { [lindex node 0] [lindex node 1] } {
		if [eq k "sym"] { cons v acc } else {
			if [eq k "sub"] { fold {a n | names_in_node a n} acc v } else {
				if [eq k "block"] { names_in_stmts acc v } else { return acc }
			}
		}
	}
}

func names_in_stmts {acc stmts |
	fold {a items | fold {b n | names_in_node b n} a items} acc stmts
}

# The outer variables a lambda uses, as {name expression} pairs. Their values are copied into the lambda when it is made.
func captured_vars {env used params i acc |
	if [eq i [length env]] {
		reverse acc
	} else {
		with {name} = { [lindex [lindex env i] 0] } {
			if [and [list_has used name 0] [and [not [list_has params name 0]] [eq [env_lookup acc name 0] ""]]] {
				captured_vars env used params [+ i 1] [cons [lindex env i] acc]
			} else {
				captured_vars env used params [+ i 1] acc
			}
		}
	}
}

func captures_to_env {caps array i acc |
	if [eq i [length caps]] { return acc } else {
		captures_to_env caps array [+ i 1] [cons [list [lindex [lindex caps i] 0] [join [list array "[" i "]"] ""]] acc]
	}
}

# Parameter names without the "..." that marks a varargs tail.
func value_params {params |
	filter {p | not [eq p "..."]} params
}

# The arity, variadic and bare-ellipsis fields of a closure.
func closure_shape {params |
	with {n variadic} = { [length [value_params params]] [list_has params "..." 0] } {
		join [list n ", " variadic ", " [if [eq n 0] { return variadic } else { return 0 }]] ""
	}
}

func argv_args {i n suffix acc |
	if [eq i n] {
		join [reverse acc] ""
	} else {
		argv_args [+ i 1] n suffix [cons [join [list ", argv[" i "]" suffix] ""] acc]
	}
}

func split_lambda_block {stmts |
	if [empty? stmts] {
		list {} {}
	} else {
		with {first rest} = { [lindex stmts 0] [lrange stmts 1 end] } {
			with {pi} = { [find_pipe_idx first 0 [length first]] } {
				if [eq pi -1] {
					list {} stmts
				} else {
					with {pitems bfirst} = { [lrange first 0 pi] [lrange first [+ pi 1] end] } {
						with {params} = { [extract_sym_names pitems 0 [length pitems] {}] } {
							if [empty? bfirst] {
								list params rest
							} else {
								list params [cons bfirst rest]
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

# === Code Generator ===
# State is threaded as {chunks next_id lambdas}: the lines of the function being written
# and the text of the finished lambda functions, both reversed.

func emit_line {st line |
	list [cons [join [list line [chr 10]] ""] [lindex st 0]] [lindex st 1] [lindex st 2]
}

func state_text {st | join [reverse [lindex st 0]] "" }

# A state for writing another function, with no lines yet.
func nested_state {st | list {} [lindex st 1] [lindex st 2] }

func add_function {outer inner |
	list [cons [state_text inner] [lindex outer 0]] [lindex inner 1] [lindex inner 2]
}

func add_lambda {outer inner |
	list [lindex outer 0] [lindex inner 1] [cons [state_text inner] [lindex inner 2]]
}

func fresh_tmp {st pfx |
	with {nid} = { [lindex st 1] } {
		list [join [list "_" pfx "_" nid] ""] [list [lindex st 0] [+ nid 1] [lindex st 2]]
	}
}

func is_named_builtin {name |
	list_has {"+" "-" "*" "/" "+." "-." "*." "/." "gt" "lt" "gt." "lt." "eq" "nand" "puts" "put" "format" "dump" "set" "list" "cons" "empty?" "length" "lindex" "lset" "lrange" "split" "join" "chr" "ord" "substr" "trimRight" "glob" "files" "loadfile" "writefile" "argv" "readline" "getenv" "exec-cmd" "try-exec-cmd" "realpath" "file-exists?" "isatty?" "tty-raw-enter" "tty-raw-exit" "tty-size" "tty-read-key" "tty-write" "path-execs" "list-dirs" "mkdir-p" "pipe-exec" "pipe" "map" "filter" "fold" "cd" ".." "cwd" "pwd" "dirs" "clear" "now" "hostname" "user" "last-exit-code" "sleep" "exit" "typeof" "run" "background" "jobs" "wait" "follow" "kill" "stop" "cont" "bg" "fg"} name 0
}

func emit_expr_list {items i n env funcs cur_fn mode st acc_vars |
	if [eq i n] {
		list [reverse acc_vars] st
	} else {
		with {r} = { [emit_expr [lindex items i] env funcs cur_fn 0 st] } {
			emit_expr_list items [+ i 1] n env funcs cur_fn mode [lindex r 1] [cons [lindex r 0] acc_vars]
		}
	}
}

func emit_err_check {st cur_fn |
	if [eq cur_fn ""] {
		emit_line st "    if (ctx->pending_err) goto xsh_main_err;"
	} else {
		if [eq cur_fn "{try}"] {
			emit_line st "    if (ctx->pending_err) xsh_raise_pending(ctx);"
		} else {
			emit_line st "    if (ctx->pending_err) { xarena_finish_err(ctx, &_caller_arena); return xval_void(); }"
		}
	}
}

func emit_arr_assigns {arr vars i n st |
	if [eq i n] { return st } else {
		emit_arr_assigns arr vars [+ i 1] n [emit_line st [join [list "    " arr "[" i "] = " [lindex vars i] ";"] ""]]
	}
}

func emit_list_literal {blk env funcs cur_fn st |
	with {elems} = { [flatten_block blk] } {
		with {n} = { [length elems] } {
			if [eq n 0] {
				list "xval_from_xlist((XList){NULL, 0})" st
			} else {
				with {er} = { [emit_expr_list elems 0 n env funcs cur_fn 0 st {}] } {
					with {vars st1} = { [lindex er 0] [lindex er 1] } {
						with {ar} = { [fresh_tmp st1 "la"] } {
							with {arr st2} = { [lindex ar 0] [lindex ar 1] } {
								with {st3} = { [emit_line st2 [join [list "    XVal * restrict " arr " = (XVal *)xarena_alloc(&ctx->arena, " n " * sizeof(XVal));"] ""]] } {
									with {st4} = { [emit_arr_assigns arr vars 0 n st3] } {
										list [join [list "xval_from_xlist((XList){" arr ", " n "u})"] ""] st4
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

func emit_params {names i n st |
	if [eq i n] { return st } else {
		emit_params names [+ i 1] n [emit_line st [join [list "    XVal v_" [c_ident [lindex names i]] " = argv[" i "];"] ""]]
	}
}

# A lambda becomes a C function and a closure value holding copies of the outer variables it uses.
func emit_lambda {parts env funcs st |
	with {params body nr} = { [lindex parts 0] [lindex parts 1] [fresh_tmp st "lambda"] } {
		with {names caps fn outer} = { [value_params params] [captured_vars env [names_in_stmts {} body] params 0 {}] [lindex nr 0] [lindex nr 1] } {
			with {fields s1} = { [join [list fn ", " [closure_shape params] ", " [length caps] ", " [c_str [join params " "]] ", "] ""] [emit_line [nested_state outer] [join [list "static XVal " fn "(XCtx * restrict ctx, XClosure * restrict clos, uint8_t mode, int argc, const XVal * restrict argv) {"] ""]] } {
				with {inner_env s2} = { [params_to_env names 0 [length names] [captures_to_env caps "clos->caps" 0 {}]] [emit_params names 0 [length names] s1] } {
					with {inner} = { [emit_frame body inner_env funcs "{lambda}" names s2] } {
						if [empty? caps] {
							list [join [list "xval_from_closure(&" fn "_value)"] ""] [add_lambda outer [emit_line inner [join [list "static XClosure " fn "_value = {" fields "NULL};"] ""]]]
						} else {
							emit_closure_value fn fields caps [add_lambda outer inner]
						}
					}
				}
			}
		}
	}
}

func emit_closure_value {fn fields caps st |
	with {vals n} = { [map {c | lindex c 1} caps] [length caps] } {
		with {s1} = { [emit_line st [join [list "    XVal *" fn "_caps = (XVal *)xarena_alloc(&ctx->arena, " n " * sizeof(XVal));"] ""]] } {
			with {s2} = { [emit_arr_assigns [join [list fn "_caps"] ""] vals 0 n s1] } {
				with {s3} = { [emit_line s2 [join [list "    XClosure *" fn "_value = (XClosure *)xarena_alloc(&ctx->arena, sizeof(XClosure));"] ""]] } {
					list [join [list "xval_from_closure(" fn "_value)"] ""] [emit_line s3 [join [list "    *" fn "_value = (XClosure){" fields fn "_caps};"] ""]]
				}
			}
		}
	}
}

# A call gets its own arena; the result is copied to the caller's arena and the call's arena is released.
func emit_frame {body env funcs cur_fn params st |
	with {s1} = { [emit_line st "    XArena _caller_arena = ctx->arena;"] } {
		with {s2} = { [emit_line s1 "    ctx->arena = (XArena){0};"] } {
			with {s3} = { [emit_line s2 "    for (;;) {"] } {
				with {s4} = { [emit_tail_block body env funcs cur_fn 0 params s3] } {
					with {s5} = { [emit_line s4 "    }"] } {
						emit_line s5 "}"
					}
				}
			}
		}
	}
}

func emit_expr {node env funcs cur_fn mode st |
	with {k v} = { [lindex node 0] [lindex node 1] } {
		if [eq k "str"] {
			with {cs} = { [c_str v] } {
				list [join [list "xval_str_static(" cs ", (uint32_t)(sizeof(" cs ") - 1))"] ""] st
			}
		} else {
			if [eq k "sym"] {
				with {cvar} = { [env_lookup env v 0] } {
					if [eq cvar ""] {
						if [gt [length v] 1] {
							if [eq [ord [substr v 0 1]] 36] {
								with {ename} = { [substr v 1 [- [length v] 1]] } {
									with {tr} = { [fresh_tmp st "ev"] } {
										with {tv st1} = { [lindex tr 0] [lindex tr 1] } {
											with {st2} = { [emit_line st1 [join [list "    XVal " tv " = xval_from_xstr(xsh_getenv_req(ctx, " [c_str ename] ", ((XLoc){\"\", 0, 0})));"] ""]] } {
												list tv [emit_err_check st2 cur_fn]
											}
										}
									}
								}
							} else {
								if [is_int_lit v] {
									list [join [list "xval_int((int64_t)" v "LL)"] ""] st
								} else {
									with {cs} = { [c_str v] } {
										list [join [list "xval_sym_static(" cs ", (uint32_t)(sizeof(" cs ") - 1))"] ""] st
									}
								}
							}
						} else {
							if [is_int_lit v] {
								list [join [list "xval_int((int64_t)" v "LL)"] ""] st
							} else {
								with {cs} = { [c_str v] } {
									list [join [list "xval_sym_static(" cs ", (uint32_t)(sizeof(" cs ") - 1))"] ""] st
								}
							}
						}
					} else {
						list cvar st
					}
				}
			} else {
				if [eq k "block"] {
					if [is_lambda_block v] {
						emit_lambda [split_lambda_block v] env funcs st
					} else {
						emit_list_literal node env funcs cur_fn st
					}
				} else {
					if [eq k "sub"] {
						emit_call_items v env funcs cur_fn 0 0 {} st
					} else {
						list "xval_void()" st
					}
				}
			}
		}
	}
}

func emit_stmts_assign {stmts i n dest env funcs cur_fn mode st |
	if [eq i n] { return st } else {
		with {r} = { [emit_call_items [lindex stmts i] env funcs cur_fn mode 0 {} st] } {
			with {val st1} = { [lindex r 0] [lindex r 1] } {
				if [eq [+ i 1] n] {
					emit_line st1 [join [list "    " dest " = " val ";"] ""]
				} else {
					emit_stmts_assign stmts [+ i 1] n dest env funcs cur_fn mode [emit_line st1 [join [list "    (void)" val ";"] ""]]
				}
			}
		}
	}
}

func emit_with_binds {names vals i n env st |
	if [eq i n] {
		list env st
	} else {
		with {nm} = { [lindex names i] } {
			with {vr} = { [fresh_tmp st "lv"] } {
				with {cv st1} = { [lindex vr 0] [lindex vr 1] } {
					with {st2} = { [emit_line st1 [join [list "    XVal " cv " = " [lindex vals i] ";"] ""]] } {
						emit_with_binds names vals [+ i 1] n [cons [list nm cv] env] st2
					}
				}
			}
		}
	}
}

func emit_call_args_str {vars i n acc |
	if [eq i n] {
		join [reverse acc] ", "
	} else {
		emit_call_args_str vars [+ i 1] n [cons [lindex vars i] acc]
	}
}

func emit_tco_tmps {vars i n st acc |
	if [eq i n] {
		list [reverse acc] st
	} else {
		with {tr} = { [fresh_tmp st "tc"] } {
			with {tv st1} = { [lindex tr 0] [lindex tr 1] } {
				emit_tco_tmps vars [+ i 1] n [emit_line st1 [join [list "    XVal " tv " = " [lindex vars i] ";"] ""]] [cons tv acc]
			}
		}
	}
}

func emit_tco_assigns {params tmps i n st |
	if [eq i n] { return st } else {
		emit_tco_assigns params tmps [+ i 1] n [emit_line st [join [list "    v_" [c_ident [lindex params i]] " = " [lindex tmps i] ";"] ""]]
	}
}

func emit_tco_live_in {params i n st |
	if [eq i n] { return st } else {
		emit_tco_live_in params [+ i 1] n [emit_line st [join [list "        _live[" i "] = v_" [c_ident [lindex params i]] ";"] ""]]
	}
}

func emit_tco_live_out {params i n st |
	if [eq i n] { return st } else {
		emit_tco_live_out params [+ i 1] n [emit_line st [join [list "        v_" [c_ident [lindex params i]] " = _live[" i "];"] ""]]
	}
}

func emit_call_items {items env funcs cur_fn mode is_tail cur_params st |
	if [empty? items] {
		list "xval_void()" st
	} else {
		with {head rest} = { [lindex items 0] [lrange items 1 end] } {
			with {hk hv} = { [lindex head 0] [lindex head 1] } {
				if [eq hk "sym"] {
					if [eq hv "func"] {
						list "xval_void()" st
					} else {
						if [eq hv "return"] {
							if [empty? rest] {
								list "xval_void()" st
							} else {
								emit_expr [lindex rest 0] env funcs cur_fn 0 st
							}
						} else {
							if [eq hv "id"] {
								if [empty? rest] {
									list "xval_void()" st
								} else {
									emit_expr [lindex rest 0] env funcs cur_fn 0 st
								}
							} else {
								if [eq hv "if"] {
									emit_if rest env funcs cur_fn mode is_tail cur_params st
								} else {
									if [eq hv "when"] {
										emit_when rest env funcs cur_fn mode st
									} else {
										if [eq hv "with"] {
											emit_with rest env funcs cur_fn mode is_tail cur_params st
										} else {
											if [eq hv "try"] {
												emit_try rest env funcs cur_fn mode st
											} else {
												if [eq hv "foreach"] {
												emit_foreach rest env funcs cur_fn mode st
											} else {
												if [eq hv "seq"] {
													emit_seq rest 0 [length rest] env funcs cur_fn mode st
												} else {
													if [is_bound hv env funcs] {
														emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
													} else {
													if [eq hv "range"] {
														emit_range rest env funcs cur_fn st
													} else {
													if [eq hv "reverse"] {
														emit_reverse rest env funcs cur_fn st
													} else {
													if [eq hv "and"] {
														emit_logic_and rest env funcs cur_fn st
													} else {
													if [eq hv "or"] {
														emit_logic_or rest env funcs cur_fn st
													} else {
													if [eq hv "not"] {
														emit_logic_not rest env funcs cur_fn st
													} else {
													if [eq hv "fold"] {
														emit_fold head rest env funcs cur_fn mode st
													} else {
														emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
													}}}}}}}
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
						emit_expr head env funcs cur_fn 0 st
					} else {
						emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
					}
				}
			}
		}
	}
}

func is_builtin_eq_condition {node env funcs |
	if [eq [lindex node 0] "sub"] {
		with {items} = { [lindex node 1] } {
			if [eq [length items] 3] {
				and [eq [lindex items 0] {sym eq}] [not [is_bound "eq" env funcs]]
			} else { id 0 }
		}
	} else { id 0 }
}

func emit_condition {node keyword env funcs cur_fn st |
	if [is_builtin_eq_condition node env funcs] {
		with {args} = { [emit_expr_list [lrange [lindex node 1] 1 end] 0 2 env funcs cur_fn 0 st {}] } {
			with {array} = { [emit_arg_array [lindex args 0] 2 [lindex args 1]] } {
				with {name} = { [lindex array 0] } {
					list [join [list "xsh_vals_equal(ctx, " name "[0], " name "[1])"] ""] [lindex array 1]
				}
			}
		}
	} else {
		with {r} = { [emit_expr node env funcs cur_fn 0 st] } {
			list [join [list "xsh_val_to_int64(ctx, " [lindex r 0] ", ((XLoc){\"\", 0, 0}), " [c_str keyword] ") != 0"] ""] [lindex r 1]
		}
	}
}

func emit_if {rest env funcs cur_fn mode is_tail cur_params st |
	with {cr} = { [emit_condition [lindex rest 0] "if" env funcs cur_fn st] } {
		with {cv st1} = { [lindex cr 0] [lindex cr 1] } {
			with {then_stmts} = { [lindex [lindex rest 1] 1] } {
				with {has_else} = { [gt [length rest] 3] } {
					with {else_stmts} = { [if has_else { lindex [lindex rest 3] 1 } else { return {} }] } {
						if [eq is_tail 1] {
							with {st2} = { [emit_line st1 [join [list "    if (" cv ") {"] ""]] } {
								with {st3} = { [emit_tail_block then_stmts env funcs cur_fn mode cur_params st2] } {
									with {st4} = { [emit_line st3 "    } else {"] } {
										with {st5} = { [emit_tail_block else_stmts env funcs cur_fn mode cur_params st4] } {
											list "__TAIL__" [emit_line st5 "    }"]
										}
									}
								}
							}
						} else {
							with {rr} = { [fresh_tmp st1 "ifr"] } {
								with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
									with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xval_void();"] ""]] } {
									with {st4} = { [emit_line st3 [join [list "    if (" cv ") {"] ""]] } {
											with {st5} = { [emit_stmts_assign then_stmts 0 [length then_stmts] rv env funcs cur_fn mode st4] } {
												with {st6} = { [emit_line st5 "    } else {"] } {
													with {st7} = { [emit_stmts_assign else_stmts 0 [length else_stmts] rv env funcs cur_fn mode st6] } {
														list rv [emit_line st7 "    }"]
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

func emit_when {rest env funcs cur_fn mode st |
	with {cr} = { [emit_condition [lindex rest 0] "when" env funcs cur_fn st] } {
		with {cv st1} = { [lindex cr 0] [lindex cr 1] } {
			with {body_stmts} = { [lindex [lindex rest 1] 1] } {
				with {rr} = { [fresh_tmp st1 "wr"] } {
					with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
						with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xval_void();"] ""]] } {
							with {st4} = { [emit_line st3 [join [list "    if (" cv ") {"] ""]] } {
								with {st5} = { [emit_stmts_assign body_stmts 0 [length body_stmts] rv env funcs cur_fn mode st4] } {
									list rv [emit_line st5 "    }"]
								}
							}
						}
					}
				}
			}
		}
	}
}

func emit_with {rest env funcs cur_fn mode is_tail cur_params st |
	with {var_nodes val_nodes body_stmts} = { [flatten_block [lindex rest 0]] [flatten_block [lindex rest 2]] [lindex [lindex rest 3] 1] } {
		with {names} = { [extract_sym_names var_nodes 0 [length var_nodes] {}] } {
			with {er} = { [emit_expr_list val_nodes 0 [length val_nodes] env funcs cur_fn 0 st {}] } {
				with {vals st1} = { [lindex er 0] [lindex er 1] } {
					if [eq is_tail 1] {
						with {st2} = { [emit_line st1 "    {"] } {
							with {br} = { [emit_with_binds names vals 0 [length names] env st2] } {
								with {env2 st3} = { [lindex br 0] [lindex br 1] } {
									with {st4} = { [emit_tail_block body_stmts env2 funcs cur_fn mode cur_params st3] } {
										list "__TAIL__" [emit_line st4 "    }"]
									}
								}
							}
						}
					} else {
						with {rr} = { [fresh_tmp st1 "wres"] } {
							with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
								with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xval_void();"] ""]] } {
									with {st4} = { [emit_line st3 "    {"] } {
										with {br} = { [emit_with_binds names vals 0 [length names] env st4] } {
											with {env2 st5} = { [lindex br 0] [lindex br 1] } {
												with {st6} = { [emit_stmts_assign body_stmts 0 [length body_stmts] rv env2 funcs cur_fn mode st5] } {
													list rv [emit_line st6 "    }"]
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

func emit_try {rest env funcs cur_fn mode st |
	with {body_stmts hparts} = { [lindex [lindex rest 0] 1] [split_lambda_block [lindex [lindex rest 1] 1]] } {
		with {err_nm hstmts} = { [lindex [lindex hparts 0] 0] [lindex hparts 1] } {
			with {t0} = { [fresh_tmp st "tr"] } {
				with {tr st1} = { [lindex t0 0] [lindex t0 1] } {
					with {t1} = { [fresh_tmp st1 "jb"] } {
						with {jb st2} = { [lindex t1 0] [lindex t1 1] } {
							with {t2} = { [fresh_tmp st2 "ta"] } {
								with {ta st3} = { [lindex t2 0] [lindex t2 1] } {
									with {t3} = { [fresh_tmp st3 "lv"] } {
										with {ecv st4} = { [lindex t3 0] [lindex t3 1] } {
											with {s1} = { [emit_line st4 [join [list "    XVal " tr " = xval_void();"] ""]] } {
												with {s2} = { [emit_line s1 "    {"] } {
													with {s3} = { [emit_line s2 [join [list "        jmp_buf *" jb "_prev = ctx->raise_jmp;"] ""]] } {
														with {s4} = { [emit_line s3 [join [list "        jmp_buf " jb ";"] ""]] } {
															with {s5} = { [emit_line s4 [join [list "        XArena " ta " = ctx->arena;"] ""]] } {
																with {s6} = { [emit_line s5 "        ctx->arena = (XArena){0};"] } {
																	with {s7} = { [emit_line s6 [join [list "        ctx->raise_jmp = &" jb ";"] ""]] } {
																		with {s8} = { [emit_line s7 [join [list "        if (setjmp(" jb ") == 0) {"] ""]] } {
																			with {s9} = { [emit_stmts_assign body_stmts 0 [length body_stmts] tr env funcs "{try}" mode s8] } {
																				with {s10} = { [emit_line s9 [join [list "            if (ctx->pending_err) { ctx->raise_msg = ctx->pending_err->msg ? ctx->pending_err->msg : \"error\"; ctx->pending_err = NULL; longjmp(" jb ", 1); }"] ""]] } {
																					with {s11} = { [emit_line s10 [join [list "            ctx->raise_jmp = " jb "_prev;"] ""]] } {
																						with {s12} = { [emit_line s11 [join [list "            " tr " = xarena_finish_val(ctx, &" ta ", " tr ");"] ""]] } {
																							with {s13} = { [emit_line s12 "        } else {"] } {
																								with {s14} = { [emit_line s13 [join [list "            ctx->raise_jmp = " jb "_prev;"] ""]] } {
																									with {s15} = { [emit_line s14 "            const char *_emsg = ctx->raise_msg ? ctx->raise_msg : \"error\";"] } {
																										with {s16} = { [emit_line s15 [join [list "            XVal " ecv " = xval_from_xstr((XStr){xarena_strdup(&" ta ", _emsg, strlen(_emsg)), (uint32_t)strlen(_emsg), 0});"] ""]] } {
																											with {s17} = { [emit_line s16 "            ctx->pending_err = NULL;"] } {
																												with {s18} = { [emit_line s17 "            xarena_trash_arena(&ctx->arena);"] } {
																													with {s19} = { [emit_line s18 [join [list "            ctx->arena = " ta ";"] ""]] } {
																														with {s20} = { [emit_line s19 "            xsh_set_last_exit_code(1);"] } {
																															with {s21} = { [emit_stmts_assign hstmts 0 [length hstmts] tr [cons [list err_nm ecv] env] funcs cur_fn mode s20] } {
																																with {s22} = { [emit_line s21 "        }"] } {
																																	list tr [emit_line s22 "    }"]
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
}

func emit_foreach {rest env funcs cur_fn mode st |
	with {vname lst_node body_stmts} = { [lindex [lindex rest 0] 1] [lindex rest 1] [lindex [lindex rest 2] 1] } {
		with {lr} = { [emit_expr lst_node env funcs cur_fn 0 st] } {
			with {lv st1} = { [lindex lr 0] [lindex lr 1] } {
				with {tr1} = { [fresh_tmp st1 "fl"] } {
					with {fl st2} = { [lindex tr1 0] [lindex tr1 1] } {
						with {tr2} = { [fresh_tmp st2 "fi"] } {
							with {fi st3} = { [lindex tr2 0] [lindex tr2 1] } {
								with {tr3} = { [fresh_tmp st3 "fr"] } {
									with {fr st4} = { [lindex tr3 0] [lindex tr3 1] } {
										with {tr4} = { [fresh_tmp st4 "lv"] } {
											with {lcv st5} = { [lindex tr4 0] [lindex tr4 1] } {
												with {st6} = { [emit_line st5 [join [list "    XVal " fr " = xval_void();"] ""]] } {
													with {st7} = { [emit_line st6 "    {"] } {
														with {st8} = { [emit_line st7 [join [list "        const XList " fl " = xsh_val_to_xlist(ctx, " lv ", ((XLoc){\"\", 0, 0}), \"foreach\");"] ""]] } {
															with {st9} = { [emit_line st8 [join [list "        const XVal * restrict " fl "_it = " fl ".items;"] ""]] } {
																with {st10} = { [emit_line st9 [join [list "        for (uint32_t " fi " = 0; " fi " < " fl ".len; " fi "++) {"] ""]] } {
																	with {st11} = { [emit_line st10 [join [list "            XVal " lcv " = " fl "_it[" fi "];"] ""]] } {
																		with {st12} = { [emit_stmts_assign body_stmts 0 [length body_stmts] fr [cons [list vname lcv] env] funcs cur_fn mode st11] } {
																			with {st13} = { [emit_line st12 "            if (ctx->pending_err) break;"] } {
																				with {st14} = { [emit_line st13 "        }"] } {
																					list fr [emit_line st14 "    }"]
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
				}
			}
		}
	}
}

func emit_seq {rest i n env funcs cur_fn mode st |
	if [eq n 0] {
		list "xval_void()" st
	} else {
		with {r} = { [emit_expr [lindex rest i] env funcs cur_fn mode st] } {
			if [eq [+ i 1] n] {
				return r
			} else {
				emit_seq rest [+ i 1] n env funcs cur_fn mode [emit_line [lindex r 1] [join [list "    (void)" [lindex r 0] ";"] ""]]
			}
		}
	}
}

func emit_range {rest env funcs cur_fn st |
	with {er} = { [emit_expr_list rest 0 [length rest] env funcs cur_fn 0 st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "rg"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xval_from_xintlist(xsh_range_loop(ctx, xsh_val_to_int64(ctx, " [lindex vars 0] ", ((XLoc){\"\", 0, 0}), \"range\"), xsh_val_to_int64(ctx, " [lindex vars 1] ", ((XLoc){\"\", 0, 0}), \"range\"), xsh_val_to_int64(ctx, " [lindex vars 2] ", ((XLoc){\"\", 0, 0}), \"range\"), ((XLoc){\"\", 0, 0})));"] ""]] } {
						list rv [emit_err_check st3 cur_fn]
					}
				}
			}
		}
	}
}

func emit_reverse {rest env funcs cur_fn st |
	with {er} = { [emit_expr [lindex rest 0] env funcs cur_fn 0 st] } {
		with {v st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "rv"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xsh_reverse_val(ctx, " v ", ((XLoc){\"\", 0, 0}));"] ""]] } {
						list rv [emit_err_check st3 cur_fn]
					}
				}
			}
		}
	}
}

func emit_logic_and {rest env funcs cur_fn st |
	with {er} = { [emit_expr_list rest 0 [length rest] env funcs cur_fn 0 st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			list [join [list "xval_int((xsh_val_to_int64(ctx, " [lindex vars 0] ", ((XLoc){\"\", 0, 0}), \"and\") != 0 && xsh_val_to_int64(ctx, " [lindex vars 1] ", ((XLoc){\"\", 0, 0}), \"and\") != 0) ? 1 : 0)"] ""] st1
		}
	}
}

func emit_logic_or {rest env funcs cur_fn st |
	with {er} = { [emit_expr_list rest 0 [length rest] env funcs cur_fn 0 st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			list [join [list "xval_int((xsh_val_to_int64(ctx, " [lindex vars 0] ", ((XLoc){\"\", 0, 0}), \"or\") != 0 || xsh_val_to_int64(ctx, " [lindex vars 1] ", ((XLoc){\"\", 0, 0}), \"or\") != 0) ? 1 : 0)"] ""] st1
		}
	}
}

func emit_logic_not {rest env funcs cur_fn st |
	with {er} = { [emit_expr [lindex rest 0] env funcs cur_fn 0 st] } {
		list [join [list "xval_int(xsh_val_to_int64(ctx, " [lindex er 0] ", ((XLoc){\"\", 0, 0}), \"not\") == 0 ? 1 : 0)"] ""] [lindex er 1]
	}
}

func fold_concat_source {lam_parts input env funcs |
	with {params body} = { [lindex lam_parts 0] [lindex lam_parts 1] } {
		if [and [eq [length params] 2] [eq [lindex input 0] "sub"]] {
			with {acc item call} = { [lindex params 0] [lindex params 1] [lindex input 1] } {
				if [and [eq [length call] 2] [not [eq acc item]]] {
					with {prepend} = { [list {"sym" "cons"} [list "sym" item] [list "sym" acc]] } {
						if [and [eq [lindex call 0] {"sym" "reverse"}] [eq body [list prepend]]] {
							if [or [is_bound "cons" env funcs] [is_bound "reverse" env funcs]] { return {} } else { lindex call 1 }
						} else { return {} }
					}
				} else { return {} }
			}
		} else { return {} }
	}
}

func emit_fold_concat {seed source env funcs cur_fn st |
	with {ir} = { [emit_expr seed env funcs cur_fn 0 st] } {
		with {iv tmp} = { [lindex ir 0] [fresh_tmp [lindex ir 1] "seed"] } {
			with {suffix} = { [lindex tmp 0] } {
				with {s1} = { [emit_line [lindex tmp 1] [join [list "    XVal " suffix " = " iv ";"] ""]] } {
					with {lr} = { [emit_expr source env funcs cur_fn 0 s1] } {
						with {prefix result} = { [lindex lr 0] [fresh_tmp [lindex lr 1] "concat"] } {
							with {rv s2} = { [lindex result 0] [lindex result 1] } {
								with {line} = { [join [list "    XVal " rv " = xsh_fold_concat(ctx, " prefix ", " suffix ", ((XLoc){\"\", 0, 0}));"] ""] } {
									list rv [emit_err_check [emit_line s2 line] cur_fn]
								}
							}
						}
					}
				}
			}
		}
	}
}

func emit_fold {head rest env funcs cur_fn mode st |
	with {source} = { [if [eq [length rest] 3] {
		if [eq [lindex [lindex rest 0] 0] "block"] {
			fold_concat_source [split_lambda_block [lindex [lindex rest 0] 1]] [lindex rest 2] env funcs
		} else { return {} }
	} else { return {} }] } {
		if [empty? source] {
			emit_general_call head rest env funcs cur_fn mode 0 {} st
		} else {
			emit_fold_concat [lindex rest 1] source env funcs cur_fn st
		}
	}
}

func emit_general_call {head rest env funcs cur_fn mode is_tail cur_params st |
	with {hk hv argc} = { [lindex head 0] [lindex head 1] [length rest] } {
		if [or [not [eq hk "sym"]] [not [eq [env_lookup env hv 0] ""]]] {
			emit_value_call head rest argc env funcs cur_fn mode st
		} else {
		with {er} = { [emit_expr_list rest 0 argc env funcs cur_fn 0 st {}] } {
			with {vars st1} = { [lindex er 0] [lindex er 1] } {
					with {farity} = { [lookup_func funcs hv 0] } {
						if [eq farity argc] {
							if [and [eq is_tail 1] [eq hv cur_fn]] {
								with {tr} = { [emit_tco_tmps vars 0 argc st1 {}] } {
									with {tmps st2} = { [lindex tr 0] [lindex tr 1] } {
										with {st3} = { [emit_tco_assigns cur_params tmps 0 argc st2] } {
											if [gt argc 0] {
												with {st4} = { [emit_line st3 "    if (ctx->arena.cur && (ctx->arena.cur != ctx->arena.head || ctx->arena.cur->used >= (XARENA_DEFAULT_CHUNK / 2))) {"] } {
													with {st5} = { [emit_line st4 [join [list "        XVal _live[" argc "];"] ""]] } {
														with {st6} = { [emit_tco_live_in cur_params 0 argc st5] } {
															with {st7} = { [emit_line st6 [join [list "        xarena_step_loop(ctx, _live, " argc ");"] ""]] } {
																with {st8} = { [emit_tco_live_out cur_params 0 argc st7] } {
																	with {st9} = { [emit_line st8 "    }"] } {
																		list "__TAIL__" [emit_line st9 "    continue;"]
																	}
																}
															}
														}
													}
												}
											} else {
												with {st4} = { [emit_line st3 "    if (ctx->arena.head) xarena_trash_arena(&ctx->arena);"] } {
													list "__TAIL__" [emit_line st4 "    continue;"]
												}
											}
										}
									}
								}
							} else {
								with {tr} = { [fresh_tmp st1 "uc"] } {
									with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
										with {cargs} = { [if [eq argc 0] { return "ctx" } else { join [list "ctx, " [emit_call_args_str vars 0 argc {}]] "" }] } {
											with {st3} = { [emit_line st2 [join [list "    XVal " rv " = xsh_u_" [c_ident hv] "(" cargs ");"] ""]] } {
												list rv [emit_err_check st3 cur_fn]
											}
										}
									}
								}
							}
						} else {
							if [eq farity -1] {
								if [is_named_builtin hv] {
									emit_builtin_call hv vars argc cur_fn mode st1
								} else {
									emit_ext_call head vars argc env funcs cur_fn mode st1
								}
							} else {
								emit_call_through "xsh_call_value" [lindex [emit_expr head env funcs cur_fn 0 st1] 0] vars argc cur_fn mode st1
							}
						}
					}
			}
		}
		}
	}
}

# Calls a lambda or name held in a variable or returned by an expression. A quoted head is always a program.
func emit_value_call {head rest argc env funcs cur_fn mode st |
	with {hr target} = { [emit_expr head env funcs cur_fn 0 st] [if [eq [lindex head 0] "str"] { id "xsh_exec_external" } else { id "xsh_call_value" }] } {
		with {er} = { [emit_expr_list rest 0 argc env funcs cur_fn 0 [lindex hr 1] {}] } {
			emit_call_through target [lindex hr 0] [lindex er 0] argc cur_fn mode [lindex er 1]
		}
	}
}

func emit_call_through {target callee vars argc cur_fn mode st |
	with {tr} = { [fresh_tmp st "xr"] } {
		with {rv st1} = { [lindex tr 0] [lindex tr 1] } {
			with {ar} = { [if [eq argc 0] { list "NULL" st1 } else { emit_arg_array vars argc st1 }] } {
				with {line} = { [join [list "    XVal " rv " = " target "(ctx, " callee ", " argc ", " [lindex ar 0] ", " mode ", ((XLoc){\"\", 0, 0}));"] ""] } {
					list rv [emit_err_check [emit_line [lindex ar 1] line] cur_fn]
				}
			}
		}
	}
}

func emit_arg_array {vars argc st |
	with {ar} = { [fresh_tmp st "ba"] } {
		with {arr st1} = { [lindex ar 0] [lindex ar 1] } {
			with {st2} = { [emit_line st1 [join [list "    XVal " arr "[" argc "];"] ""]] } {
				list arr [emit_arr_assigns arr vars 0 argc st2]
			}
		}
	}
}

func c_builtin_expr {name argc arr mode |
	with {native} = { [if [eq argc 2] {
		env_lookup {{"+" "add"} {"-" "sub"} {"*" "mul"} {"/" "div"} {"lt" "lt"} {"gt" "gt"}} name 0
	} else { id "" }] } {
		if [eq native ""] {
			join [list "xsh_call_named_builtin(ctx, " [c_str name] ", " argc ", " arr ", " mode ", ((XLoc){\"\", 0, 0}))"] ""
		} else {
			join [list "xsh_int_" native "(ctx, " arr "[0], " arr "[1], ((XLoc){\"\", 0, 0}))"] ""
		}
	}
}

func emit_builtin_call {name vars argc cur_fn mode st |
	with {tr} = { [fresh_tmp st "br"] } {
		with {rv st1} = { [lindex tr 0] [lindex tr 1] } {
			with {ar} = { [if [eq argc 0] { list "NULL" st1 } else { emit_arg_array vars argc st1 }] } {
				with {call} = { [c_builtin_expr name argc [lindex ar 0] mode] } {
					with {st2} = { [emit_line [lindex ar 1] [join [list "    XVal " rv " = " call ";"] ""]] } {
						list rv [emit_err_check st2 cur_fn]
					}
				}
			}
		}
	}
}

func emit_ext_call {head vars argc env funcs cur_fn mode st |
	with {hr} = { [emit_expr head env funcs cur_fn 0 st] } {
		emit_call_through "xsh_exec_external" [lindex hr 0] vars argc cur_fn mode [lindex hr 1]
	}
}

func emit_tail_block {stmts env funcs cur_fn mode cur_params st |
	emit_tail_block_loop stmts 0 [length stmts] env funcs cur_fn mode cur_params st
}

func emit_tail_block_loop {stmts i n env funcs cur_fn mode cur_params st |
	if [eq n 0] {
		emit_line st "    return xarena_finish_val(ctx, &_caller_arena, xval_void());"
	} else {
		if [eq [+ i 1] n] {
			with {r} = { [emit_call_items [lindex stmts i] env funcs cur_fn mode 1 cur_params st] } {
				with {val st1} = { [lindex r 0] [lindex r 1] } {
					if [eq val "__TAIL__"] {
						return st1
					} else {
						emit_line st1 [join [list "    return xarena_finish_val(ctx, &_caller_arena, " val ");"] ""]
					}
				}
			}
		} else {
			with {r} = { [emit_call_items [lindex stmts i] env funcs cur_fn mode 0 cur_params st] } {
				emit_tail_block_loop stmts [+ i 1] n env funcs cur_fn mode cur_params [emit_line [lindex r 1] [join [list "    (void)" [lindex r 0] ";"] ""]]
			}
		}
	}
}

# === Top-Level Collection & Compilation ===

func collect_funcs {stmts i n acc |
	if [eq i n] {
		reverse acc
	} else {
		with {items} = { [lindex stmts i] } {
			if [gt [length items] 2] {
				if [and [eq [lindex [lindex items 0] 0] "sym"] [eq [lindex [lindex items 0] 1] "func"]] {
					with {fname blk} = { [lindex [lindex items 1] 1] [lindex items 2] } {
						with {parts} = { [split_lambda_block [lindex blk 1]] } {
							collect_funcs stmts [+ i 1] n [cons [list fname [if [list_has [lindex parts 0] "..." 0] { return -2 } else { length [lindex parts 0] }] [value_params [lindex parts 0]] [lindex parts 1] [lindex parts 0]] acc]
						}
					}
				} else {
					collect_funcs stmts [+ i 1] n acc
				}
			} else {
				collect_funcs stmts [+ i 1] n acc
			}
		}
	}
}

func format_sig_params {params i n acc |
	if [eq i n] {
		join [reverse acc] ""
	} else {
		format_sig_params params [+ i 1] n [cons [join [list ", XVal v_" [c_ident [lindex params i]]] ""] acc]
	}
}

func emit_protos {funcs i n st |
	if [eq i n] { return st } else {
		with {f} = { [lindex funcs i] } {
			with {nm params} = { [lindex f 0] [lindex f 2] } {
				emit_protos funcs [+ i 1] n [emit_line st [join [list "static XVal xsh_u_" [c_ident nm] "(XCtx * restrict ctx" [format_sig_params params 0 [length params] {}] ");"] ""]]
			}
		}
	}
}

func emit_func_defs {funcs i n st |
	if [eq i n] { return st } else {
		with {f} = { [lindex funcs i] } {
			with {nm params body} = { [c_ident [lindex f 0]] [lindex f 2] [lindex f 3] } {
				with {argc} = { [length params] } {
					with {s1} = { [emit_line [nested_state st] [join [list "static XVal xsh_u_" nm "(XCtx * restrict ctx" [format_sig_params params 0 argc {}] ") {"] ""]] } {
						with {s2} = { [emit_frame body [params_to_env params 0 argc {}] funcs [lindex f 0] params s1] } {
							with {s3} = { [emit_line s2 [join [list "static XVal xsh_w_" nm "(XCtx * restrict ctx, XClosure * restrict clos, uint8_t mode, int argc, const XVal * restrict argv) { return xsh_u_" nm "(ctx" [argv_args 0 argc "" {}] "); }"] ""]] } {
								emit_func_defs funcs [+ i 1] n [add_function st [emit_line s3 ""]]
							}
						}
					}
				}
			}
		}
	}
}

# Functions are registered by name so that a name can be passed and called like a lambda.
func emit_registrations {funcs i n st |
	if [eq i n] { return st } else {
		with {f} = { [lindex funcs i] } {
			emit_registrations funcs [+ i 1] n [emit_line st [join [list "    xsh_register_dyn_func(" [c_str [lindex f 0]] ", xsh_w_" [c_ident [lindex f 0]] ", " [closure_shape [lindex f 4]] ", " [c_str [join [lindex f 4] " "]] ");"] ""]]
		}
	}
}

func emit_main_stmts {stmts i n funcs st |
	if [eq i n] { return st } else {
		with {items} = { [lindex stmts i] } {
			if [and [gt [length items] 2] [and [eq [lindex [lindex items 0] 0] "sym"] [eq [lindex [lindex items 0] 1] "func"]]] {
				emit_main_stmts stmts [+ i 1] n funcs st
			} else {
				with {r} = { [emit_call_items items {} funcs "" 1 0 {} st] } {
					emit_main_stmts stmts [+ i 1] n funcs [emit_line [lindex r 1] [join [list "    (void)" [lindex r 0] ";"] ""]]
				}
			}
		}
	}
}

func emit_header {st |
	with {s1} = { [emit_line st "/* Generated by xshc.xsh (self-hosting XSH compiler) */"] } {
		with {s2} = { [emit_line s1 "#define XSH_HAS_EVAL 0"] } {
			with {s3} = { [emit_line s2 "#define XSH_HAS_EVAL_SERVER 0"] } {
				with {s4} = { [emit_line s3 "#include \"xsh_rt.h\""] } {
					emit_line s4 ""
				}
			}
		}
	}
}

func emit_main_prologue {st |
	with {s1} = { [emit_line st "int main(int argc, char **argv) {"] } {
		with {s2} = { [emit_line s1 "    signal(SIGPIPE, SIG_IGN);"] } {
			with {s3} = { [emit_line s2 "    xsh_init_args(argc, argv);"] } {
				with {s4} = { [emit_line s3 "    xsh_init_script_dir(argv[0]);"] } {
					# The error context is modified between setjmp and longjmp in main.
					with {s5} = { [emit_line s4 "    static XCtx ctx_val;"] } {
						with {s6} = { [emit_line s5 "    xsh_ctx_init(&ctx_val);"] } {
							with {s7} = { [emit_line s6 "    XCtx * restrict ctx = &ctx_val;"] } {
								with {s8} = { [emit_line s7 "    jmp_buf top_jb;"] } {
									with {s9} = { [emit_line s8 "    ctx->raise_jmp = &top_jb;"] } {
										with {s10} = { [emit_line s9 "    if (setjmp(top_jb) != 0) {"] } {
											with {s11} = { [emit_line s10 [join [list "        fprintf(stderr, " [c_str [join [list "%s" [chr 10]] ""]] ", ctx->raise_msg ? ctx->raise_msg : \"error\");"] ""]] } {
												with {s12} = { [emit_line s11 "        xsh_ctx_destroy(ctx);"] } {
													with {s13} = { [emit_line s12 "        return 1;"] } {
														emit_line s13 "    }"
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

func emit_main_epilogue {st |
	with {s1} = { [emit_line st "    xsh_ctx_destroy(ctx);"] } {
		with {s2} = { [emit_line s1 "    return 0;"] } {
			with {s3} = { [emit_line s2 "xsh_main_err:"] } {
				with {s4} = { [emit_line s3 [join [list "    fprintf(stderr, " [c_str [join [list "%s" [chr 10]] ""]] ", (ctx->pending_err && ctx->pending_err->msg) ? ctx->pending_err->msg : \"error\");"] ""]] } {
					with {s5} = { [emit_line s4 "    xsh_ctx_destroy(ctx);"] } {
						with {s6} = { [emit_line s5 "    return 1;"] } {
							emit_line s6 "}"
						}
					}
				}
			}
		}
	}
}

func compile_source {src |
	with {toks} = { [lex src] } {
		with {pr} = { [parse_stmts toks 0 [token_count toks] "EOF" {}] } {
			with {stmts} = { [lindex pr 0] } {
				with {funcs} = { [collect_funcs stmts 0 [length stmts] {}] } {
					with {st0} = { [emit_header [list {} 1 {}]] } {
						with {st1} = { [emit_protos funcs 0 [length funcs] st0] } {
							with {st2} = { [emit_func_defs funcs 0 [length funcs] [nested_state st1]] } {
								with {st3} = { [emit_registrations funcs 0 [length funcs] [emit_main_prologue st2]] } {
									with {st4} = { [emit_main_epilogue [emit_main_stmts stmts 0 [length stmts] funcs st3]] } {
										join [list [state_text st1] [chr 10] [join [reverse [lindex st4 2]] ""] [state_text st4]] ""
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

# === Rust Code Generator (-rs / -emit-rs) ===

func rs_emit_expr_list {items i n env funcs cur_fn st acc_vars |
	if [eq i n] {
		list [reverse acc_vars] st
	} else {
		with {r} = { [rs_emit_expr [lindex items i] env funcs cur_fn st] } {
			rs_emit_expr_list items [+ i 1] n env funcs cur_fn [lindex r 1] [cons [lindex r 0] acc_vars]
		}
	}
}

func rs_join_clones {vars i n acc |
	if [eq i n] {
		join [reverse acc] ", "
	} else {
		rs_join_clones vars [+ i 1] n [cons [join [list [lindex vars i] ".clone()"] ""] acc]
	}
}

func rs_emit_list_literal {blk env funcs cur_fn st |
	with {elems} = { [flatten_block blk] } {
		with {n} = { [length elems] } {
			if [eq n 0] {
				list "xval_list(Vec::new())" st
			} else {
				with {er} = { [rs_emit_expr_list elems 0 n env funcs cur_fn st {}] } {
					with {vars st1} = { [lindex er 0] [lindex er 1] } {
						list [join [list "xval_list(vec![" [rs_join_clones vars 0 n {}] "])"] ""] st1
					}
				}
			}
		}
	}
}

func rs_emit_params {names i n st |
	if [eq i n] { return st } else {
		rs_emit_params names [+ i 1] n [emit_line st [join [list "    let mut v_" [c_ident [lindex names i]] " = argv[" i "].clone();"] ""]]
	}
}

func rs_emit_lambda {parts env funcs st |
	with {params body nr} = { [lindex parts 0] [lindex parts 1] [fresh_tmp st "lambda"] } {
		with {names caps fn outer} = { [value_params params] [captured_vars env [names_in_stmts {} body] params 0 {}] [lindex nr 0] [lindex nr 1] } {
			with {inner_env s1} = { [params_to_env names 0 [length names] [captures_to_env caps "caps" 0 {}]] [emit_line [nested_state outer] [join [list "fn " fn "(ctx: &mut XCtx, caps: &[XVal], argv: &[XVal]) -> Result<XVal, String> {"] ""]] } {
				with {s2} = { [emit_line [rs_emit_params names 0 [length names] s1] "    loop {"] } {
					with {s3} = { [rs_emit_tail_block body inner_env funcs "{lambda}" 0 names s2] } {
						with {inner vals} = { [emit_line [emit_line s3 "    }"] "}"] [map {c | lindex c 1} caps] } {
							list [join [list "xval_lambda(" fn ", " [closure_shape params] ", " [c_str [join params " "]] ", vec![" [rs_join_clones vals 0 [length vals] {}] "])"] ""] [add_lambda outer inner]
						}
					}
				}
			}
		}
	}
}

func rs_emit_expr {node env funcs cur_fn st |
	with {k v} = { [lindex node 0] [lindex node 1] } {
		if [eq k "str"] {
			list [join [list "xval_str(" [c_str v] ".as_bytes())"] ""] st
		} else {
			if [eq k "sym"] {
				with {cvar} = { [env_lookup env v 0] } {
					if [eq cvar ""] {
						if [gt [length v] 1] {
							if [eq [ord [substr v 0 1]] 36] {
								with {ename} = { [substr v 1 [- [length v] 1]] } {
									with {tr} = { [fresh_tmp st "ev"] } {
										with {tv st1} = { [lindex tr 0] [lindex tr 1] } {
											list tv [emit_line st1 [join [list "    let " tv " = xsh_getenv_req(" [c_str ename] ")?;"] ""]]
										}
									}
								}
							} else {
								if [is_int_lit v] {
									list [join [list "xval_int(" v "i64)"] ""] st
								} else {
									list [join [list "xval_sym(" [c_str v] ".as_bytes())"] ""] st
								}
							}
						} else {
							if [is_int_lit v] {
								list [join [list "xval_int(" v "i64)"] ""] st
							} else {
								list [join [list "xval_sym(" [c_str v] ".as_bytes())"] ""] st
							}
						}
					} else {
						list cvar st
					}
				}
			} else {
				if [eq k "block"] {
					if [is_lambda_block v] {
						rs_emit_lambda [split_lambda_block v] env funcs st
					} else {
						rs_emit_list_literal node env funcs cur_fn st
					}
				} else {
					if [eq k "sub"] {
						rs_emit_call_items v env funcs cur_fn 0 0 {} st
					} else {
						list "xval_void()" st
					}
				}
			}
		}
	}
}

func rs_emit_stmts_assign {stmts i n dest env funcs cur_fn mode st |
	if [eq i n] { return st } else {
		with {r} = { [rs_emit_call_items [lindex stmts i] env funcs cur_fn mode 0 {} st] } {
			with {val st1} = { [lindex r 0] [lindex r 1] } {
				if [eq [+ i 1] n] {
					emit_line st1 [join [list "    " dest " = " val ".clone();"] ""]
				} else {
					rs_emit_stmts_assign stmts [+ i 1] n dest env funcs cur_fn mode [emit_line st1 [join [list "    let _ = " val ";"] ""]]
				}
			}
		}
	}
}

func rs_emit_with_binds {names vals i n env st |
	if [eq i n] {
		list env st
	} else {
		with {nm} = { [lindex names i] } {
			with {vr} = { [fresh_tmp st "lv"] } {
				with {cv st1} = { [lindex vr 0] [lindex vr 1] } {
					with {st2} = { [emit_line st1 [join [list "    let " cv " = " [lindex vals i] ".clone();"] ""]] } {
						rs_emit_with_binds names vals [+ i 1] n [cons [list nm cv] env] st2
					}
				}
			}
		}
	}
}

func rs_emit_tco_tmps {vars i n st acc |
	if [eq i n] {
		list [reverse acc] st
	} else {
		with {tr} = { [fresh_tmp st "tc"] } {
			with {tv st1} = { [lindex tr 0] [lindex tr 1] } {
				rs_emit_tco_tmps vars [+ i 1] n [emit_line st1 [join [list "    let " tv " = " [lindex vars i] ".clone();"] ""]] [cons tv acc]
			}
		}
	}
}

func rs_emit_tco_assigns {params tmps i n st |
	if [eq i n] { return st } else {
		rs_emit_tco_assigns params tmps [+ i 1] n [emit_line st [join [list "    v_" [c_ident [lindex params i]] " = " [lindex tmps i] ";"] ""]]
	}
}

func rs_emit_call_items {items env funcs cur_fn mode is_tail cur_params st |
	if [empty? items] {
		list "xval_void()" st
	} else {
		with {head rest} = { [lindex items 0] [lrange items 1 end] } {
			with {hk hv} = { [lindex head 0] [lindex head 1] } {
				if [eq hk "sym"] {
					if [eq hv "func"] {
						list "xval_void()" st
					} else {
					if [or [eq hv "return"] [eq hv "id"]] {
						if [empty? rest] { list "xval_void()" st } else { rs_emit_expr [lindex rest 0] env funcs cur_fn st }
					} else {
					if [eq hv "if"] {
						rs_emit_if rest env funcs cur_fn mode is_tail cur_params st
					} else {
					if [eq hv "when"] {
						rs_emit_when rest env funcs cur_fn mode st
					} else {
					if [eq hv "with"] {
						rs_emit_with rest env funcs cur_fn mode is_tail cur_params st
					} else {
					if [eq hv "try"] {
						rs_emit_try rest env funcs cur_fn mode st
					} else {
					if [eq hv "foreach"] {
						rs_emit_foreach rest env funcs cur_fn mode st
					} else {
					if [eq hv "seq"] {
						rs_emit_seq rest 0 [length rest] env funcs cur_fn st
					} else {
					if [is_bound hv env funcs] {
						rs_emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
					} else {
					if [eq hv "range"] {
						rs_emit_range rest env funcs cur_fn st
					} else {
					if [eq hv "reverse"] {
						rs_emit_reverse rest env funcs cur_fn st
					} else {
					if [eq hv "and"] {
						rs_emit_logic_and rest env funcs cur_fn st
					} else {
					if [eq hv "or"] {
						rs_emit_logic_or rest env funcs cur_fn st
					} else {
					if [eq hv "not"] {
						rs_emit_logic_not rest env funcs cur_fn st
					} else {
						rs_emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
					}}}}}}}}}}}}}}
				} else {
					if [and [eq hk "sub"] [empty? rest]] {
						rs_emit_expr head env funcs cur_fn st
					} else {
						rs_emit_general_call head rest env funcs cur_fn mode is_tail cur_params st
					}
				}
			}
		}
	}
}

func rs_emit_if {rest env funcs cur_fn mode is_tail cur_params st |
	with {cr} = { [rs_emit_expr [lindex rest 0] env funcs cur_fn st] } {
		with {cv st1} = { [lindex cr 0] [lindex cr 1] } {
			with {then_stmts} = { [lindex [lindex rest 1] 1] } {
				with {has_else} = { [gt [length rest] 3] } {
					with {else_stmts} = { [if has_else { lindex [lindex rest 3] 1 } else { return {} }] } {
						if [eq is_tail 1] {
							with {s2} = { [emit_line st1 [join [list "    if xval_to_int(&" cv ", \"if\")? != 0 {"] ""]] } {
								with {s3} = { [rs_emit_tail_block then_stmts env funcs cur_fn mode cur_params s2] } {
									with {s4} = { [emit_line s3 "    } else {"] } {
										with {s5} = { [rs_emit_tail_block else_stmts env funcs cur_fn mode cur_params s4] } {
											list "__TAIL__" [emit_line s5 "    }"]
										}
									}
								}
							}
						} else {
							with {rr} = { [fresh_tmp st1 "ifr"] } {
								with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
									with {s3} = { [emit_line st2 [join [list "    let mut " rv " = xval_void();"] ""]] } {
										with {s4} = { [emit_line s3 [join [list "    if xval_to_int(&" cv ", \"if\")? != 0 {"] ""]] } {
											with {s5} = { [rs_emit_stmts_assign then_stmts 0 [length then_stmts] rv env funcs cur_fn mode s4] } {
												with {s6} = { [emit_line s5 "    } else {"] } {
													with {s7} = { [rs_emit_stmts_assign else_stmts 0 [length else_stmts] rv env funcs cur_fn mode s6] } {
														list rv [emit_line s7 "    }"]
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

func rs_emit_when {rest env funcs cur_fn mode st |
	with {cr} = { [rs_emit_expr [lindex rest 0] env funcs cur_fn st] } {
		with {cv st1} = { [lindex cr 0] [lindex cr 1] } {
			with {body_stmts} = { [lindex [lindex rest 1] 1] } {
				with {rr} = { [fresh_tmp st1 "wr"] } {
					with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
						with {s3} = { [emit_line st2 [join [list "    let mut " rv " = xval_void();"] ""]] } {
							with {s4} = { [emit_line s3 [join [list "    if xval_to_int(&" cv ", \"when\")? != 0 {"] ""]] } {
								with {s5} = { [rs_emit_stmts_assign body_stmts 0 [length body_stmts] rv env funcs cur_fn mode s4] } {
									list rv [emit_line s5 "    }"]
								}
							}
						}
					}
				}
			}
		}
	}
}

func rs_emit_with {rest env funcs cur_fn mode is_tail cur_params st |
	with {var_nodes val_nodes body_stmts} = { [flatten_block [lindex rest 0]] [flatten_block [lindex rest 2]] [lindex [lindex rest 3] 1] } {
		with {names} = { [extract_sym_names var_nodes 0 [length var_nodes] {}] } {
			with {er} = { [rs_emit_expr_list val_nodes 0 [length val_nodes] env funcs cur_fn st {}] } {
				with {vals st1} = { [lindex er 0] [lindex er 1] } {
					if [eq is_tail 1] {
						with {s2} = { [emit_line st1 "    {"] } {
							with {br} = { [rs_emit_with_binds names vals 0 [length names] env s2] } {
								with {env2 s3} = { [lindex br 0] [lindex br 1] } {
									with {s4} = { [rs_emit_tail_block body_stmts env2 funcs cur_fn mode cur_params s3] } {
										list "__TAIL__" [emit_line s4 "    }"]
									}
								}
							}
						}
					} else {
						with {rr} = { [fresh_tmp st1 "wres"] } {
							with {rv st2} = { [lindex rr 0] [lindex rr 1] } {
								with {s3} = { [emit_line st2 [join [list "    let mut " rv " = xval_void();"] ""]] } {
									with {s4} = { [emit_line s3 "    {"] } {
										with {br} = { [rs_emit_with_binds names vals 0 [length names] env s4] } {
											with {env2 s5} = { [lindex br 0] [lindex br 1] } {
												with {s6} = { [rs_emit_stmts_assign body_stmts 0 [length body_stmts] rv env2 funcs cur_fn mode s5] } {
													list rv [emit_line s6 "    }"]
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

func rs_emit_try {rest env funcs cur_fn mode st |
	with {body_stmts hparts} = { [lindex [lindex rest 0] 1] [split_lambda_block [lindex [lindex rest 1] 1]] } {
		with {err_nm hstmts} = { [lindex [lindex hparts 0] 0] [lindex hparts 1] } {
			with {t0} = { [fresh_tmp st "tr"] } {
				with {tr st1} = { [lindex t0 0] [lindex t0 1] } {
					with {t1} = { [fresh_tmp st1 "tb"] } {
						with {tb st2} = { [lindex t1 0] [lindex t1 1] } {
							with {t2} = { [fresh_tmp st2 "lv"] } {
								with {ecv st3} = { [lindex t2 0] [lindex t2 1] } {
									with {s1} = { [emit_line st3 [join [list "    let mut " tr " = xval_void();"] ""]] } {
										with {s2} = { [emit_line s1 "    match (|| -> Result<XVal, String> {"] } {
											with {s3} = { [emit_line s2 [join [list "        let mut " tb " = xval_void();"] ""]] } {
												with {s4} = { [rs_emit_stmts_assign body_stmts 0 [length body_stmts] tb env funcs cur_fn mode s3] } {
													with {s5} = { [emit_line s4 [join [list "        Ok(" tb ")"] ""]] } {
														with {s6} = { [emit_line s5 "    })() {"] } {
															with {s7} = { [emit_line s6 [join [list "        Ok(_okv) => { " tr " = _okv; }"] ""]] } {
																with {s8} = { [emit_line s7 "        Err(_emsg) => {"] } {
																	with {s9} = { [emit_line s8 "            ctx.last_exit_code = 1;"] } {
																		with {s10} = { [emit_line s9 [join [list "            let " ecv " = xval_str(_emsg.as_bytes());"] ""]] } {
																			with {s11} = { [rs_emit_stmts_assign hstmts 0 [length hstmts] tr [cons [list err_nm ecv] env] funcs cur_fn mode s10] } {
																				with {s12} = { [emit_line s11 "        }"] } {
																					list tr [emit_line s12 "    }"]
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
				}
			}
		}
	}
}

func rs_emit_foreach {rest env funcs cur_fn mode st |
	with {vname lst_node body_stmts} = { [lindex [lindex rest 0] 1] [lindex rest 1] [lindex [lindex rest 2] 1] } {
		with {lr} = { [rs_emit_expr lst_node env funcs cur_fn st] } {
			with {lv st1} = { [lindex lr 0] [lindex lr 1] } {
				with {t0} = { [fresh_tmp st1 "fr"] } {
					with {fr st2} = { [lindex t0 0] [lindex t0 1] } {
						with {t1} = { [fresh_tmp st2 "fl"] } {
							with {fl st3} = { [lindex t1 0] [lindex t1 1] } {
								with {t2} = { [fresh_tmp st3 "lv"] } {
									with {lcv st4} = { [lindex t2 0] [lindex t2 1] } {
										with {s1} = { [emit_line st4 [join [list "    let mut " fr " = xval_void();"] ""]] } {
											with {s2} = { [emit_line s1 "    {"] } {
												with {s3} = { [emit_line s2 [join [list "        let " fl " = xval_to_list(&" lv ", \"foreach\")?;"] ""]] } {
													with {s4} = { [emit_line s3 [join [list "        for " lcv " in " fl ".iter().cloned() {"] ""]] } {
														with {s5} = { [rs_emit_stmts_assign body_stmts 0 [length body_stmts] fr [cons [list vname lcv] env] funcs cur_fn mode s4] } {
															with {s6} = { [emit_line s5 "        }"] } {
																list fr [emit_line s6 "    }"]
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

func rs_emit_seq {rest i n env funcs cur_fn st |
	if [eq n 0] {
		list "xval_void()" st
	} else {
		with {r} = { [rs_emit_expr [lindex rest i] env funcs cur_fn st] } {
			if [eq [+ i 1] n] { return r } else {
				rs_emit_seq rest [+ i 1] n env funcs cur_fn [emit_line [lindex r 1] [join [list "    let _ = " [lindex r 0] ";"] ""]]
			}
		}
	}
}

func rs_emit_range {rest env funcs cur_fn st |
	with {er} = { [rs_emit_expr_list rest 0 [length rest] env funcs cur_fn st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "rg"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					list rv [emit_line st2 [join [list "    let " rv " = xsh_range_loop(xval_to_int(&" [lindex vars 0] ", \"range\")?, xval_to_int(&" [lindex vars 1] ", \"range\")?, xval_to_int(&" [lindex vars 2] ", \"range\")?)?;"] ""]]
				}
			}
		}
	}
}

func rs_emit_reverse {rest env funcs cur_fn st |
	with {er} = { [rs_emit_expr [lindex rest 0] env funcs cur_fn st] } {
		with {v st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "rv"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					list rv [emit_line st2 [join [list "    let " rv " = xsh_reverse_val(&" v ")?;"] ""]]
				}
			}
		}
	}
}

func rs_emit_logic_and {rest env funcs cur_fn st |
	with {er} = { [rs_emit_expr_list rest 0 [length rest] env funcs cur_fn st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "la"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					list rv [emit_line st2 [join [list "    let " rv " = xval_int(if xval_to_int(&" [lindex vars 0] ", \"and\")? != 0 && xval_to_int(&" [lindex vars 1] ", \"and\")? != 0 { 1 } else { 0 });"] ""]]
				}
			}
		}
	}
}

func rs_emit_logic_or {rest env funcs cur_fn st |
	with {er} = { [rs_emit_expr_list rest 0 [length rest] env funcs cur_fn st {}] } {
		with {vars st1} = { [lindex er 0] [lindex er 1] } {
			with {tr} = { [fresh_tmp st1 "lo"] } {
				with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
					list rv [emit_line st2 [join [list "    let " rv " = xval_int(if xval_to_int(&" [lindex vars 0] ", \"or\")? != 0 || xval_to_int(&" [lindex vars 1] ", \"or\")? != 0 { 1 } else { 0 });"] ""]]
				}
			}
		}
	}
}

func rs_emit_logic_not {rest env funcs cur_fn st |
	with {er} = { [rs_emit_expr [lindex rest 0] env funcs cur_fn st] } {
		with {tr} = { [fresh_tmp [lindex er 1] "ln"] } {
			with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
				list rv [emit_line st2 [join [list "    let " rv " = xval_int(if xval_to_int(&" [lindex er 0] ", \"not\")? == 0 { 1 } else { 0 });"] ""]]
			}
		}
	}
}

func rs_emit_general_call {head rest env funcs cur_fn mode is_tail cur_params st |
	with {hk hv argc} = { [lindex head 0] [lindex head 1] [length rest] } {
		if [or [not [eq hk "sym"]] [not [eq [env_lookup env hv 0] ""]]] {
			rs_emit_value_call head rest argc env funcs cur_fn mode st
		} else {
		with {er} = { [rs_emit_expr_list rest 0 argc env funcs cur_fn st {}] } {
			with {vars st1} = { [lindex er 0] [lindex er 1] } {
					with {farity} = { [lookup_func funcs hv 0] } {
						if [eq farity argc] {
							if [and [eq is_tail 1] [eq hv cur_fn]] {
								with {tr} = { [rs_emit_tco_tmps vars 0 argc st1 {}] } {
									with {tmps st2} = { [lindex tr 0] [lindex tr 1] } {
										with {st3} = { [rs_emit_tco_assigns cur_params tmps 0 argc st2] } {
											list "__TAIL__" [emit_line st3 "    continue;"]
										}
									}
								}
							} else {
								with {tr} = { [fresh_tmp st1 "uc"] } {
									with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
										with {cargs} = { [if [eq argc 0] { return "ctx" } else { join [list "ctx, " [rs_join_clones vars 0 argc {}]] "" }] } {
											list rv [emit_line st2 [join [list "    let " rv " = xsh_u_" [c_ident hv] "(" cargs ")?;"] ""]]
										}
									}
								}
							}
						} else {
							if [and [eq farity -1] [is_named_builtin hv]] {
								with {tr} = { [fresh_tmp st1 "br"] } {
									with {rv st2} = { [lindex tr 0] [lindex tr 1] } {
										list rv [emit_line st2 [join [list "    let " rv " = xsh_call_named_builtin(ctx, " [c_str hv] ", &[" [rs_join_clones vars 0 argc {}] "], " mode "u8)?;"] ""]]
									}
								}
							} else {
								with {hr target} = { [rs_emit_expr head env funcs cur_fn st1] [if [eq farity -1] { id "xsh_exec_external" } else { id "xsh_call_value" }] } {
									rs_emit_call_through target [lindex hr 0] vars argc mode [lindex hr 1]
								}
							}
						}
					}
			}
		}
		}
	}
}

func rs_emit_value_call {head rest argc env funcs cur_fn mode st |
	with {hr target} = { [rs_emit_expr head env funcs cur_fn st] [if [eq [lindex head 0] "str"] { id "xsh_exec_external" } else { id "xsh_call_value" }] } {
		with {er} = { [rs_emit_expr_list rest 0 argc env funcs cur_fn [lindex hr 1] {}] } {
			rs_emit_call_through target [lindex hr 0] [lindex er 0] argc mode [lindex er 1]
		}
	}
}

func rs_emit_call_through {target callee vars argc mode st |
	with {tr} = { [fresh_tmp st "xr"] } {
		with {rv st1} = { [lindex tr 0] [lindex tr 1] } {
			list rv [emit_line st1 [join [list "    let " rv " = " target "(ctx, &" callee ", &[" [rs_join_clones vars 0 argc {}] "], " mode "u8)?;"] ""]]
		}
	}
}

func rs_emit_tail_block {stmts env funcs cur_fn mode cur_params st |
	rs_emit_tail_block_loop stmts 0 [length stmts] env funcs cur_fn mode cur_params st
}

func rs_emit_tail_block_loop {stmts i n env funcs cur_fn mode cur_params st |
	if [eq n 0] {
		emit_line st "    return Ok(xval_void());"
	} else {
		if [eq [+ i 1] n] {
			with {r} = { [rs_emit_call_items [lindex stmts i] env funcs cur_fn mode 1 cur_params st] } {
				with {val st1} = { [lindex r 0] [lindex r 1] } {
					if [eq val "__TAIL__"] {
						return st1
					} else {
						emit_line st1 [join [list "    return Ok(" val ".clone());"] ""]
					}
				}
			}
		} else {
			with {r} = { [rs_emit_call_items [lindex stmts i] env funcs cur_fn mode 0 cur_params st] } {
				rs_emit_tail_block_loop stmts [+ i 1] n env funcs cur_fn mode cur_params [emit_line [lindex r 1] [join [list "    let _ = " [lindex r 0] ";"] ""]]
			}
		}
	}
}

func rs_format_sig_params {params i n acc |
	if [eq i n] {
		join [reverse acc] ""
	} else {
		rs_format_sig_params params [+ i 1] n [cons [join [list ", mut v_" [c_ident [lindex params i]] ": XVal"] ""] acc]
	}
}

func rs_emit_func_defs {funcs i n st |
	if [eq i n] { return st } else {
		with {f} = { [lindex funcs i] } {
			with {nm params body} = { [c_ident [lindex f 0]] [lindex f 2] [lindex f 3] } {
				with {argc} = { [length params] } {
					with {s1} = { [emit_line [nested_state st] [join [list "fn xsh_u_" nm "(ctx: &mut XCtx" [rs_format_sig_params params 0 argc {}] ") -> Result<XVal, String> {"] ""]] } {
						with {s2} = { [emit_line s1 "    loop {"] } {
							with {s3} = { [rs_emit_tail_block body [params_to_env params 0 argc {}] funcs [lindex f 0] 0 params s2] } {
								with {s4} = { [emit_line [emit_line s3 "    }"] "}"] } {
									with {s5} = { [emit_line s4 [join [list "fn xsh_w_" nm "(ctx: &mut XCtx, caps: &[XVal], argv: &[XVal]) -> Result<XVal, String> { xsh_u_" nm "(ctx" [argv_args 0 argc ".clone()" {}] ") }"] ""]] } {
										rs_emit_func_defs funcs [+ i 1] n [add_function st [emit_line s5 ""]]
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

func rs_emit_registrations {funcs i n st |
	if [eq i n] { return st } else {
		with {f} = { [lindex funcs i] } {
			rs_emit_registrations funcs [+ i 1] n [emit_line st [join [list "    ctx.funcs.insert(" [c_str [lindex f 0]] ", xval_lambda(xsh_w_" [c_ident [lindex f 0]] ", " [closure_shape [lindex f 4]] ", " [c_str [join [lindex f 4] " "]] ", Vec::new()));"] ""]]
		}
	}
}

func rs_emit_main_stmts {stmts i n funcs st |
	if [eq i n] { return st } else {
		with {items} = { [lindex stmts i] } {
			if [and [gt [length items] 2] [and [eq [lindex [lindex items 0] 0] "sym"] [eq [lindex [lindex items 0] 1] "func"]]] {
				rs_emit_main_stmts stmts [+ i 1] n funcs st
			} else {
				with {r} = { [rs_emit_call_items items {} funcs "" 1 0 {} st] } {
					rs_emit_main_stmts stmts [+ i 1] n funcs [emit_line [lindex r 1] [join [list "    let _ = " [lindex r 0] ";"] ""]]
				}
			}
		}
	}
}

func compile_source_rust {src rt_rs_src |
	with {toks} = { [lex src] } {
		with {pr} = { [parse_stmts toks 0 [token_count toks] "EOF" {}] } {
			with {stmts} = { [lindex pr 0] } {
				with {funcs} = { [collect_funcs stmts 0 [length stmts] {}] } {
					with {st0} = { [emit_line [list {} 1 {}] ""] } {
						with {st1} = { [rs_emit_func_defs funcs 0 [length funcs] st0] } {
							with {st2} = { [emit_line st1 "fn xsh_main(ctx: &mut XCtx) -> Result<(), String> {"] } {
								with {st3} = { [rs_emit_main_stmts stmts 0 [length stmts] funcs [rs_emit_registrations funcs 0 [length funcs] st2]] } {
									with {st4} = { [emit_line st3 "    Ok(())"] } {
										with {st5} = { [emit_line st4 "}"] } {
											with {st6} = { [emit_line st5 "fn main() {"] } {
												with {st7} = { [emit_line st6 "    let mut ctx = XCtx::new();"] } {
													with {st8} = { [emit_line st7 "    if let Err(e) = xsh_main(&mut ctx) {"] } {
														with {st9} = { [emit_line st8 "        eprintln!(\"{}\", e);"] } {
															with {st10} = { [emit_line st9 "        std::process::exit(1);"] } {
																with {st11} = { [emit_line st10 "    }"] } {
																	with {st12} = { [emit_line st11 "}"] } {
																		join [list rt_rs_src [join [lindex st12 2] ""] [state_text st12]] ""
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
	}
}

# === CLI Driver ===

func resolve_rt_dir {rt_dir fname |
	if [eq rt_dir ""] {
		if [file-exists? [join [list $XSH_SCRIPT_DIR "/compiler/runtime/" fname] ""]] {
			join [list $XSH_SCRIPT_DIR "/compiler/runtime"] ""
		} else {
			if [file-exists? [join [list $XSH_SCRIPT_DIR "/../compiler/runtime/" fname] ""]] {
				join [list $XSH_SCRIPT_DIR "/../compiler/runtime"] ""
			} else {
				join [list $XSH_SCRIPT_DIR "/../share/xsh"] ""
			}
		}
	} else { return rt_dir }
}

func parse_cli {args i n mode out_path rt_dir in_path |
	if [eq i n] {
		list mode out_path rt_dir in_path
	} else {
		with {a} = { [lindex args i] } {
			if [eq a "-emit-c"] {
				parse_cli args [+ i 1] n "emit-c" out_path rt_dir in_path
			} else {
				if [eq a "-emit-rs"] {
					parse_cli args [+ i 1] n "emit-rs" out_path rt_dir in_path
				} else {
					if [or [eq a "-rs"] [eq a "-rust"]] {
						parse_cli args [+ i 1] n "rust" out_path rt_dir in_path
					} else {
						if [eq a "-o"] {
							parse_cli args [+ i 2] n mode [lindex args [+ i 1]] rt_dir in_path
						} else {
							if [eq a "-rt"] {
								parse_cli args [+ i 2] n mode out_path [lindex args [+ i 1]] in_path
							} else {
								parse_cli args [+ i 1] n mode out_path rt_dir a
							}
						}
					}
				}
			}
		}
	}
}

with {args} = { [argv] } {
	with {cfg} = { [parse_cli args 0 [length args] "c" "a.out" "" ""] } {
		with {mode out_path rt_dir in_path} = { [lindex cfg 0] [lindex cfg 1] [lindex cfg 2] [lindex cfg 3] } {
			if [eq in_path ""] {
				puts "usage: xshc [-emit-c | -rs | -emit-rs] [-rt <runtime_dir>] [-o <out>] <input.xsh>"
				exit 1
			} else {
				with {src} = { [loadfile in_path] } {
					if [or [eq mode "rust"] [eq mode "emit-rs"]] {
						with {rdir} = { [resolve_rt_dir rt_dir "xsh_rt.rs"] } {
							with {rscode} = { [compile_source_rust src [loadfile [join [list rdir "/xsh_rt.rs"] ""]]] } {
								if [eq mode "emit-rs"] {
									if [eq out_path "a.out"] { put rscode } else { writefile out_path rscode }
								} else {
									with {rsfile} = { [join [list out_path ".rs"] ""] } {
										writefile rsfile rscode
										rustc -O --crate-name xsh_prog -o out_path rsfile
										with {rc} = { [last-exit-code] } {
											rm -f rsfile
											if [eq rc 0] { id 0 } else { exit rc }
										}
									}
								}
							}
						}
					} else {
						with {ccode} = { [compile_source src] } {
							if [eq mode "emit-c"] {
								if [eq out_path "a.out"] { put ccode } else { writefile out_path ccode }
							} else {
								with {rdir cfile} = { [resolve_rt_dir rt_dir "xsh_rt.h"] [join [list out_path ".c"] ""] } {
									writefile cfile ccode
									clang -O2 [join [list "-I" rdir] ""] -o out_path cfile -lm -lpthread
									with {rc} = { [last-exit-code] } {
										rm -f cfile
										if [eq rc 0] { id 0 } else { exit rc }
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
