# The input signature of the test inventory (scripts/CMakeLists.txt, target generate_test_inventory).
#
#   cmake -DROOT=<source dir> -DEXCLUDE=<inventory file> -DOUT=<signature file> -P TestInventoryInputs.cmake
#
# Lists every file scripts/test_review_dossier.py reads, with its modification time and size, and
# rewrites OUT only when that list has changed. The inventory depends on OUT alone. A glob in the
# DEPENDS of the inventory would need CONFIGURE_DEPENDS: without it a deleted file breaks make
# ("No rule to make target"). With it, every file added, removed or moved in the documentation makes
# make report a GLOB mismatch and configure again. This scan runs on every build and costs no more
# than the glob check did.
foreach(var ROOT EXCLUDE OUT)
  if(NOT DEFINED ${var})
    message(FATAL_ERROR "TestInventoryInputs.cmake: -D${var}=... is required")
  endif()
endforeach()

file(GLOB_RECURSE inputs LIST_DIRECTORIES false
  "${ROOT}/src/*.f90"
  "${ROOT}/production/*.f90"
  "${ROOT}/scripts/*.py"
  "${ROOT}/scripts/*.pl"
  "${ROOT}/scripts/*.sh"
  "${ROOT}/AI_notes/*.md"
  "${ROOT}/AI_notes/*.txt"
  "${ROOT}/docs/*.md"
  "${ROOT}/docs/*.txt"
  "${ROOT}/.github/*.yml"
  "${ROOT}/.github/*.yaml"
  "${ROOT}/.github/*.md"
  "${ROOT}/nice/*.md"
  "${ROOT}/nice/*.txt"
  "${ROOT}/nice/*.yml"
  "${ROOT}/nice/*.yaml"
)
# The inventory is written into AI_notes/: its own output is not an input.
list(REMOVE_ITEM inputs "${EXCLUDE}")
list(SORT inputs)

set(signature "")
foreach(f IN LISTS inputs)
  file(TIMESTAMP "${f}" mtime "%s.%f" UTC)
  file(SIZE "${f}" size)
  string(APPEND signature "${f} ${mtime} ${size}\n")
endforeach()

if(EXISTS "${OUT}")
  file(READ "${OUT}" previous)
  if(previous STREQUAL signature)
    return()
  endif()
endif()
file(WRITE "${OUT}" "${signature}")
