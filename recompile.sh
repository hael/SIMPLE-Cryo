#!/bin/bash
# Incremental build, the everyday one: no tests by default (--with-tests before a commit). Keeps the build type.
source "$(dirname "$0")/scripts/simple_build.sh" || exit $?
simple_build incremental "$@"
