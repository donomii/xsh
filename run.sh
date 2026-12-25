#!/bin/sh
set -eu
root=$(CDPATH='' cd -P "$(dirname "$0")" && pwd)
case ${1-} in
	-test) exec "$root/test.sh" ;;
esac
if [ -x "$root/xsh" ]; then
	exec "$root/xsh" "$@"
else
	"$root/build.sh" >&2
	exec "$root/xsh" "$@"
fi
