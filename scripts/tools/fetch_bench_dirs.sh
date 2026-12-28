#!/usr/bin/env bash
# Fetch the BENCH directories of the numbered solve3D runs in one project.
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: fetch_bench_dirs.sh [-n] [HOST:]PROJECT [LOCAL_DEST]

Copy PROJECT/N_solve3D/BENCH/ to LOCAL_DEST/N_solve3D/BENCH/ with rsync.
LOCAL_DEST defaults to the current directory. Use a separate destination
for each machine and dataset. Repeating a fetch updates changed files and
leaves other local files in place.

  -n  Show what would be transferred without writing anything.
  -h  Show this help.

Examples:
  fetch_bench_dirs.sh -n blackwell:/data/PorF ./bench/Blackwell/PorF
  fetch_bench_dirs.sh cpu:/data/PorF ./bench/CPU/PorF
  fetch_bench_dirs.sh ~/Processing/PorF ./bench/M5/PorF
EOF
}

dry_run=0
while getopts "nh" opt; do
    case "$opt" in
        n) dry_run=1 ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 1 ;;
    esac
done
shift $((OPTIND - 1))
if [[ $# -lt 1 || $# -gt 2 || -z ${1:-} ]]; then
    usage >&2
    exit 1
fi
src=${1%/}
dest=${2:-.}
if [[ $dest == *:* ]]; then
    echo "error: destination must be local" >&2
    exit 1
fi
opts=(-rtvmO)
if (( dry_run )); then
    opts+=(--dry-run)
else
    mkdir -p -- "$dest"
fi

# Anchor the selection at the project root. A glob's * also matches letters,
# so exclude mixed prefixes before admitting runs. Prune runs without reports.
rsync "${opts[@]}" \
    --exclude='/[0-9]*[!0-9]*_solve3D/' \
    --include='/[0-9]*_solve3D/' \
    --include='/[0-9]*_solve3D/BENCH/' \
    --include='/[0-9]*_solve3D/BENCH/**' \
    --exclude='*' \
    -- "$src/" "$dest/"
