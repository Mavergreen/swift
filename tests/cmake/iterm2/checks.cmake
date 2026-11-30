# checks.cmake -- the iTerm2 fixture's configure-time checks of its source lists, included by CMakeLists.txt and
# driven alone by tests/cmake-iterm2-checks-test.sh.

# check_listed(<.xcodeproj> <relative path>...) -- the project's build files ("<name> in Sources" and "in Resources")
# are exactly the lists' file names, so a new pin whose phases differ fails here rather than building something else.
function(check_listed project)
  file(STRINGS "${project}/project.pbxproj" lines REGEX "/\\* [^*]+ in (Sources|Resources) \\*/ = \\{isa = PBXBuildFile;")
  set(have)
  foreach(l IN LISTS lines)
    if(l MATCHES "/\\* ([^*]+) in (Sources|Resources) \\*/ = ")
      list(APPEND have "${CMAKE_MATCH_1}")
    endif()
  endforeach()
  set(want)
  foreach(p IN LISTS ARGN)
    get_filename_component(n "${p}" NAME)
    list(APPEND want "${n}")
  endforeach()
  list(SORT have)
  list(SORT want)
  if(NOT have STREQUAL want)
    message(FATAL_ERROR "iterm2 fixture: ${project}'s sources and resources phases list [${have}], not [${want}]")
  endif()
endfunction()

# check_no_stale(<target> <SearchableComboListView dir> <source>...) -- the *.swift at the top of
# SearchableComboListView/ are six stale copies of SearchableComboView/'s files, which no target's sources phase
# names; configuration fails if one is among a target's sources.
function(check_no_stale target stale_dir)
  foreach(s IN LISTS ARGN)
    get_filename_component(d "${s}" DIRECTORY)
    if(d STREQUAL stale_dir AND s MATCHES "\\.swift$")
      message(FATAL_ERROR "iterm2 fixture: ${target} would compile the stale copy ${s}")
    endif()
  endforeach()
endfunction()
