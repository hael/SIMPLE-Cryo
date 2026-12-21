#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 || -z ${1:-} ]]; then
    echo "usage: pixi run build-nice-server SERVER" >&2
    exit 2
fi

server=$1
shift
if [[ ! $server =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; then
    echo "nice_server_build.sh: invalid server prefix: $server" >&2
    exit 2
fi

exec ./compile_gui.sh \
    -DNICE=YES \
    -DUSE_ARCHOPT=OFF \
    "-DNICE_FQDN=${server}.ncifcrf.gov" \
    "$@"
