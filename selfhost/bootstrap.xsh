#!/usr/bin/env xsh
cd $XSH_SCRIPT_DIR

with {xshc rt tmpdir} = { ../xshc ../compiler/runtime [trimRight [lindex [mktemp -d] 1]] } {
	with {s1 s2 c2 c3} = { [join [list tmpdir "/xshc1"] ""] [join [list tmpdir "/xshc2"] ""] [join [list tmpdir "/stage2.c"] ""] [join [list tmpdir "/stage3.c"] ""] } {
		puts "C Stage 0 -> Stage 1"
		[xshc -rt rt -o s1 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		puts "C Stage 1 -> stage2.c + Stage 2"
		[s1 -rt rt -emit-c -o c2 xshc.xsh]
		[s1 -rt rt -o s2 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		puts "C Stage 2 -> stage3.c"
		[s2 -rt rt -emit-c -o c3 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		cmp -s c2 c3
		if [eq [last-exit-code] 0] {
			puts "PASS C fixed-point: stage2.c == stage3.c"
		} else {
			puts "FAIL C fixed-point"
			rm -rf tmpdir
			exit 1
		}
	}

	with {rs1 rs2 r2 r3} = { [join [list tmpdir "/xshc_rs1"] ""] [join [list tmpdir "/xshc_rs2"] ""] [join [list tmpdir "/stage2.rs"] ""] [join [list tmpdir "/stage3.rs"] ""] } {
		puts "Rust Stage 0 -> Stage 1"
		[xshc -rt rt -rs -o rs1 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		puts "Rust Stage 1 -> stage2.rs + Stage 2"
		[rs1 -rt rt -emit-rs -o r2 xshc.xsh]
		[rs1 -rt rt -rs -o rs2 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		puts "Rust Stage 2 -> stage3.rs"
		[rs2 -rt rt -emit-rs -o r3 xshc.xsh]
		if [eq [last-exit-code] 0] { id 0 } else { rm -rf tmpdir; exit 1 }

		cmp -s r2 r3
		if [eq [last-exit-code] 0] {
			puts "PASS Rust fixed-point: stage2.rs == stage3.rs"
		} else {
			puts "FAIL Rust fixed-point"
			rm -rf tmpdir
			exit 1
		}
	}

	rm -rf tmpdir
}
puts "All C and Rust self-hosting bootstrap checks passed."
