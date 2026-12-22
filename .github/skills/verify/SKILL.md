---
name: verify
description: Use to confirm that a change to SIMPLE does what it should by building it and running it, before the work is handed over or committed. Covers the incremental build, the tests of the touched area, the fast gate, a run of the changed program, and what a pass on this machine does not show.
---

# Verifying a change in SIMPLE

A change is verified when the behaviour it was made for has been seen in a run of this build. Passing tests that
do not reach the changed code show nothing about it. A change to documents, skills or checks only needs step 1.

## 1. The static gate

```bash
scripts/check_tree.sh
```

It needs no compiler and takes seconds. The build scripts run it first and stop when it fails.

## 2. Build what changed

```bash
./recompile.sh --with-tests   # the tests built, static gate, make, the fast gate, make install
```

`--with-tests` is the form for verifying: plain `./recompile.sh`, the developers' everyday build, compiles without
the tests, the static gate and the fast gate, and removes `simple_test_exec`. `--no-gate` leaves the fast gate out.
It keeps the configuration of `build/` and its build type, and reruns CMake when a source under `src/` was added or
removed. A fresh tree, or another build type, is built by `./compile_debug.sh` or `./compile_clean.sh`. With Pixi
installed every script builds inside the checkout's Pixi environment (a scratch copy creates its own `.pixi/` on
first use); `recompile.sh` stops on a tree configured with other compilers, and `SIMPLE_NO_PIXI=1` keeps a script on
the compilers on `PATH`.

`make -C build` alone links the executables into `build/production/`. `build/bin/` changes only on
`make -C build install`, so a run from `build/bin/` after a bare `make` tests the previous build and reports no
error. Run from `build/bin/` after an install, or from `build/production/`.

## 3. The tests of the touched area

Run from an empty scratch directory, with the environment CTest gives an entry. Without it the suites that start
jobs fail on their environment assertions, and a suite leaves its run directory where it was started.

```bash
ROOT=$(git rev-parse --show-toplevel)
cd "$(mktemp -d)"
export SIMPLE_PATH=$ROOT/build SIMPLE_QSYS=local PATH=$ROOT/build/bin:$ROOT/build/scripts:$PATH
simple_test_exec test=unit_image                # one area suite
simple_test_exec test=unit_image suite=masks    # one sub-suite of it
simple_test_exec test=list                      # every test program
```

The areas: `core`, `ori`, `image`, `numerics`, `project`, `motion`, `ui`, `ipc`, `reconstruction`,
`pftc_align2D3D`, `cart_align3D`, `heterogeneity`, `parallel`, `single`, `stream`. A numerical kernel also has
its library entry (`lib_reconstruction`, `lib_cart_align3D`, `lib_polar_matching`, `lib_heterogeneity`,
`lib_single`, `lib_stream`). Each run ends in `RESULT: PASS` or `RESULT: FAIL` with the failed assertions listed
above it. Remove the scratch directory afterwards.

## 4. Run the changed program

When the change is to what a program does, run that program:

- Find the high-level entry that runs it in `src/main/commanders/test/simple_test_registry.f90` and run it with
  `simple_test_exec test=<entry>`. The entries make their own data and take minutes to hours: start a long one in
  the background and say which one is running.
- For a new or changed key, run the program once with each of its values, and once with a value it has to
  refuse. The refusal has to come from the validation, with a message that names the key.
- For a change that has to leave results as they were, compare two builds with
  `simple_test_exec test=identity target=<entry> dir1=<run of the old build> dir2=<run of the new build>`, each at
  one thread. Check with `cmp` that the two executables differ before trusting an identical result.
- For a change to the GPU route, run the same case with `mlx=no` and with `mlx=yes`. The host route is the
  reference.

Read the output a user would read (the log, the FSC, the written project), not only the exit status.

## 5. What a pass here does not show

- A pass on macOS says nothing about Linux. Report the Linux result only from output you saw.
- A pass on the base a change was built on says nothing about the tree after a rebase onto newer commits
  (`git pull --rebase`): they can add a check the change does not meet or change what it calls. Run
  `./recompile.sh --with-tests` on the rebased tree before it is pushed.
- The Python floor of the scripts (3.7) is held by CI, not by a newer interpreter on this machine.
- Two suites of `lib_reconstruction` assert that a plot was rendered. Where ghostscript, gnuplot and ImageMagick
  are missing they fail on that assertion alone, on any commit: read the list of failures before calling it a
  regression.
- Identity is never decided between thread counts: the floating-point order of the accumulators differs. Compare
  one thread with one thread.

## 6. Report

Say which build was used, which entries ran and the result line of each, what was not run and why. A step that
was slow or failed for a reason outside the change is reported as such, not left out.
