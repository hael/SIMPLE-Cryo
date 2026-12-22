# The library built interfaces first: `scripts/simple_lib_build.py`

Status, 2026-12-21: built and measured on `fwl-c142338` in a scratch copy of the tree, through Pixi's CMake 4.5.1 and
the system's 3.26.5; committed at the maintainer's request (`cf49557ff`). Base: `9be289ab3`. Follows:
[two_phase_build.md](two_phase_build.md) and its [report](two_phase_build_report.md). Not measured: macOS (section 6).

## 1. Why

The maintainer, 2026-12-21, after the run `two_phase_build`: "If you have a faster compilation env I want it." The run
had shown, byte for byte, that compiling every module's interface first and the objects behind them in any order takes
the library's clean compile phase from 126.8 s to 66.6 s at 40 jobs on the 40-core build host. Its fixed bar, set at
80 jobs, failed only because 80 processes oversubscribe 40 cores (75.7 s).

## 2. Contract

- The library's objects are compiled with the commands CMake generates for its sources: same flags, definitions,
  include and module directories. They equal make's objects, with one deliberate difference: `__FILENAME__` is the
  source's base name. Make's expansion of the define in `cmake/CompilerConfig.cmake` left a backslash in front of it
  (`\simple_string.f90` in an error message); only library sources use it.
- The module files in `build/modules` are those a full compile writes (`-fsyntax-only` writes the same ones; the run
  compared 1,673 of 1,673).
- A rebuild compiles a source again when its command, its text or a file it includes changed, or when a module file
  it reads changed, including a module of mlx-fortran or gtk-fortran on its include path. A module file is rewritten
  by gfortran only when its content changes, so a body edit compiles one source. A rebuild's objects and modules
  equal those of a build from nothing at the same path.
- The executables, the generators, the tests and the install are unchanged: CMake and make build them as before.
- `compile_clean.sh`, `compile_debug.sh`, `compile_gui.sh` and `recompile.sh` take the same options and run the same
  sequence.

## 3. Design

- `src/CMakeLists.txt`: `simple_lib_sources`, an object library excluded from the build, carries what the library
  target carried (sources, module directory, position-independent code, link interface, include directories, the
  gtk-fortran modules). CMake writes its compile commands to `compile_commands.json` and never builds it.
  `simple_lib`, a custom target in `ALL`, runs the script after the generators (`simple_args`, `simple_ui_defaults`,
  `simple_git`) and the dependency builds. `${SIMPLELIB}` is an imported static library that names the archive, with
  the old target's include directories and link interface, and `IMPORTED_LINK_INTERFACE_LANGUAGES` so that a link
  adds the C++ runtime of the STAR reader. The archive is installed where the library target installed it.
- `scripts/simple_lib_build.py` (Python 3.7, standard library):
  - reads the commands of `simple_lib_sources`, rewrites `-o` into its own directory (`build/src/simple_lib/`) and
    `-J` per task, and gives `__FILENAME__` the base name;
  - scans each source for `module`, `submodule`, `use` and `include` lines (no module of the library is declared
    inside `#if`; a `use` inside one only adds an edge), and builds the import graph;
  - runs, with N jobs, an interface task (`-fsyntax-only`, writing `build/modules`) for every source whose module
    another library source reads, and an object task for every source, each as soon as the interfaces it reads exist;
    a source nothing in the library reads writes its module files with its object, for the executables. Interfaces
    start first, then the longest chain behind a task, on the last build's durations (a clean build estimates them
    from the source's size);
  - with fewer than 20 jobs compiles each source once, in dependency order, longest chain first (section 5);
  - takes its jobs from `SIMPLE_BUILD_JOBS`, else make's `-j` (MAKEFLAGS), capped at the physical cores (and the CPU
    affinity);
  - keeps per source the key of its last interface and object compile (command, text, included files) and the
    versions (time stamp and size) of the module files each read; a task runs again when either differs;
  - on a failed compile prints its errors once, starts nothing new, lets the running compiles end, keeps the state of
    what succeeded and leaves the archive untouched; it removes the object and module files of a source that left the
    library; it rewrites the archive only when an object or the list of members changed, so a build with nothing
    changed relinks nothing;
  - runs each compile through `CMAKE_<LANG>_COMPILER_LAUNCHER`, so `scripts/profile_build.sh` records it.
- `scripts/profile_build.sh`: `touch` appends a comment line (a time stamp alone compiles nothing) and restores the
  file; both `touch` and `probe` match the script's output.
- `scripts/test_review_dossier.py`: the test inventory, which `make` regenerates after any edit of a source, script
  or note, searched every documentation file once per test (57 regular expressions over 800 files, 11 of its 13 s).
  One pattern for all tests gives the same inventory byte for byte in 2.2 s. It ran beside the library build, so it
  set a 13 s floor under every rebuild.

## 4. Validation

- `scripts/tests/test_simple_lib_build.py`, in the static gate (1.6 s): the command splitter against `shlex` (the
  script's own is 2 s faster over the library), the `__FILENAME__` rewrite, the scanner, the `-j` of MAKEFLAGS, and
  whole builds of a toy library in both modes through a stand-in compiler that keeps gfortran's contract on module
  files: a clean build, a build with nothing changed (no compile), a body edit (one source), an interface edit (its
  readers and not theirs), a missing module file, a new version of another library's module, the removal of a source
  (its object, module and archive member go), a failed compile (archive untouched, the next build catches up), and
  the rebuilt objects against a fresh build's. Planted defects fail it: module versions that never change (the stale
  objects differ from a fresh build's), and readers of another library's modules not tracked.
- A full `compile_clean.sh` in a scratch copy (`~/tmp/tpb/S`): static gate, configure, build, fast gate 15 of 15,
  install.
- Ten rebuild cases in that copy (section 5), then the library built from nothing at the same path: 1,033 of 1,033
  objects and 1,684 of 1,684 module files (decompressed) identical.
- The UI defaults, the codebase map and the test inventory regenerate as before; the inventory equals the old
  script's byte for byte.

## 5. Measurements (`fwl-c142338`: 40 cores, 80 hardware threads, GNU Fortran 15.2.1, Release with tests and MLX)

Make's numbers are the run's (`two_phase_build_report.md`, 2026-12-21, medians, 80 jobs).

| | make | `simple_lib_build.py` |
| --- | --- | --- |
| library compile phase, clean | 125.9 s | 68.6 s (40 jobs, interfaces first) |
| `compile_clean.sh` whole (static gate, configure, build, fast gate, install) | about 164 s and the install | 127.7 s |
| `make` with nothing changed | 0.35 s | 0.59 s, no compile |
| comment appended to `simple_commanders_refine3D.f90` | 20.8 s (a `touch`) | 21.1 s |
| interface change in `simple_commanders_refine3D.f90` | 40.3 s | 23.4 s |
| interface change in `simple_polarft_calc.f90` | 102.6 s | 56.6 s |
| interface change in `simple_oris.f90` | 118.0 s | 68.4 s |
| a `touch` of a commander | 20.8 s | 13.4 s, no compile: the test inventory (now 2.2 s) |

One build each; the rebuild cases ran on a loaded machine (one-minute load 5 to 36, the builds' own).

Library from nothing, cores limited with `taskset` (one build each; make's library Fortran phase from
`profile_build.sh` in the run's tree, 40 cores from the run):

| Cores | make | one pass | interfaces first |
| --- | --- | --- | --- |
| 12 | 312.1 s | 174.1 s | 201.4 s |
| 16 | | 143.0 s | 160.5 s |
| 20 | | 140.8 s | 137.7 s |
| 24 | 217.9 s | 131.9 s | 113.1 s |
| 40 | 126.8 s | 124.6 s | 68.5 s |

Under 20 jobs the script compiles each source once (`TWO_PHASE_MIN_JOBS`). Its one pass beats make on few cores
because it starts the longest chain first, and make compiles each source exactly as fast (median ratio 0.99).

## 6. Open

- macOS: not built or measured. With 12 cores the script compiles each source once, longest chain first; the run
  measured that order 19 % faster than make's at 12 jobs on Linux (163.9 against 202.9 s).
- The Debug and the NICE build: built through the same targets, not yet run end to end.
- An interface change in a module many sources import still recompiles them all (786 for `simple_oris`). The run
  found 581 of them name none of `simple_oris`'s public entities; narrower imports and the umbrella API modules are
  the lever, and a run of their own.

## Progress

- 2026-12-21: integrated and measured in a scratch copy (tables above). A no-op rebuild compiled the nine readers of
  mlx-fortran's modules every time, because `simple_mlxf_refresh` copies them unchanged. Modules of other libraries
  are now versioned by content, with a test for that case.
- 2026-12-21: Pixi's CMake 4.5.1 warned that the install rule of the archive had no target it knew of; the rule names
  `simple_lib` with `BUILD_DEPENDS` from 4.5 on. `simple_lib` waits for `simple_mlxf_refresh`, which the old library
  target inherited from `mlxf::mlxf`. Clean build, fast gate (15 of 15), a 0.51 s no-op and `install_prep/all` seen
  through 4.5.1.
