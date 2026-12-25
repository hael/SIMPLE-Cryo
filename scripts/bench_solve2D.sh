#!/usr/bin/env bash
# bench_solve2D.sh: solve2D on the CPU (mlx=no) and on the GPU (mlx=yes) from one project, packed to bring back.
#   bash scripts/bench_solve2D.sh <name> <project.simple> ncls=<n> mskdiam=<A> [further keys, given to both routes]
#   SEEDS="1 2 3" (default)   LAYOUT="nparts=0" (default; for example LAYOUT="nparts=4 nthr=16")
# Every run starts from its own copy of the project, in ./<name>/; the project given is not changed.
# The result is ./<name>.tar.gz. The first GPU run fills the kernel cache and is marked warmup: it is not a timing.
set -u
[ $# -ge 4 ] || { sed -n 2,6p "$0"; exit 2; }
name=$1; proj=$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2"); shift 2
[ -f "$proj" ] || { echo "no project $proj"; exit 2; }
command -v simple_exec > /dev/null || { echo "simple_exec is not on PATH: source build/add2.bashrc"; exit 2; }
[ -e "$name" ] && { echo "$name exists: choose another name"; exit 2; }
seeds=${SEEDS:-1 2 3}; layout=${LAYOUT:-nparts=0}
mkdir "$name" && cd "$name" || exit 1
top=$PWD
{ date; hostname; uname -a; command -v simple_exec; } > machine.txt 2>&1
simple_exec prg=info_machine >> machine.txt 2>&1
command -v lscpu      > /dev/null && lscpu      >> machine.txt 2>&1
command -v nvidia-smi > /dev/null && nvidia-smi >> machine.txt 2>&1
echo "run rc wall_s load_before" > runs.txt
run() { # run <directory> <seed> <keys...>
    local d=$top/$1 seed=$2 load t0 rc mon=; shift 2
    mkdir "$d" && cp "$proj" "$d/input.simple" && cd "$d" || exit 1
    load=$(uptime | sed 's/.*average[s]*: *//')
    echo "SIMPLE_SEED=$seed simple_exec prg=solve2D projfile=input.simple $*" > command.txt
    if command -v nvidia-smi > /dev/null; then
        nvidia-smi --query-gpu=timestamp,memory.used,utilization.gpu,power.draw --format=csv -l 1 > nvidia.csv 2>&1 & mon=$!
    fi
    t0=$(date +%s)
    SIMPLE_SEED=$seed simple_exec prg=solve2D projfile=input.simple "$@" > solve2D.log 2>&1; rc=$?
    echo "$(basename "$d") $rc $(( $(date +%s) - t0 )) $load" | tee -a "$top/runs.txt"
    [ -n "$mon" ] && { kill "$mon"; wait "$mon" 2> /dev/null; }
    cd "$top" || exit 1
}
run warmup_gpu 1 "$@" $layout mlx=yes
for s in $seeds; do
    run "gpu_s$s" "$s" "$@" $layout mlx=yes
    run "cpu_s$s" "$s" "$@" $layout mlx=no
done
grep -aH 'STAGE . FRC' */solve2D.log > stages.txt
# logs, bench records, class populations and the last class averages; no intermediate stacks
{ ls -d ./*.txt ./*/command.txt ./*/solve2D.log ./*/nvidia.csv
  ls -d ./*/*_solve2D/BENCH ./*/*_solve2D/RESIDENT_PART_* ./*/*_solve2D/clusters2D_iter*.star ./*/*_solve2D/classdoc_ranked.txt
  ls -d ./*/*_solve2D/frcs.bin
  for d in ./*/*_solve2D; do ls "$d"/cavgs_iter*.jpg | tail -1; done; } 2> /dev/null > pack.list
tar czf "../$name.tar.gz" -T pack.list && echo "bring back: $(cd .. && pwd)/$name.tar.gz ($(du -h "../$name.tar.gz" | cut -f1))"
