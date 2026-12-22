# Shared recipe for SIMPLE and the mlx-fortran test executable. Bind static
# archives by path so the loader cannot substitute a fast-math build.
set(FFTW_PIN 3.3.11)

# Keep the choice on Make's automatic reconfigure outside the Pixi shell.
if(DEFINED ENV{PIXI_PROJECT_ROOT})
    set(FFTW_PIXI_BUILD ON CACHE INTERNAL "Build FFTW with the Pixi toolchain")
endif()

function(build_pinned_fftw root name)
    set(hash 5630c24cdeb33b131612f7eb4b1a9934234754f9f388ff8617458d0be6f239a1)
    set(options --disable-shared --enable-static --with-pic --disable-fortran --enable-threads)
    if(name STREQUAL "fftw3f")
        list(APPEND options --enable-float)
    endif()
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm64|aarch64)$")
        list(APPEND options --enable-neon)
    elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64)$")
        list(APPEND options --enable-sse2 --enable-avx)
    endif()

    set(flags "-O3 -fno-fast-math")
    string(SHA256 key "${hash};${CMAKE_SYSTEM_NAME};${CMAKE_SYSTEM_PROCESSOR};${CMAKE_C_COMPILER};${CMAKE_C_COMPILER_ID};${CMAKE_C_COMPILER_VERSION};${flags};${options}")
    string(SUBSTRING "${key}" 0 16 key)
    set(prefix "${root}/fftw-${FFTW_PIN}/${key}")
    set(lib "${prefix}/lib${name}.a")
    set(threads "${prefix}/lib${name}_threads.a")
    set(${name}_archive "${lib}" PARENT_SCOPE)
    set(${name}_threads_archive "${threads}" PARENT_SCOPE)
    if(EXISTS "${lib}" AND EXISTS "${threads}")
        message(STATUS "Reusing ${name} (${flags}) in ${prefix}")
        return()
    endif()

    message(STATUS "Building ${name} (${flags}) in ${prefix}")
    set(work "${CMAKE_CURRENT_BINARY_DIR}/_deps/${name}-${key}")
    # A missing archive invalidates the completion stamps, even in an incremental build.
    file(REMOVE_RECURSE "${work}/src/${name}_ep-stamp")
    if(CMAKE_GENERATOR MATCHES "Makefiles")
        set(make "$(MAKE)")
    else()
        find_program(make NAMES gmake make NO_CACHE)
        if(NOT make)
            message(FATAL_ERROR "Building FFTW requires make")
        endif()
    endif()
    # Use the host trust store, which includes site certificates missing from
    # the Pixi CA bundle. ExternalProject verifies the digest before extraction.
    set(archive "${root}/downloads/fftw-${FFTW_PIN}.tar.gz")
    if(NOT EXISTS "${archive}")
        file(MAKE_DIRECTORY "${root}/downloads")
        find_program(curl NAMES curl PATHS /usr/bin /bin NO_DEFAULT_PATH NO_CACHE)
        if(NOT curl)
            message(FATAL_ERROR "Install curl or put the pinned FFTW archive at ${archive}")
        endif()
        set(url "https://www.fftw.org/fftw-${FFTW_PIN}.tar.gz")
        execute_process(COMMAND "${curl}" -q -fSL --proto =https --retry 2 --max-time 300
            -o "${archive}.part" "${url}" COMMAND_ERROR_IS_FATAL ANY)
        file(RENAME "${archive}.part" "${archive}")
    endif()
    include(ExternalProject)
    ExternalProject_Add(${name}_ep
        PREFIX "${work}"
        URL "${archive}"
        URL_HASH "SHA256=${hash}"
        DOWNLOAD_EXTRACT_TIMESTAMP FALSE
        BUILD_IN_SOURCE TRUE
        CONFIGURE_COMMAND "${CMAKE_COMMAND}" -E env "CC=${CMAKE_C_COMPILER}" "CFLAGS=${flags}"
            ./configure ${options}
        BUILD_COMMAND "${make}"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${prefix}"
            COMMAND "${CMAKE_COMMAND}" -E copy .libs/lib${name}.a threads/.libs/lib${name}_threads.a "${prefix}"
        BUILD_BYPRODUCTS "${lib}" "${threads}"
        INSTALL_COMMAND ""
        LOG_CONFIGURE ON LOG_BUILD ON LOG_OUTPUT_ON_FAILURE ON
    )
endfunction()
