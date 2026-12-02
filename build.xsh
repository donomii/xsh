#!/usr/bin/env xsh
cd $XSH_SCRIPT_DIR

if [file-exists? "./xshc"] {
	id 0
} else {
	puts "Bootstrapping xshc from bootstrap/xshc.c..."
	cc -O2 -Icompiler/runtime -o xshc bootstrap/xshc.c -lm -lpthread
	if [eq [last-exit-code] 0] { id 0 } else { exit [last-exit-code] }
}

puts "Building xshc..."
./xshc -o xshc.new selfhost/xshc.xsh
if [eq [last-exit-code] 0] { id 0 } else { exit [last-exit-code] }
rm -f xshc
mv xshc.new xshc

puts "Building xsh..."
./xshc -o xsh.new selfhost/xsh_interp.xsh
if [eq [last-exit-code] 0] { id 0 } else { exit [last-exit-code] }
rm -f xsh
mv xsh.new xsh

puts "Done: ./xshc and ./xsh"
exit 0
