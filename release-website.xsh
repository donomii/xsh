#!/usr/bin/env xsh
cd $XSH_SCRIPT_DIR

func check_ok {msg |
	if [eq [last-exit-code] 0] {
		id 0
	} else {
		puts [join [list "release-website failed: " msg] ""]
		exit 1
	}
}

with {ver tmpdir webdir} = { "v0.1.1" [trimRight [lindex [mktemp -d] 1]] [join [list $XSH_SCRIPT_DIR "/website"] ""] } {
	with {srcdir pkgdir mac_tar src_tar} = {
		[join [list tmpdir "/src"] ""]
		[join [list tmpdir "/xsh-" ver] ""]
		[join [list webdir "/xsh-" ver "-macos-universal2.tar.gz"] ""]
		[join [list webdir "/xsh-" ver "-source.tar.gz"] ""]
	} {
		mkdir -p srcdir webdir [join [list pkgdir "/bin"] ""] [join [list pkgdir "/share/xsh"] ""]
		check_ok "create staging directories"

		git archive --format=tar.gz [join [list "--prefix=xsh-" ver "/"] ""] -o src_tar HEAD
		check_ok "export source archive from HEAD"

		tar -xzf src_tar --strip-components=1 -C srcdir
		check_ok "extract clean HEAD source"

		clang -O2 -D_DEFAULT_SOURCE [join [list "-I" srcdir "/compiler/runtime"] ""] [join [list srcdir "/bootstrap/xshc.c"] ""] -o [join [list tmpdir "/seed"] ""] -lm -pthread
		check_ok "compile bootstrap seed"

		[join [list tmpdir "/seed"] ""] -emit-c -o [join [list tmpdir "/xshc_stage1.c"] ""] [join [list srcdir "/selfhost/xshc.xsh"] ""]
		check_ok "translate stage1 xshc.c"

		clang -O2 -D_DEFAULT_SOURCE [join [list "-I" srcdir "/compiler/runtime"] ""] [join [list tmpdir "/xshc_stage1.c"] ""] -o [join [list tmpdir "/xshc_host"] ""] -lm -pthread
		check_ok "compile host xshc"

		[join [list tmpdir "/xshc_host"] ""] -emit-c -o [join [list tmpdir "/xshc.c"] ""] [join [list srcdir "/selfhost/xshc.xsh"] ""]
		check_ok "translate self-hosted xshc.c"

		[join [list tmpdir "/xshc_host"] ""] -emit-c -o [join [list tmpdir "/xsh.c"] ""] [join [list srcdir "/selfhost/xsh_interp.xsh"] ""]
		check_ok "translate self-hosted xsh.c"

		clang -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -D_DEFAULT_SOURCE [join [list "-I" srcdir "/compiler/runtime"] ""] [join [list tmpdir "/xshc.c"] ""] -o [join [list pkgdir "/bin/xshc"] ""] -lm -pthread
		check_ok "compile Universal 2 xshc"

		clang -O2 -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -D_DEFAULT_SOURCE [join [list "-I" srcdir "/compiler/runtime"] ""] [join [list tmpdir "/xsh.c"] ""] -o [join [list pkgdir "/bin/xsh"] ""] -lm -pthread
		check_ok "compile Universal 2 xsh"

		foreach bin_name {xsh xshc} {
			with {target} = { [join [list pkgdir "/bin/" bin_name] ""] } {
				with {archs} = { [trimRight [lindex [lipo -archs target] 1]] } {
					if [eq archs "x86_64 arm64"] {
						id 0
					} else {
						if [eq archs "arm64 x86_64"] {
							id 0
						} else {
							puts [join [list "expected Universal 2 slices on " target ", got: " archs] ""]
							rm -rf tmpdir
							exit 1
						}
					}
				}
				codesign --force --sign - target
				check_ok [join [list "ad-hoc sign " bin_name] ""]
				codesign --verify --strict target
				check_ok [join [list "verify signature on " bin_name] ""]
			}
		}

		install -m 644 [join [list srcdir "/compiler/runtime/xsh_rt.h"] ""] [join [list srcdir "/compiler/runtime/xsh_rt.rs"] ""] [join [list srcdir "/stdlib.xsh"] ""] [join [list pkgdir "/share/xsh/"] ""]
		check_ok "copy runtime headers and stdlib"

		install -m 644 [join [list srcdir "/LICENSE"] ""] [join [list pkgdir "/LICENSE"] ""]
		check_ok "copy LICENSE"

		tar -czf mac_tar -C tmpdir [join [list "xsh-" ver] ""]
		check_ok "create macOS Universal 2 archive"

		puts [trimRight [lindex [shasum -a 256 mac_tar src_tar] 1]]
		puts [trimRight [lindex [ls -lh mac_tar src_tar] 1]]
		rm -rf tmpdir
	}
}
