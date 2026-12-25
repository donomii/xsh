#!/usr/bin/env xsh
cd $XSH_SCRIPT_DIR

func must_ok {msg |
	if [eq [last-exit-code] 0] {
		id 0
	} else {
		puts [join [list "test-website failed: " msg] ""]
		exit 1
	}
}

with {base tmp1 tmp2} = {
	[join [list "file://" $XSH_SCRIPT_DIR "/website"] ""]
	[trimRight [lindex [mktemp -d] 1]]
	[trimRight [lindex [mktemp -d] 1]]
} {
	# 1. Test prebuilt Universal 2 macOS installation + AOT compilation across symlinked xshc
	env [join [list "HOME=" tmp1] ""] [join [list "XSH_INSTALL_BASE=" base] ""] /bin/sh website/install.sh
	must_ok "install prebuilt macOS archive"

	with {xsh_bin xshc_bin sample out_bin} = {
		[join [list tmp1 "/.local/bin/xsh"] ""]
		[join [list tmp1 "/.local/bin/xshc"] ""]
		[join [list tmp1 "/check.xsh"] ""]
		[join [list tmp1 "/check_bin"] ""]
	} {
		writefile sample [join [list "func sum {n a | if [eq n 0] { return a } else { sum [- n 1] [+ a n] }}" [chr 10] "puts [sum 100 0]" [chr 10]] ""]
		with {interp_res} = { [xsh_bin sample] } {
			if [eq [trimRight [lindex interp_res 1]] "5050"] {
				id 0
			} else {
				puts [join [list "unexpected interpreter output: " [lindex interp_res 1]] ""]
				rm -rf tmp1 tmp2
				exit 1
			}
		}
		xshc_bin -o out_bin sample
		must_ok "compile sample with installed xshc"
		with {comp_res} = { [out_bin] } {
			if [eq [trimRight [lindex comp_res 1]] "5050"] {
				id 0
			} else {
				puts [join [list "unexpected compiled output: " [lindex comp_res 1]] ""]
				rm -rf tmp1 tmp2
				exit 1
			}
		}
	}

	# 2. Test POSIX C11 source-bootstrap installation path (Linux/BSD fallback)
	env [join [list "HOME=" tmp2] ""] [join [list "XSH_INSTALL_BASE=" base] ""] "XSH_FROM_SOURCE=1" /bin/sh website/install.sh
	must_ok "install from C11 source archive"

	with {src_xsh} = { [join [list tmp2 "/.local/bin/xsh"] ""] } {
		with {res} = { [src_xsh -c "puts [json-encode [dict-from {\"ok\" 1}]]"] } {
			if [eq [trimRight [lindex res 1]] "{\"ok\":1}"] {
				id 0
			} else {
				puts [join [list "unexpected source-built output: " [lindex res 1]] ""]
				rm -rf tmp1 tmp2
				exit 1
			}
		}
	}

	rm -rf tmp1 tmp2
	puts "Verified website/install.sh (prebuilt Universal 2 + C11 source bootstrap) and installed xsh/xshc."
}
