#!/bin/sh
set -eu
CDPATH='' cd -P "$(dirname "$0")"
prefix=${PREFIX:-"${HOME:?Set HOME or PREFIX}/.local"}
bin=$prefix/bin
share=$prefix/share/xsh

./build.sh
mkdir -p "$bin" "$share"
install -m 644 compiler/runtime/xsh_rt.h compiler/runtime/xsh_rt.rs stdlib.xsh "$share/"
install -m 755 xsh xshc "$bin/"
printf 'Installed %s/xsh and %s/xshc\n' "$bin" "$bin"
case ":$PATH:" in
	*":$bin:"*) printf '%s\n' 'Run xsh followed by the path to your script.' ;;
	*) printf 'To run xsh by name, add %s to PATH.\n' "$bin" ;;
esac
