#!/bin/sh
set -eu
CDPATH='' cd -P "$(dirname "$0")"

compile() {
	"${CC:-cc}" -O2 -D_DEFAULT_SOURCE -Icompiler/runtime "$1" -o "$2" -lm -pthread
}

mkdir -p dist/bootstrap
printf '%s\n' 'Bootstrapping xshc...'
compile bootstrap/xshc.c dist/bootstrap/seed
dist/bootstrap/seed -emit-c -o dist/bootstrap/xshc.c selfhost/xshc.xsh
compile dist/bootstrap/xshc.c dist/bootstrap/xshc

printf '%s\n' 'Building xsh...'
dist/bootstrap/xshc -emit-c -o dist/bootstrap/xsh.c selfhost/xsh_interp.xsh
compile dist/bootstrap/xsh.c dist/bootstrap/xsh

mv -f dist/bootstrap/xshc ./xshc
mv -f dist/bootstrap/xsh ./xsh
printf 'Built %s/xsh and %s/xshc\n' "$PWD" "$PWD"
