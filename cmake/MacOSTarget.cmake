# Run before project(). Compile and link every language for the macOS that runs, unless the caller names a target.
# Left alone the compilers disagree: GCC 15's driver takes Darwin 27 for macOS 28, clang takes the SDK's version and
# MLX is built for the running release, and the linker reports every object newer than its own target. An older
# target than MLX's own does not link its libraries cleanly, and one below 26.2 would lose MLX's NAX kernels.
if(NOT CMAKE_HOST_APPLE OR CMAKE_TOOLCHAIN_FILE OR CMAKE_OSX_DEPLOYMENT_TARGET
        OR NOT "$ENV{MACOSX_DEPLOYMENT_TARGET}" STREQUAL "" OR NOT "$ENV{CMAKE_TOOLCHAIN_FILE}" STREQUAL "")
    return()
endif()
execute_process(COMMAND sw_vers -productVersion
    RESULT_VARIABLE _status OUTPUT_VARIABLE _version ERROR_QUIET OUTPUT_STRIP_TRAILING_WHITESPACE)
if(NOT _status STREQUAL "0" OR NOT _version MATCHES "^[0-9]+([.][0-9]+)*$")
    message(WARNING "MacOSTarget: sw_vers names no macOS version; the compilers choose their own targets")
    return()
endif()
# FORCE: a tree configured before this file existed holds an empty value
set(CMAKE_OSX_DEPLOYMENT_TARGET "${_version}" CACHE STRING "The macOS release SIMPLE is compiled and linked for" FORCE)
