#!/usr/bin/env bash
# scripts/check_tree.sh -- the static gate: every check that needs no compiler, in seconds.
#
#     scripts/check_tree.sh [PYTHON]        (default: python3 if 3.7+, else the newest usable python3.N)
#
# Runs, and fails on the first that fails:
#   test_align_fortran_decls.py   the declaration formatter's own tests
#   test_build_scripts.py         build order, options and error propagation
#   test_simple_lib_build.py      the library build: its parsers, and rebuilds of a toy library with a stand-in compiler
#   test_preprocess_bench.py    preprocessing timings, motion and CTF products
#   test_probe_entity_users.py    the compiler probe's type lookup
#   test_stop_hook.py             the Stop hook of Claude Code sessions (scripts/house/on_stop.sh), which runs this gate
#   test_command_reference.py     the generator of the site's program pages, on a small registry
#   test_default_audit.py         the values the generator of the UI's defaults resolves
#   test_push_review.py           the Review-before-push line: the list of unpushed commits and the two git hooks
#   test_solve2d_timings.py       the paired CPU and GPU tables for solve2D
#   test_solve3d_timings.py       the stage timing tables for repeated solve3D runs
#   house/check.py all            the checks shared with XEMA and mlx-fortran (scripts/house/) and SIMPLE's own
#                                 (scripts/checks/); --list names them, scripts/simple_check.py is the same by hand
# Warn about untracked sources, pages and scripts, then run test_autodetect_gcc.py with stand-in drivers.
# Missing CMake leaves just that suite untested (status 2). A failed check returns 1.
# Builds run this before compilation, standalone fast gates before tests, and CI on every push.
. "$(dirname "$0")/house/gate.sh"
gate_start "$@"
gate_run -m unittest discover -s scripts/tests -p test_align_fortran_decls.py
gate_run -m unittest discover -s scripts/tests -p test_build_scripts.py
gate_run -m unittest discover -s scripts/tests -p test_simple_lib_build.py
gate_run -m unittest discover -s scripts/tests -p test_preprocess_bench.py
gate_run -m unittest discover -s scripts/tests -p test_probe_entity_users.py
gate_run -m unittest discover -s scripts/tests -p test_stop_hook.py
gate_run -m unittest discover -s scripts/tests -p test_command_reference.py
gate_run -m unittest discover -s scripts/tests -p test_default_audit.py
gate_run -m unittest discover -s scripts/tests -p test_push_review.py
gate_run -m unittest discover -s scripts/tests -p test_solve2d_timings.py
gate_run -m unittest discover -s scripts/tests -p test_solve3d_timings.py
gate_run scripts/house/check.py all
gate_untracked src production
if ! command -v cmake >/dev/null 2>&1; then
    echo "check_tree: NOT RUN: cmake is required for the compiler selection tests" >&2
    exit 2
fi
gate_run -m unittest discover -s scripts/tests -p test_autodetect_gcc.py
gate_end
