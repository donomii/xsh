#!/bin/sh
set -eu
CDPATH='' cd -P "$(dirname "$0")"

case ${PREFIX:-} in
	"") prefix=${HOME:?Set HOME or PREFIX}/.local
		for dir in "$HOME/.local" "$HOME" /usr/local /opt/homebrew; do
			case ":$PATH:" in
				*":$dir/bin:"*) [ -w "$dir/bin" ] || [ "$dir" = "$prefix" ] || continue ;;
				*) continue ;;
			esac
			prefix=$dir
			break
		done ;;
	/*) prefix=$PREFIX ;;
	*) printf 'PREFIX must be an absolute path, got %s\n' "$PREFIX" >&2; exit 1 ;;
esac
bin=$prefix/bin
share=$prefix/share/xsh

./build.sh
mkdir -p "$bin" "$share"
install -m 644 compiler/runtime/xsh_rt.h compiler/runtime/xsh_rt.rs stdlib.xsh "$share/"
install -m 755 xsh xshc "$bin/"
for tool in xsh xshc; do
	cmp "$tool" "$bin/$tool"
	if [ -z "${PREFIX:-}" ] && [ "$(command -v "$tool" || :)" != "$bin/$tool" ]; then
		printf 'Installed %s/%s but PATH does not select it. Put %s first on PATH.\n' "$bin" "$tool" "$bin" >&2
		exit 1
	else
		test -x "$bin/$tool"
	fi
done
printf 'Installed %s/xsh and %s/xshc\n' "$bin" "$bin"
