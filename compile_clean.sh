#!/bin/bash
# Clean Release build, with the tests and the fast gate. recompile.sh updates the existing build directory.
source "$(dirname "$0")/scripts/simple_build.sh" || exit $?
simple_build clean "$@"
