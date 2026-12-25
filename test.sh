#!/bin/sh
set -eu
CDPATH='' cd -P "$(dirname "$0")"
root=$PWD
mkdir -p dist
prefix=$(mktemp -d "$root/dist/test install.XXXXXX")
cd "$prefix"
mkdir bin
export PATH="$prefix/bin:$PATH"
HOME="$prefix" PREFIX='' "$root/install.sh"
for tool in xsh xshc; do
	test "$(command -v "$tool")" = "$prefix/bin/$tool"
done

expected='Starting demo
1 2 3 4
Hello user
1 2 3 4'
actual=$(xsh "$root/examples/demo.xsh")
if [ "$actual" = "$expected" ]; then
	printf '%s\n' 'Installed xsh passed the demo.'
else
	printf 'Expected:\n%s\nGot:\n%s\n' "$expected" "$actual" >&2
	exit 1
fi
for file in xsh_rt.h xsh_rt.rs; do
	cmp "$root/compiler/runtime/$file" "$prefix/share/xsh/$file"
done
cmp "$root/stdlib.xsh" "$prefix/share/xsh/stdlib.xsh"
xshc -emit-c -o demo.c "$root/examples/demo.xsh"
"${CC:-cc}" -O2 -D_DEFAULT_SOURCE -I"$prefix/share/xsh" demo.c -o demo -lm -pthread
./demo
