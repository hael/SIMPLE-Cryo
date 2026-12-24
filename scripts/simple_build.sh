# Shared by compile_clean.sh, compile_debug.sh, compile_gui.sh and recompile.sh, and by the Pixi tasks that call them.
# A build runs inside the checkout's Pixi environment (pixi.toml) when Pixi is installed, so that every route compiles
# with the same toolchain into the one build/. Without Pixi, or with SIMPLE_NO_PIXI=1, it uses the compilers on PATH.
# The environment is cuda on a host that runs it (simple_pixi_env), default otherwise; SIMPLE_PIXI_ENV names one.
# A script that a Pixi task or shell started in another of the checkout's environments reruns in the build's own.
# Keep this compatible with the system Bash on macOS.
source "$(dirname "${BASH_SOURCE[0]}")/simple_build_jobs.sh" || exit $?

simple_build_usage() {
    local options='[--exclude-tests] [--exclude-gtk] [--exclude-mlx]'
    case "$1" in
        debug) options="$options [--traps]" ;;
        incremental) options='[--with-tests | --exclude-tests] [--no-gate] [--reconfigure] [--build-dir DIR]' ;;
    esac
    echo "usage: ${0##*/} $options [--exclude-archopt] [--jobs N] [-DNAME=VALUE ...]"
    echo "--exclude-archopt disables native CPU tuning for mixed clusters. -DNAME=VALUE is passed to CMake."
    echo "Default jobs: available CPUs, or CMAKE_BUILD_PARALLEL_LEVEL when set."
    if [[ $1 == incremental ]]; then
        echo "Compiles what changed and installs, the fastest way: no tests, no static checks, no fast gate."
        echo "--with-tests builds the tests, runs the static checks and the fast gate (before a commit);"
        echo "--no-gate leaves the gate out. Keeps the tree's build type: switch it with compile_clean.sh or"
        echo "compile_debug.sh. SIMPLE_BUILD_DIR or --build-dir selects another configured tree."
    else
        echo "Recreates build/ after static checks pass, with the tests and the fast gate."
        echo "--exclude-tests skips building and running tests."
    fi
    echo "Runs in a Pixi environment when Pixi is installed, from a Pixi task too: cuda on a Linux host whose NVIDIA"
    echo "driver runs it (not with --exclude-mlx), else default; recompile.sh keeps the tree's. SIMPLE_PIXI_ENV names"
    echo "one, SIMPLE_NO_PIXI=1 none."
}

# simple_pixi_env ROOT BUILD MODE MLX: the Pixi environment of a build. SIMPLE_PIXI_ENV when set; for an incremental
# build the environment whose Fortran compiler configured BUILD; otherwise cuda when MLX is not excluded and the host
# runs that environment (Linux, a visible NVIDIA GPU whose driver runs its CUDA: scripts/mlx_cuda_preflight.py),
# and default when not.
simple_pixi_env() {
    local cached
    if [[ -n ${SIMPLE_PIXI_ENV:-} ]]; then
        printf '%s\n' "$SIMPLE_PIXI_ENV"
    elif [[ $3 == incremental ]]; then
        cached=$(sed -n 's/^CMAKE_Fortran_COMPILER:[A-Z]*=//p' "$2/CMakeCache.txt" 2>/dev/null || true)
        case $cached in
            */.pixi/envs/*/bin/*) cached=${cached%/bin/*}; printf '%s\n' "${cached##*/}" ;;
            *) echo default ;;
        esac
    elif [[ $4 != OFF && $(uname -s) == Linux ]] &&
            python3 -I "$1/scripts/mlx_cuda_preflight.py" --pixi-cuda "$1/pixi.toml" >/dev/null 2>&1; then
        echo "${0##*/}: this host's NVIDIA GPU runs Pixi's cuda environment: building there" \
             "(SIMPLE_PIXI_ENV=default for the default one)." >&2
        echo cuda
    else
        echo default
    fi
}

# The Pixi executable, from PATH or where Pixi's installer puts it; nothing when Pixi is not installed.
simple_pixi() {
    if command -v pixi; then return 0; fi
    if [[ -x $HOME/.pixi/bin/pixi ]]; then printf '%s\n' "$HOME/.pixi/bin/pixi"; fi
}

# simple_pixi_active ROOT: whether this shell is already inside a Pixi environment of the checkout at ROOT.
simple_pixi_active() {
    [[ -n ${PIXI_PROJECT_ROOT:-} && -d $PIXI_PROJECT_ROOT ]] || return 1
    [[ $(cd "$PIXI_PROJECT_ROOT" && pwd -P) == "$(cd "$1" && pwd -P)" ]]
}

# simple_same_compiler A B: whether two compiler paths name the same file in the same directory, symlinked
# directories resolved.
simple_same_compiler() {
    [[ $(basename "$1") == "$(basename "$2")" ]] || return 1
    [[ $(simple_physical_dir "$1") == "$(simple_physical_dir "$2")" ]]
}

# The directory of a path with symlinks resolved, or as written when it does not exist.
simple_physical_dir() {
    (cd "$(dirname "$1")" 2>/dev/null && pwd -P) || dirname "$1"
}

# NICE's NumPy wheels need Python 3.10 to 3.13 with sqlite3 and venv.
simple_nice_python() {
    local candidate path
    local candidates=(python3.12 python3.13 python3.11 python3.10 python3)
    if [[ -n ${NICE_PYTHON3:-} ]]; then candidates=("$NICE_PYTHON3"); fi
    for candidate in "${candidates[@]}"; do
        path=$(command -v "$candidate") || continue
        if "$path" -c 'import sqlite3, sys, venv; raise SystemExit(0 if (3, 10) <= sys.version_info[:2] < (3, 14) else 1)' >/dev/null 2>&1; then
            printf '%s\n' "$path"
            return 0
        fi
    done
    echo "NICE requires Python 3.10-3.13 with sqlite3 and venv. Install Python 3.12 or set NICE_PYTHON3." >&2
    return 1
}

simple_build() {
    set -euo pipefail
    local mode=$1 root build jobs="" tests=ON gtk=ON mlx=auto traps=OFF gate=yes reconfigure=no static=yes
    local sources stamp python gate_python="" archopt=auto no_gate=no
    local options cached compiler pixi environment="" have_tests prefix retired
    local cmake_defs=() args=("${@:2}")
    shift
    root=$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
    build="$root/build"
    # The incremental build is the developers' everyday one: the fastest by default, the tests on request.
    if [[ $mode == incremental ]]; then
        build=${SIMPLE_BUILD_DIR:-$build}
        tests=OFF
        gate=no
        static=no
    fi

    while (( $# )); do
        case "$mode:$1" in
            *:-h|*:--help) simple_build_usage "$mode"; return 0 ;;
            *:-D?*=*) cmake_defs+=("$1"); reconfigure=yes ;;
            *:--jobs|*:-j)
                if [[ -z ${2:-} ]]; then echo "${0##*/}: --jobs requires a positive integer" >&2; return 1; fi
                jobs=$2
                shift ;;
            *:--jobs=) echo "${0##*/}: --jobs requires a positive integer" >&2; return 1 ;;
            *:--jobs=*) jobs=${1#*=} ;;
            *:--exclude-archopt) archopt=OFF; reconfigure=yes ;;
            incremental:--with-tests) tests=ON; gate=yes; static=yes ;;
            incremental:--exclude-tests) tests=OFF; gate=no; static=no ;;
            incremental:--no-gate) no_gate=yes ;;
            incremental:--reconfigure) reconfigure=yes ;;
            incremental:--build-dir)
                if [[ -z ${2:-} ]]; then echo "recompile.sh: --build-dir requires a directory" >&2; return 1; fi
                build=$2
                shift ;;
            debug:--traps) traps=ON ;;
            incremental:*) echo "${0##*/}: unknown option: $1 (see --help)" >&2; return 1 ;;
            *:--exclude-tests) tests=OFF ;;
            *:--exclude-gtk) gtk=OFF ;;
            *:--exclude-mlx) mlx=OFF ;;
            *) echo "${0##*/}: unknown option: $1 (see --help)" >&2; return 1 ;;
        esac
        shift
    done
    if [[ -f $root/pixi.toml && -z ${SIMPLE_NO_PIXI:-} ]]; then
        pixi=$(simple_pixi)
        if ! simple_pixi_active "$root"; then
            if [[ -n $pixi ]]; then
                environment=$(simple_pixi_env "$root" "$build" "$mode" "$mlx")
            else
                echo "${0##*/}: Pixi is not installed; building with the compilers on PATH (SIMPLE_NO_PIXI=1 silences this)."
            fi
        elif [[ -n $pixi && -n ${PIXI_ENVIRONMENT_NAME:-} ]]; then
            # Started inside one of the checkout's environments (a Pixi task, pixi shell): the build's own if another.
            environment=$(simple_pixi_env "$root" "$build" "$mode" "$mlx")
            if [[ $environment == "$PIXI_ENVIRONMENT_NAME" ]]; then environment=""; fi
        fi
        if [[ -n $environment ]]; then
            # The rerun keeps the choice: it neither asks the GPU again nor moves on.
            export SIMPLE_PIXI_ENV=$environment
            exec "$pixi" run --manifest-path "$root/pixi.toml" --environment "$environment" -- \
                "$root/${0##*/}" ${args[@]+"${args[@]}"}
        fi
    fi
    if [[ $no_gate == yes ]]; then gate=no; fi
    jobs=$(simple_build_jobs "$jobs")
    if [[ $build != /* ]]; then build="$PWD/$build"; fi
    options=(-S "$root" -B "$build")
    if [[ $archopt == OFF ]]; then options+=(-DUSE_ARCHOPT=OFF); fi

    case "$mode" in
        incremental)
            if [[ ! -f "$build/CMakeCache.txt" ]]; then
                echo "recompile.sh: no configured build in $build. Run ./compile_clean.sh or ./compile_debug.sh first." >&2
                return 1
            fi
            # CMake keeps the compilers of the first configure. A tree configured with another toolchain (inside
            # Pixi or outside it) is rebuilt from scratch, not mixed with this shell's libraries.
            cached=$(sed -n 's/^CMAKE_Fortran_COMPILER:[A-Z]*=//p' "$build/CMakeCache.txt")
            compiler=${FC:-$(command -v gfortran || true)}
            if [[ -n $cached && -n $compiler ]] && ! simple_same_compiler "$cached" "$compiler"; then
                echo "recompile.sh: $build was configured with $cached; this shell compiles with $compiler." >&2
                echo "Run ./compile_clean.sh (or ./compile_debug.sh) to rebuild it with this toolchain." >&2
                return 1
            fi
            gate_python=$(sed -n 's/^SIMPLE_PYTHON3:INTERNAL=//p' "$build/CMakeCache.txt")
            # The testers are library sources: tests in or out is a reconfigure and a relink, their objects kept.
            have_tests=OFF
            if grep -Eiq '^BUILD_TESTS:[A-Z]+=(ON|1|YES|TRUE)$' "$build/CMakeCache.txt"; then have_tests=ON; fi
            if [[ $tests != "$have_tests" ]]; then
                options+=("-DBUILD_TESTS=$tests")
                reconfigure=yes
            fi ;;
        clean) options+=(-DCMAKE_BUILD_TYPE=Release) ;;
        debug) options+=(-DCMAKE_BUILD_TYPE=Debug "-DSIMPLE_DEBUG_TRAPS=$traps") ;;
        gui)
            python=$(simple_nice_python)
            echo "NICE Python: $python"
            options+=(-DCMAKE_BUILD_TYPE=Release -DNICE=ON "-DPython3_EXECUTABLE:FILEPATH=$python")
            # NICE needs a temporary directory where programs can run.
            export TMPDIR="$HOME/tmp"
            mkdir -p "$TMPDIR" ;;
        *) echo "Unknown build mode: $mode" >&2; return 1 ;;
    esac

    # Catch a broken tree before replacing a working build, even without tests.
    if [[ $static == no ]]; then
        :
    elif [[ -x $gate_python ]]; then
        "$root/scripts/check_tree.sh" "$gate_python"
    else
        "$root/scripts/check_tree.sh"
    fi
    # The library globs sources at configure time. Record only a successful configure.
    sources=$(cd "$root/src" && find . -type f \( -name '*.[Ff][90][08]' -o -name '*.c' -o -name '*.cpp' \) | LC_ALL=C sort)
    stamp="$build/recompile_sources.txt"
    if [[ $mode != incremental ]]; then
        options+=(-G "Unix Makefiles" "-DBUILD_TESTS=$tests" "-DUSE_GTK=$gtk")
        if [[ $mlx == OFF ]]; then options+=(-DUSE_MLX=OFF); fi
        # Inside Pixi: the environment's Python, and the platform's flags from pixi.toml (macOS link flags).
        if simple_pixi_active "$root" && [[ -n ${CONDA_PREFIX:-} ]]; then
            if [[ $mode != gui ]]; then options+=("-DPython3_EXECUTABLE:FILEPATH=$CONDA_PREFIX/bin/python3"); fi
            # shellcheck disable=SC2206 # the variable holds separate CMake arguments
            if [[ -n ${SIMPLE_CMAKE_ARGS:-} ]]; then options+=($SIMPLE_CMAKE_ARGS); fi
        fi
        rm -rf "$root/build"
        reconfigure=yes
    fi
    options+=(${cmake_defs[@]+"${cmake_defs[@]}"})
    if [[ $reconfigure == yes || ! -f $stamp || $sources != "$(cat "$stamp")" ]]; then
        cmake "${options[@]}"
        printf '%s\n' "$sources" > "$stamp"
    fi

    make -C "$build" --no-print-directory -j"$jobs"
    if [[ $tests == ON && $gate == yes ]]; then
        "$root/scripts/run_fast_gate.sh" "$build" --after-static
    fi
    make -C "$build" --no-print-directory -j"$jobs" install
    # The executables simple_exec replaced are built no more: one left by an earlier build would run old code.
    prefix=$(sed -n 's/^CMAKE_INSTALL_PREFIX:[A-Z]*=//p' "$build/CMakeCache.txt" 2>/dev/null || true)
    for retired in private_exec stream test_exec persistent_worker; do
        rm -f "$build/production/simple_$retired" ${prefix:+"$prefix/bin/simple_$retired"}
    done
    # A tree without tests: CMake keeps the earlier test list, whose `simple_exec test=` entries this build refuses.
    if [[ $tests == OFF ]]; then
        rm -f "$build/CTestTestfile.cmake"
    fi
}
