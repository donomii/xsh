#!/bin/sh
set -eu
CDPATH='' cd -P "$(dirname "$0")"
exec ./run.sh examples/demo.xsh
