# Installation

This guide covers building SIMPLE on Linux and macOS, including Linux HPC clusters. SIMPLE uses POSIX system calls
for files, worker processes and sockets. Build from the [`master` branch](guides/development_model.md).
By default, the build runs its own tests before installation.

There are two routes. The recommended one uses [Pixi](https://pixi.prefix.dev/latest/), a package manager that puts
the compilers and libraries SIMPLE needs into a folder of the checkout, from the conda-forge channel. It needs no
administrator rights and leaves the rest of the system alone. The other route builds with compilers and libraries
you install yourself, from your system's package manager or your cluster's modules; it is described under
[Build without Pixi](#build-without-pixi). Run the commands on this page from the root of the checkout unless a
section says otherwise.

## Install with Pixi

### Requirements

=== "Linux"

    - Linux on x86-64 or ARM64 with glibc 2.28 or newer: Ubuntu 20.04, Debian 10, RHEL 8 or Rocky Linux 8, and
      their successors.
    - Git and curl.
    - About 5 GB of disk for the environment, the build, SIMPLE's caches and Pixi's package cache.
    - A network connection for the first build: it downloads the environment from conda-forge, and SIMPLE's pinned
      OpenBLAS and gtk-fortran from GitHub and FFTW from www.fftw.org.

=== "macOS"

    - macOS on Apple silicon or Intel, with Apple's Command Line Tools: `xcode-select --install` if they are not
      installed yet.
    - Git and curl, which the Command Line Tools provide.
    - About 5 GB of disk for the environment, the build, SIMPLE's caches and Pixi's package cache.
    - A network connection for the first build: it downloads the environment from conda-forge, and SIMPLE's pinned
      OpenBLAS and gtk-fortran from GitHub and FFTW from www.fftw.org.
    - On Apple silicon, [set up Xcode and Metal](#the-gpu-route-mlx) before building, or run
      `pixi run build --exclude-mlx` for a CPU-only build.

### Install Pixi

```shell
curl -fsSL https://pixi.sh/install.sh | bash
```

The installer puts `pixi` into `~/.pixi/bin` and adds that folder to `PATH` in your shell's start-up file. Open a new
terminal afterwards. [Pixi's documentation](https://pixi.prefix.dev/latest/) describes the other ways to install it.
If a later step says that the workspace needs a newer Pixi, run `pixi self-update`.

### Get the source

```shell
git clone https://github.com/hael/SIMPLE-Cryo.git
cd SIMPLE-Cryo
```

### Build and install

```shell
pixi run build
```

The first time, this command creates the environment, with exactly the package versions recorded in `pixi.lock`.
The task runs `./compile_clean.sh` in that environment: it checks the source tree, configures a fresh Release build
with tests in `build/`, compiles it and runs the fast test suites. Once they pass, it installs SIMPLE into `build/`.
Run `pixi task list` to see all tasks.

The first build takes a few minutes on a multicore workstation. SIMPLE compiles FFTW 3.3.11 in single and
double precision with `-O3 -fno-fast-math` to preserve the rounding assumptions of the numerical checks.
The executables link these archives directly. Later builds reuse FFTW and OpenBLAS from `.deps/`.
After switching from a build that used the packaged FFTW, run `pixi run build` once to relink every program.
For everyday changes, `pixi run recompile` compiles only what changed and skips the tests. The compiler
uses as many jobs as the machine has cores by default. Use `pixi run build --jobs 8` to run eight.

<figure class="figure-placeholder" style="--figure-width: 640px; --figure-ratio: 16 / 7" markdown>
<div class="figure-placeholder__box" markdown>:material-image-outline:</div>
<figcaption>Suggested image: a terminal at the end of a first <code>pixi run build</code>: the fast gate's
summary with every suite passed, then the installation into <code>build/</code>.</figcaption>
</figure>

### Load SIMPLE in your shell

```shell
source build/add2.bashrc
```

The file sets `SIMPLE_PATH` to the installation, `build/`, puts its `bin/` and `scripts/` folders on `PATH` and sets
`SIMPLE_QSYS=local`. To have SIMPLE in every new terminal, add the same line with the file's absolute path to
`~/.bashrc` or `~/.zshrc`, from the checkout:

```shell
echo "source $PWD/build/add2.bashrc" >> ~/.bashrc
```

Set `SIMPLE_EMAIL` to your own address after that line. In tcsh, source `build/add2.tcshrc` instead. You do not need
to enter the Pixi environment to run SIMPLE: its programs find the environment's libraries by themselves, in a
terminal and in a batch job alike.

### Check the installation

```shell
simple_exec prg=info_machine
simple_exec prg=list
```

`info_machine` describes the node as SIMPLE sees it: its cores, its memory and whether a GPU can be used. `list`
prints the programs.

!!! warning "Keep the `.pixi` folder"
    The installed programs load their libraries from the `.pixi/` folder of the checkout. Deleting it, or running
    `pixi clean`, breaks the installation until the next `pixi run build`.

### Update

```shell
git pull --ff-only
pixi run recompile
```

When an update changes `pixi.lock`, Pixi updates the environment first. The build then compiles what changed and
installs, without the tests; `pixi run recompile --with-tests` builds them and runs the fast gate before
installing. When the update brings other compilers, `recompile` stops and asks for a fresh build: run
`pixi run build`. If your shell startup file loads an earlier installation from `build-pixi/`, change the path to
`build/` and [reload SIMPLE](#load-simple-in-your-shell); `build-pixi/` can then be deleted.

### Options with Pixi

Pass CMake options to `pixi run build` as `-DNAME=VALUE`, or the build scripts' own options such as `--exclude-gtk`.
A fresh build starts from no saved settings, so pass them again at the next `pixi run build`; `pixi run recompile`
keeps them.

```shell
pixi run build -DUSE_GTK=OFF
```

The options are listed under [Build options](#build-options). `pixi run build-nice` builds SIMPLE with
the [NICE web interface](#nice-the-web-interface). On a Linux machine with an NVIDIA GPU, the build moves to a second
environment, `cuda`, with NVIDIA's CUDA compiler and libraries, for [the GPU route](#the-gpu-route-mlx).

### Where Pixi keeps its files

Pixi keeps the environment in `.pixi/` and builds and installs SIMPLE in `build/`. The libraries SIMPLE builds
itself (OpenBLAS, FFTW, gtk-fortran, mlx-fortran) and their downloads persist in `.deps/`, apart for each toolchain, so a
fresh build does not rebuild them. Pixi also caches packages in your home folder across checkouts. Run `pixi info` to
see where.

The build scripts in the checkout's root (`./compile_clean.sh`, `./compile_debug.sh`, `./compile_gui.sh`,
`./recompile.sh`) are what the tasks run. Called directly, they also run in the Pixi environment when Pixi is
installed, so every route builds the one `build/` with the same compilers. On Linux with an NVIDIA GPU whose driver
runs the `cuda` environment's CUDA, a fresh build runs in that environment, unless `--exclude-mlx` leaves MLX out;
elsewhere it runs in the default one. `./recompile.sh` runs in the environment that configured `build/`. The Pixi
tasks follow the same rule, since they run these scripts.
`SIMPLE_PIXI_ENV` names the environment instead (`default` or `cuda`), and `SIMPLE_NO_PIXI=1` builds with the
compilers on `PATH`, as does a machine without Pixi. `./recompile.sh` stops when `build/` was configured with other
compilers than the ones it would use.

Both `pixi shell` and `pixi run` select the environment's GFortran and set `CC` and `CXX` to Clang on macOS
or GCC and G++ on Linux. For example, run `pixi run ctest --test-dir build -L fast` to use the environment's
CTest. A batch script that needs the environment activates it with

```shell
eval "$(pixi shell-hook --manifest-path /absolute/path/to/SIMPLE-Cryo/pixi.toml)"
```

## Build without Pixi

This route suits a cluster whose modules provide the compilers, or a machine whose packages already meet the
requirements below.

### Requirements

| Component | Requirement |
| --- | --- |
| Platform | Linux or macOS with a supported GNU Fortran toolchain |
| CMake | 3.25 or newer for the core build; 3.26 or newer for NICE |
| Fortran | GNU Fortran 14.0 or newer with OpenMP support |
| C and C++ | GCC/G++ on Linux; Clang (Apple's, or conda-forge's as the Pixi build uses) or GCC/G++ on macOS |
| Build tools | GNU make, Git, and Perl |
| Python | 3.7 or newer for core build scripts and tests |
| FFTW 3 | Development headers, double-precision `fftw3`, single-precision `fftw3f`, and single-precision threading support (`fftw3f_threads` or `fftw3f_omp`) |
| Image and network libraries | Development headers and libraries for TIFF, JPEG, zlib, and libcurl |
| Desktop viewer | GTK 3 and pkg-config when `USE_GTK=ON` (the default) |
| GPU route (MLX) | When `USE_MLX=ON` (the default on Apple silicon and on Linux with an NVIDIA driver): Xcode and its Metal toolchain on macOS; the CUDA toolkit (12.8 or newer up to 13.x, not 13.1) and cuDNN 9 on Linux |
| NICE web interface | Python 3.10–3.13 with `sqlite3` and `venv`; Python 3.12 is the build helper's first choice |

On first configuration, SIMPLE checks `gfortran-16`, `gfortran-15`, `gfortran-14` and `gfortran` and selects
the newest version at least 14.2. It looks for matching GCC and G++ alongside that compiler. If no candidate
qualifies, CMake tries its default compiler. A toolchain file or an explicit Fortran compiler skips this search.
You can set `FC`, `CC` and `CXX` in the environment or supply paths as described under
[Custom compilers and library paths](#custom-compilers-and-library-paths).

SIMPLE builds its pinned OpenBLAS for BLAS and LAPACK and, when the desktop viewer is enabled, its pinned gtk-fortran
with the selected compiler. GTK 3 itself comes from the system's package manager. CUDA and system BLAS or
LAPACK packages are not required for the standard CPU build. The authoritative configuration is in
[CMakeLists.txt](https://github.com/hael/SIMPLE-Cryo/blob/master/CMakeLists.txt),
[CompilerConfig.cmake](https://github.com/hael/SIMPLE-Cryo/blob/master/cmake/CompilerConfig.cmake),
and [Dependencies.cmake](https://github.com/hael/SIMPLE-Cryo/blob/master/cmake/Dependencies.cmake).

### Install the dependencies

=== "Linux"

    Ubuntu 26.04 provides a [GNU Fortran 15 toolchain](https://packages.ubuntu.com/resolute/gfortran). Install the
    core dependencies and those of the desktop viewer with:

    ```shell
    sudo apt-get update
    sudo apt-get install gcc g++ gfortran cmake make git perl python3 python3-venv \
      libfftw3-dev libtiff-dev libjpeg-dev zlib1g-dev libcurl4-openssl-dev \
      libgtk-3-dev pkg-config
    ```

    On another Linux release, check that the compiler and CMake meet the requirements above: a distribution's default
    compiler may be older. On a cluster, load the compiler, CMake and library modules your site supplies. GTK can be
    left out for a [build without GTK](#building-without-gtk-hpc-clusters).

    NICE needs a separate Python if the distribution's `python3` is outside 3.10–3.13; select it explicitly as
    shown under [NICE](#nice-the-web-interface).

=== "macOS"

    Install Apple's Command Line Tools if they are not installed yet:

    ```shell
    xcode-select --install
    ```

    With [Homebrew](https://brew.sh) installed and on `PATH`, install:

    ```shell
    brew install gcc cmake make git fftw libtiff jpeg-turbo zlib curl pkgconf gtk+3 python@3.12
    ```

    The [Homebrew GCC package](https://formulae.brew.sh/formula/gcc) includes `gfortran`. The
    [FFTW package](https://formulae.brew.sh/formula/fftw) supplies the precision and threading variants, so a separate
    FFTW build is normally unnecessary. `pkgconf` supplies the `pkg-config` command that finds GTK 3.

    Use `brew --prefix` to find Homebrew's prefix instead of assuming `/usr/local` or `/opt/homebrew`. For a
    dependency outside CMake's search paths, see
    [Custom compilers and library paths](#custom-compilers-and-library-paths).

### Get the source

```shell
git clone https://github.com/hael/SIMPLE-Cryo.git
cd SIMPLE-Cryo
```

### Configure, build, test and install

From the checkout:

```shell
cmake -S . -B build -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel 8
scripts/run_fast_gate.sh build
cmake --install build
```

Run each step only after the previous one succeeds, and adjust `8` to the cores and memory you have. The installation
prefix is the build folder unless you choose another, so the programs land in `build/bin/` and the helper scripts in
`build/scripts/`.

The tests are built by default. A manual build runs the fast gate only when you call `scripts/run_fast_gate.sh build`
(or build the `check` target). The gate runs the static checks of the sources and registrations and the fast test
suites. It returns a nonzero status when a check fails. The longer workflow tests are separate.

For a clean Release build in one command, the repository also provides:

```shell
./compile_clean.sh --jobs 8
```

When Pixi is installed, the script runs in the Pixi environment instead (see
[Where Pixi keeps its files](#where-pixi-keeps-its-files)); `SIMPLE_NO_PIXI=1 ./compile_clean.sh` keeps it on the
compilers on `PATH`. On Linux, a visible NVIDIA GPU enables the [MLX build](#the-gpu-route-mlx) by default.
It needs the CUDA compiler (`nvcc`) and cuDNN development files in addition to the driver.

The clean, debug and GUI scripts check the source tree before replacing the checkout's `build/` folder.
They compile SIMPLE and its tests, run the fast suites and install only after those tests pass.
Use `./recompile.sh` to update an existing build with its current settings and build type, the fastest way: it
leaves out the tests, the source-tree checks and the fast gate unless given `--with-tests`. To change between Release
and Debug, run `./compile_clean.sh` or `./compile_debug.sh`. All four scripts accept
`--jobs N` or `-j N`. Without this option the scripts use `CMAKE_BUILD_PARALLEL_LEVEL` if set, or all available cores.

The static checks run temporary scripts under `TMPDIR` if set. Choose a writable directory that permits
execution. With `TMPDIR` unset, the checks prefer a writable checkout so that `/tmp` can be mounted `noexec`.

### Load the environment

In Bash or zsh, load the generated environment from the checkout:

```shell
source build/add2.bashrc
```

To load it in future terminals, add a line with the file's absolute path to `~/.bashrc` or `~/.zshrc`:

```shell
source /absolute/path/to/SIMPLE-Cryo/build/add2.bashrc
```

Set `SIMPLE_EMAIL` to your own address. The file sets `SIMPLE_QSYS=local` and puts the installation's `bin/` and
`scripts/` on `PATH`. In the C shell or tcsh, source the corresponding file from your shell's configuration:

```csh
source /absolute/path/to/SIMPLE-Cryo/build/add2.tcshrc
```

The same settings by hand, for Bash or zsh:

```shell
export SIMPLE_PATH="/absolute/path/to/SIMPLE-Cryo/build"
export PATH="$SIMPLE_PATH/bin:$SIMPLE_PATH/scripts:$PATH"
export SIMPLE_QSYS="local"
export SIMPLE_EMAIL="you@example.org"
```

`SIMPLE_PATH` is the **installation prefix**, `build/` by default. With another prefix, use that prefix and the
`add2.bashrc` or `add2.tcshrc` installed there.

### Check the build

Check that the installed commands are found, and read their help:

```shell
command -v simple_exec
simple_exec test=list
simple_exec prg=list
simple_exec prg=solve3D usage=yes
```

To run the build's fast gate again, from the checkout:

```shell
scripts/run_fast_gate.sh build
```

Its log and the timing of each suite are written under `build/test_runs/`. `simple_exec test=units` runs the
fast unit suites in one process; the gate runs the area suites one by one and adds the static checks.
`simple_exec test=list` lists the library and high-level workflow tests.

### Update a build without Pixi

Commit or set aside your own edits first. Then, from the checkout:

```shell
git status --short
git pull --ff-only
cmake -S . -B build
cmake --build build --parallel 8
scripts/run_fast_gate.sh build
cmake --install build
source build/add2.bashrc
```

Configuring again keeps the cached options, such as `NICE`, `USE_GTK`, the Python interpreter and a custom
installation prefix; with a custom prefix, source the environment file installed there. Keep the toolchain the same
for an incremental update, and use a new build folder when you change compilers.

### Custom installation prefix

To install the command-line programs outside the build folder:

```shell
cmake -S . -B build -DCMAKE_INSTALL_PREFIX="$HOME/.local/simple"
cmake --build build --parallel 8
scripts/run_fast_gate.sh build
cmake --install build
source "$HOME/.local/simple/add2.bashrc"
```

Choose a prefix you can write to, or use your site's installation procedure.

### Custom compilers and library paths

Select the compilers explicitly when you configure a new build folder:

```shell
cmake -S . -B build-custom -G "Unix Makefiles" \
  -DCMAKE_Fortran_COMPILER=/path/to/gfortran \
  -DCMAKE_C_COMPILER=/path/to/gcc \
  -DCMAKE_CXX_COMPILER=/path/to/g++ \
  -DCMAKE_PREFIX_PATH=/path/to/dependencies \
  -DFFTW_ROOT=/path/to/fftw
```

Then build, check and install `build-custom` in place of `build`. CMake caches the compilers, so use a new build
folder when you change toolchains. `CMAKE_PREFIX_PATH` helps CMake find the headers and every FFTW library variant;
`FFTW_ROOT` names the base FFTW installation, and SIMPLE's finder also reads the `FFTW_DIR` environment variable.

For Homebrew libraries outside the default search paths, for example:

```shell
cmake -S . -B build \
  -DCMAKE_PREFIX_PATH="$(brew --prefix);$(brew --prefix curl);$(brew --prefix zlib)"
```

### FFTW from source

Prefer your package manager's FFTW development package. If you need a source build, download an FFTW 3 release from
the [official download page](https://www.fftw.org/download.html). This example builds FFTW 3.3.11 into a prefix of
your own:

```shell
curl -fLO https://www.fftw.org/fftw-3.3.11.tar.gz
tar -xzf fftw-3.3.11.tar.gz
cd fftw-3.3.11

CFLAGS="-O3 -fno-fast-math" ./configure --prefix="$HOME/.local/fftw" --enable-shared --enable-threads
make -j8
make check
make install
make distclean

CFLAGS="-O3 -fno-fast-math" ./configure --prefix="$HOME/.local/fftw" --enable-shared --enable-float --enable-threads
make -j8
make check
make install
```

The first pass builds double precision, the second single precision with its threading library. Pass
`-DCMAKE_PREFIX_PATH="$HOME/.local/fftw"` and `-DFFTW_ROOT="$HOME/.local/fftw"` when you configure SIMPLE. For
OpenMP-threaded FFTW the upstream option is `--enable-openmp`; see the
[FFTW installation manual](https://www.fftw.org/fftw3_doc/Installation-on-Unix.html).

## Build options

| Option | Default | Purpose |
| --- | --- | --- |
| `CMAKE_BUILD_TYPE` | `Release` | `Debug` adds run-time checks and debugging symbols |
| `BUILD_TESTS` | `ON` | Build the test suites, which `simple_exec test=` runs |
| `USE_GTK` | `ON` | Build the desktop viewer and the bundled gtk-fortran |
| `USE_MLX` | `ON` on Apple silicon and on Linux with an NVIDIA driver, otherwise `OFF` | Fetch and build mlx-fortran for the GPU route; `simple_exec prg=info_machine` reports the GPU |
| `NICE` | `OFF` | Prepare the NICE web interface and its Python environment |
| `USE_ARCHOPT` | `ON` | Tune the code for the processor that builds it |

With Pixi, pass an option to `pixi run build`, as under [Options with Pixi](#options-with-pixi); without it, to
`cmake -S . -B build`. The build scripts pass `-DNAME=VALUE` to CMake as well. The clean, debug and GUI scripts accept `--exclude-tests` to skip compiling and running tests,
`--exclude-gtk` to leave out the desktop viewer and `--exclude-mlx` to build without mlx-fortran.
All four scripts accept `--exclude-archopt` to disable native CPU tuning. With `./recompile.sh` this
reconfigures the existing build and keeps the setting for later builds.
`./recompile.sh` builds without the tests unless given `--with-tests`, which also checks the source tree and runs
the fast suites; `--no-gate` skips the suites. `--exclude-tests` still checks the source tree.
With CMake,
`-DBUILD_TESTS=OFF` leaves out the tests; then skip the `scripts/run_fast_gate.sh` step, which needs them. For an
incremental debug build, set `-DCMAKE_BUILD_TYPE=Debug` in the existing build folder; `./compile_debug.sh` instead
recreates `build/`.

## Building without GTK (HPC clusters)

If you use persistent workers, stop the running workers before upgrading SIMPLE.
Install the same build on the server and worker nodes before restarting them.
The heartbeat carries a 64-bit timestamp and older workers use a different message layout.

If all worker scripts exit before a worker registers, the master stops. Check the logs in
`workers/stderrout/` and the `server=` addresses in the worker scripts. Workers try the next address
if a connection opens but the master does not reply. A job waiting for a scheduler allocation can still start.

GTK is needed by the desktop `simple_viewer`, including its `select2D` and `pick_positions` windows.
For a cluster without a desktop, the examples below omit GTK. They also disable native CPU tuning
so that a Linux login node cannot select instructions unavailable on older compute nodes.
The compiler and external libraries must also suit the machines that will run the build.

With Pixi:

```shell
pixi run build -DUSE_GTK=OFF -DUSE_ARCHOPT=OFF
```

Without Pixi:

```shell
cmake -S . -B build -DUSE_GTK=OFF -DUSE_ARCHOPT=OFF
cmake --build build --parallel 8
scripts/run_fast_gate.sh build
cmake --install build
```

This skips GTK 3, pkg-config's GTK lookup, gtk-fortran and `simple_viewer`; the command-line workflows remain. NICE
is a separate option and can be enabled in a build without GTK. The clean-build equivalent is
`./compile_clean.sh --exclude-gtk --exclude-archopt --jobs 8`.

## The GPU route (MLX)

With `USE_MLX=ON` (the default on Apple silicon and on Linux with a visible NVIDIA GPU) the build fetches
[mlx-fortran](https://github.com/hael/mlx-fortran), builds it with SIMPLE's compilers into `.deps/mlx/` and links it.
A build with MLX changes no result and no route by itself: every program runs on the CPU unless asked.
`simple_exec prg=info_machine` reports whether this process can use the node's GPU, with the custom kernels the GPU
route needs.

=== "Linux"

    The GPU route needs NVIDIA's driver, the CUDA toolkit (12.8 or newer up to 13.x, except 13.1, which MLX refuses)
    and cuDNN 9. CUDA 13 needs driver 580 or newer. With Pixi, the `cuda` environment supplies CUDA 13.5 and cuDNN 9
    from conda-forge. On a node whose driver runs CUDA 13, the build moves there by itself:

    ```shell
    pixi run build
    ```

    `./compile_clean.sh` does the same. To build without the GPU route on such a node, add `--exclude-mlx`.

    The `cuda` environment downloads about 2 GB and sets `CUDA_HOME` to its own toolkit, even if your shell
    points to another installation. You can leave your shell settings unchanged.

    Without Pixi, load the toolkit and cuDNN from your site's modules or install them from NVIDIA, with the cuDNN 9
    development package for that CUDA major. SIMPLE takes the newest toolkit the driver can run and, as the CUDA
    host compiler, the newest GCC that toolkit's nvcc accepts (GCC 14 for CUDA 12.8 and 12.9, 15 for 13.0 and
    13.2, 16 for 13.5), separate from the Fortran compiler if needed. A toolkit without the usual `include/` and
    `lib64/` links beside `targets/` needs CMake 4 to be found, as the Pixi environments have.

    To check the GPU setup before starting a native build, run the following from the checkout.
    If the toolkit is outside the usual search paths, set `CUDA_HOME` to the directory containing `bin/nvcc`.

    ```shell
    python3 -I scripts/mlx_cuda_preflight.py
    ```

=== "macOS"

    On Apple silicon, install and open [Xcode](https://apps.apple.com/us/app/xcode/id497799835).
    In **Xcode → Settings → Components**, click **Get** next to
    [Metal Toolchain](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components).
    Then run `pixi run build`. SIMPLE finds `/Applications/Xcode.app` automatically when the standalone tools
    are selected. For another location, select Xcode under **Settings → Locations** →
    [Command Line Tools](https://developer.apple.com/documentation/xcode/configuring-command-line-tools-settings).

    SIMPLE builds MLX and mlx-c once and reuses them from `.deps/mlx/`.

Look for `mlx` in the command's compute options, including the developer options. It selects
the CPU or GPU for eligible steps in 2D and 3D refinement, reconstruction, classification,
FLEX and student validation. All parts of a distributed run use the same route.
For example, `solve3D_addon mlx=auto` chooses a route on the current machine independently
of the machine used for the frozen solution.

| `mlx=` | What a part does |
| --- | --- |
| `no` (default) | the CPU route |
| `yes` | the GPU route for the steps that have one: in 3D the probability tables and the particle's preparation and insertion, in 2D the class search of the probabilistic stages with the particle's preparation and class sums; a part that cannot use the GPU stops with the reason; refused in a build without MLX |
| `auto` | the GPU route where the part's node has a usable GPU with custom kernels, the CPU route otherwise, and says which in its log |

On an NVIDIA card every process compiles the GPU route's kernels before it uses them, a second or more for each.
SIMPLE keeps the compiled kernels in `mlx_kernels` under the installation (`SIMPLE_PATH`; the build folder of a
default build), so that a later process loads them instead. The folder is made at the first run on a GPU, for the
user who runs it; `info_machine` shows it as `kernel cache`, or `none` with the reason. It is used only by the user who
owns it and only while no other user can write to it: on an installation that several users share, or one you cannot
write to, set `MLX_PTX_CACHE_DIR` to a folder of your own to have a cache. The same variable moves the cache, for
example to a node's local disk. Deleting the folder is safe: the next run fills it again. Apple silicon keeps no such
cache.

The number of parts and the threads of each part are used as you give them (`nparts`, `nthr`), or estimated. With
`nparts=0`, `reconstruct3D`, `refine3D`, `refine3D_auto`, `refine3D_states`, `refine3D_states_cavgs`, `classify3D_refs`,
`refine3D_nano`, `solve3D`, `solve3D_cavgs`, `solve3D_addon`, `solve3D_nano`, `refine2D`,
`solve2D` and `solve2D_chunks` estimate the number of parts from the node's memory, on the
route `mlx` names: as
many parts as the host's memory holds, and under `mlx=yes` or `mlx=auto` as the GPU's memory holds too. All parts of
a run take one route: under `mlx=auto` it is decided once for the run, and a part that then cannot use the GPU stops
the run with the reason. The reconstruction of the map is the exception, also under `mlx=yes`: when the card's memory
cannot hold it, as for the final map at a large box on a smaller card, it runs on the CPU while the parts keep the GPU,
and the log gives the memory it needed and the memory the card had. Leave `nthr`
out and the cores are divided evenly over the parts; cores the division leaves over stay unused, so that every part
runs at the same speed. `solve2D_chunks` runs no more chunks at once on the GPU than its memory holds, whatever
`nchunks_in_parallel` asks for, and with `nparts=0` it runs them one at a time, each planned for the whole machine.
`ncpus` caps the CPU threads of the whole run and `ngpus` the GPUs;
`simple_exec prg=info_machine ncpus=8 ngpus=0` prints what a run would be allowed.

For `solve3D_stream`, setting `nparts=0` and omitting `nthr` gives the controller one team on
the available cores. Its jobs still use `nparts3D` and `nthr3D`, which both default to 8.

The GPU route has been measured on Apple silicon only; it is not validated on NVIDIA cards, where `mlx=auto` is not
recommended yet. To build without it, pass `--exclude-mlx` to the build scripts or `-DUSE_MLX=OFF` to CMake (with
Pixi, to `pixi run build`): nothing of the library is then fetched, compiled or linked. To build a local checkout
of mlx-fortran as it is, set `-DSIMPLE_MLXF_SOURCE_DIR=<checkout>` once on the build folder. The contract, the tests
and the measurements are kept in the maintainers' record in the `AI_notes` folder of the repository.

## NICE, the web interface

NICE (New Interface for CryoEM) is SIMPLE's optional web interface. The build creates a Python virtual environment
with packages from PyPI under `build/nice/`. The `nice_local` launcher
opens `http://localhost:8000` and prints the local login details in the terminal. Stop it with Ctrl+C.
Keep the build folder because NICE runs from it.

When you stop a stream, allow time for the stages to finish writing their results. NICE reports
`finished` after a clean shutdown, even if the master repeated the stop request. A stage that
fails or has to be killed at its time limit still makes the stream report `failed`.

When you restart an older stream, NICE updates the executable in the saved `stream_master.script`
to run `simple_exec prg=master`. It keeps the scheduler directives, arguments and log paths.
If NICE cannot identify a single older launch command in a custom script, check the path in the
restart message. Edit the master command there and restart the job again.

=== "With Pixi"

    ```shell
    pixi run build-nice
    source build/add2.bashrc
    nice_local
    ```

    `build-nice` builds, tests and installs SIMPLE with NICE, with the environment's Python 3.12. A later
    `pixi run build` builds without NICE again.

    For a hosted NICE server, pass its server prefix to the server task. The task sets
    `NICE=YES`, `USE_ARCHOPT=OFF` and `NICE_FQDN=<server>.ncifcrf.gov` during the build.

    ```shell
    pixi run build-nice-server server
    source build/add2.bashrc
    ```

=== "Without Pixi"

    NICE needs CMake 3.26 or newer, because its asset preparation uses a copy command introduced in
    [CMake 3.26](https://cmake.org/cmake/help/v3.26/release/3.26.html), and Python 3.10–3.13 with `sqlite3` and
    `venv`. The build pins NumPy 2.2.6 and rejects Python 3.14 or newer for NICE. Enable NICE with an explicitly
    selected interpreter:

    ```shell
    cmake -S . -B build -DNICE=ON \
      -DPython3_EXECUTABLE="$(command -v python3.12)"
    cmake --build build --parallel 8
    scripts/run_fast_gate.sh build
    cmake --install build
    source build/add2.bashrc
    nice_local
    ```

    With Homebrew, use `-DPython3_EXECUTABLE="$(brew --prefix python@3.12)/bin/python3.12"` if `python3.12` is not
    on `PATH`.

    For a fresh build with NICE, `compile_gui.sh` selects a compatible Python, preferring 3.12; it recreates `build/`,
    runs the fast gate and installs. Choose its interpreter and parallelism with:

    ```shell
    NICE_PYTHON3=/absolute/path/to/python3.12 CMAKE_BUILD_PARALLEL_LEVEL=8 ./compile_gui.sh
    ```

    NICE's run-time files and launcher are prepared in the build folder even with a custom installation prefix; the
    default installation into the build folder is the simple layout for NICE.

## Dependency caches and offline builds

The first configuration downloads SHA-256-pinned OpenBLAS and, with GTK enabled, gtk-fortran source archives into
`.deps/downloads/`. Their built libraries persist in `.deps/numerics/` and `.deps/gtk/`, keyed to the
platform and the toolchain; with `USE_MLX=ON`, mlx-fortran's clone, build and installation are in `.deps/mlx/`. Clean
builds reuse compatible cached libraries.

For Pixi builds, CMake also verifies the SHA-256 of `fftw-3.3.11.tar.gz` before extracting it. To build
without downloading that archive, put it in `.deps/numerics/downloads/` before the first build.

For an offline core build without Pixi, install the system dependencies and copy the matching source archives from a
connected machine into the same `.deps/downloads/` paths. NICE also
needs its Python packages and its web-asset tooling, so the archive cache alone does not give an offline NICE
installation. With Pixi, the environment comes from conda-forge, and Pixi needs the network whenever it installs or
updates an environment that its cache does not hold.

The details of the numerical provider and its threading limits are kept in the maintainers' record in the `AI_notes`
folder of the repository.
