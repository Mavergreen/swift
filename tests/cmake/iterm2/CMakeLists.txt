# iTerm2's two Swift frameworks, BetterFontPicker and SearchableComboListView, built from iTerm2's own source
# release through the MavergreenSwift package, and iterm2_fixture, an Objective-C program that calls them through
# their generated headers as iTerm2's Objective-C does (caller/main.m; BEHAVIOURS says what it exercises on 10.9).
#
# Nothing of iTerm2's runs here: its source tarball and its release ZIP (pin.env) are fetched into the build
# directory and checked against their SHA-256s, the tarball is unpacked, patches/*.patch (each a use of an API newer
# than 10.9, made to build and run there) are applied to it, and each target is built from its Xcode project's
# sources and resources phases (below). The
# frameworks' compiled nibs come out of the release ZIP (nibs.tsv, through shipyard's
# mavericks_extract_resource_members); a nib is never compiled or made here.
#
# Installs bin/iterm2_fixture with both frameworks beside it, and bin/iterm2_combo_filter (make-selftest.sh's SWIFTC=
# mode installs them into the self-test bundle). Configure as make-selftest.sh does: shipyard-cmake -G Ninja, CMAKE_PREFIX_PATH the toolchain,
# clang22 as the C and Objective-C compiler, the 10.9 SDK as the sysroot. scripts/imports-on-10.9.sh, given
# weak-absent-on-10.9.txt, checks the frameworks import nothing 10.9 lacks.
cmake_minimum_required(VERSION 3.29)
project(MavergreenSwiftITerm2 LANGUAGES C OBJC)
find_package(MavergreenSwift CONFIG REQUIRED)
find_package(MavericksShipyard REQUIRED)
include(MavericksResourceInputs)

# The tool shipyard builds to read the ZIP runs on this host, built with clang22.
set(ITERM2_HOST_COMPILER "${CMAKE_OBJC_COMPILER}" CACHE FILEPATH "the clang22 shipyard builds its build-input tools with")

file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/pin.env" _pins REGEX "^ITERM2_[A-Z0-9_]+=")
foreach(_pin IN LISTS _pins)
  string(REGEX MATCH "^([A-Z0-9_]+)=(.*)$" _ "${_pin}")
  set(${CMAKE_MATCH_1} "${CMAKE_MATCH_2}")
endforeach()
foreach(_k ITERM2_TAG ITERM2_TARBALL_URL ITERM2_TARBALL_SHA256 ITERM2_ZIP_URL ITERM2_ZIP_SHA256)
  if(NOT ${_k})
    message(FATAL_ERROR "iterm2 fixture: pin.env sets no ${_k}")
  endif()
endforeach()
string(REGEX REPLACE "^v" "" ITERM2_VERSION "${ITERM2_TAG}")

# fetch_verified(<url> <sha256> <name>) -- <name> in the build directory's downloads, by shipyard's
# shipyard_fetch_verified: fetched once, checked against <sha256> before it is kept.
# platform: the family's cmake product speaks no https (its file(DOWNLOAD) says "Unsupported protocol"), so the
#           fetch is shipyard's curl, as every other pinned download of the family's is.
set(_dl "${CMAKE_BINARY_DIR}/iterm2-downloads")
function(fetch_verified url sha name)
  execute_process(COMMAND sh -c ". \"$1\" && shipyard_fetch_verified \"$2\" \"$3\" \"$4\" \"$5\"" sh
                          "${MavericksShipyard_DIR}/scripts/mavericks_fetch.sh" "${url}" "${sha}" "${_dl}" "${name}"
                  RESULT_VARIABLE rc)
  if(NOT rc EQUAL 0)
    message(FATAL_ERROR "iterm2 fixture: could not fetch ${url} with SHA-256 ${sha}")
  endif()
endfunction()
fetch_verified("${ITERM2_TARBALL_URL}" "${ITERM2_TARBALL_SHA256}" "iTerm2-${ITERM2_TAG}.tar.gz")
fetch_verified("${ITERM2_ZIP_URL}" "${ITERM2_ZIP_SHA256}" "iTerm2-${ITERM2_VERSION}.zip")

# The source tree, unpacked afresh whenever the pin or a patch changes.
# (Numbered: a macOS volume that is not HFS+ or APFS keeps ._ AppleDouble files beside them.)
file(GLOB _patches "${CMAKE_CURRENT_SOURCE_DIR}/patches/[0-9][0-9][0-9][0-9]-*.patch")
list(SORT _patches)
set(_src_stamp "${ITERM2_TARBALL_SHA256}")
foreach(_p IN LISTS _patches)
  file(SHA256 "${_p}" _ps)
  string(APPEND _src_stamp " ${_ps}")
endforeach()
set(_unpacked "${CMAKE_BINARY_DIR}/iterm2-src")
set(ITERM2_SRC "${_unpacked}/iTerm2-${ITERM2_VERSION}")
set(_have_stamp "")
if(EXISTS "${_unpacked}.stamp")
  file(READ "${_unpacked}.stamp" _have_stamp)
endif()
if(NOT _have_stamp STREQUAL _src_stamp OR NOT IS_DIRECTORY "${ITERM2_SRC}")
  file(REMOVE_RECURSE "${_unpacked}")
  file(ARCHIVE_EXTRACT INPUT "${_dl}/iTerm2-${ITERM2_TAG}.tar.gz" DESTINATION "${_unpacked}")
  if(NOT IS_DIRECTORY "${ITERM2_SRC}")
    message(FATAL_ERROR "iterm2 fixture: the tarball holds no iTerm2-${ITERM2_VERSION}/")
  endif()
  foreach(_p IN LISTS _patches)
    execute_process(COMMAND patch -p1 -N -s -i "${_p}" WORKING_DIRECTORY "${ITERM2_SRC}" RESULT_VARIABLE _rc)
    if(NOT _rc EQUAL 0)
      message(FATAL_ERROR "iterm2 fixture: ${_p} does not apply to iTerm2 ${ITERM2_TAG}")
    endif()
  endforeach()
  file(WRITE "${_unpacked}.stamp" "${_src_stamp}")
endif()

# The compiled nibs, as iTerm2's release ships them.
mavericks_extract_resource_members(ITERM2_NIBS
  ARCHIVE        "${_dl}/iTerm2-${ITERM2_VERSION}.zip"
  SHA256         "${ITERM2_ZIP_SHA256}"
  MANIFEST       "${CMAKE_CURRENT_SOURCE_DIR}/nibs.tsv"
  MEMBER_PREFIX  "iTerm.app/Contents/Frameworks/"
  VERSION_MEMBER "iTerm.app/Contents/Info.plist"
  EXPECT_VERSION "${ITERM2_VERSION}"
  HOST_COMPILER  "${ITERM2_HOST_COMPILER}"
  OUTPUT_DIR     "${CMAKE_BINARY_DIR}/iterm2-nibs")

# The source lists of each framework's own Xcode project: the framework and its demo app, under the names
# shipyard's mavericks_export_xcode_sources gives them (BETTER_FONT_PICKER_SOURCES, ..._RESOURCES).
# platform: shipyard's mavericks_export_xcode_sources (its mavericks-xcode-inputs) refuses a sources phase that holds
#           a Swift file ("a PBXFileReference of type sourcecode.swift, which this does not read"), and these targets'
#           sources are all Swift; so the lists are written out here, each phase's entries as the project at the
#           pinned tag lists them, and checked against the project's own build files below.
set(_bfp "${ITERM2_SRC}/BetterFontPicker")
set(_scl "${ITERM2_SRC}/SearchableComboListView")
set(BETTER_FONT_PICKER_SOURCES
  BetterFontPicker/SeparatorDataSource.swift BetterFontPicker/SizePickerView.swift
  BetterFontPicker/SystemFontsDataSource.swift BetterFontPicker/FontListDataSource.swift
  BetterFontPicker/SeparatorTableViewCell.swift BetterFontPicker/FontListTableView.swift
  BetterFontPicker/SystemFontClassifier.swift BetterFontPicker/RecentsDataSource.swift BetterFontPicker/Affordance.swift
  BetterFontPicker/FavoritesDataSource.swift BetterFontPicker/TableViewController.swift
  BetterFontPicker/FontPickerPanel.swift BetterFontPicker/StarTableViewCell.swift
  BetterFontPicker/FontPickerCompositeView.swift BetterFontPicker/FontFamilyMemberPickerView.swift
  BetterFontPicker/MainViewController.swift)
set(BETTER_FONT_PICKER_RESOURCES
  BetterFontPicker/VerticalSpacingIcon@2x.png BetterFontPicker/EmptyStar@2x.png BetterFontPicker/MainViewController.xib
  BetterFontPicker/EmptyStar.png BetterFontPicker/HorizontalSpacingIcon@2x.png BetterFontPicker/HorizontalSpacingIcon.png
  BetterFontPicker/FilledStar.png BetterFontPicker/VerticalSpacingIcon.png BetterFontPicker/FilledStar@2x.png)
set(BETTER_FONT_PICKER_DEMO_SOURCES BetterfontPickerDemo/AppDelegate.swift)
# (The demos' own resources, an asset catalog and MainMenu.xib, are not built: the demos are never run.)
set(BETTER_FONT_PICKER_DEMO_RESOURCES BetterfontPickerDemo/Assets.xcassets BetterfontPickerDemo/Base.lproj/MainMenu.xib)
set(SEARCHABLE_COMBO_LIST_VIEW_SOURCES
  SearchableComboView/SearchableComboViewStringAdditions.swift SearchableComboView/SearchableComboTableViewController.swift
  SearchableComboView/SearchableComboListSearchField.swift SearchableComboView/SearchableComboVibrantVisualEffectView.swift
  SearchableComboView/SearchableComboView.swift SearchableComboView/SearchableComboContentView.swift
  SearchableComboView/SearchableComboTableView.swift SearchableComboView/SearchableComboListViewController.swift)
set(SEARCHABLE_COMBO_LIST_VIEW_RESOURCES SearchableComboView/SearchableComboView.xib)
set(SEARCHABLE_COMBO_LIST_VIEW_DEMO_SOURCES SearchableComboViewDemo/AppDelegate.swift)
set(SEARCHABLE_COMBO_LIST_VIEW_DEMO_RESOURCES SearchableComboViewDemo/Assets.xcassets SearchableComboViewDemo/Base.lproj/MainMenu.xib)
include("${CMAKE_CURRENT_SOURCE_DIR}/checks.cmake")
check_listed("${_bfp}/BetterFontPicker.xcodeproj" ${BETTER_FONT_PICKER_SOURCES} ${BETTER_FONT_PICKER_RESOURCES}
  ${BETTER_FONT_PICKER_DEMO_SOURCES} ${BETTER_FONT_PICKER_DEMO_RESOURCES})
check_listed("${_scl}/SearchableComboListView.xcodeproj" ${SEARCHABLE_COMBO_LIST_VIEW_SOURCES}
  ${SEARCHABLE_COMBO_LIST_VIEW_RESOURCES} ${SEARCHABLE_COMBO_LIST_VIEW_DEMO_SOURCES} ${SEARCHABLE_COMBO_LIST_VIEW_DEMO_RESOURCES})

# in_tree(<out> <project dir> <relative path>...) -- the paths, made absolute under the project's directory.
function(in_tree out dir)
  set(r)
  foreach(p IN LISTS ARGN)
    list(APPEND r "${dir}/${p}")
  endforeach()
  set(${out} "${r}" PARENT_SCOPE)
endfunction()

in_tree(_bfp_swift "${_bfp}" ${BETTER_FONT_PICKER_SOURCES})
in_tree(_bfp_demo_swift "${_bfp}" ${BETTER_FONT_PICKER_DEMO_SOURCES})
in_tree(_scl_swift "${_scl}" ${SEARCHABLE_COMBO_LIST_VIEW_SOURCES})
in_tree(_scl_demo_swift "${_scl}" ${SEARCHABLE_COMBO_LIST_VIEW_DEMO_SOURCES})
check_no_stale(BetterFontPicker "${_scl}" ${_bfp_swift})
check_no_stale(BetterFontPickerDemo "${_scl}" ${_bfp_demo_swift})
check_no_stale(SearchableComboListView "${_scl}" ${_scl_swift})
check_no_stale(SearchableComboListViewDemo "${_scl}" ${_scl_demo_swift})

# framework_resources(<target> <project dir> <nib dir under ITERM2_NIBS> <resource>...) -- the framework's
# resources phase: every file as it is, but a .xib, whose compiled .nib from the release goes in its place.
function(framework_resources target dir nibs)
  set(files)
  foreach(r IN LISTS ARGN)
    if(r MATCHES "\\.xib$")
      get_filename_component(n "${r}" NAME_WE)
      file(GLOB members "${ITERM2_NIBS}/${nibs}/${n}.nib/*")
      if(NOT members)
        message(FATAL_ERROR "iterm2 fixture: ${target}'s ${r} has no compiled ${n}.nib in nibs.tsv")
      endif()
      foreach(m IN LISTS members)
        set_source_files_properties("${m}" PROPERTIES MACOSX_PACKAGE_LOCATION "Resources/${n}.nib")
        list(APPEND files "${m}")
      endforeach()
    else()
      set_source_files_properties("${dir}/${r}" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
      list(APPEND files "${dir}/${r}")
    endif()
  endforeach()
  target_sources(${target} PRIVATE ${files})
endfunction()

# iTerm2's Swift targets are Swift 5 (SWIFT_VERSION = 5.0).
set(_swift5 "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-swift-version 5>")
# platform: make-selftest.sh replaces the installed runtime's rpath with a staged runtime's when it is given one,
#           which needs the room in the load commands that this asks the linker for.
set(_padding "LINKER:-headerpad_max_install_names")

mavergreen_swift_framework(BetterFontPicker
  SOURCES ${_bfp_swift}
  UMBRELLA_HEADER "${_bfp}/BetterFontPicker/BetterFontPicker.h")
framework_resources(BetterFontPicker "${_bfp}" BetterFontPicker ${BETTER_FONT_PICKER_RESOURCES})

mavergreen_swift_framework(SearchableComboListView
  SOURCES ${_scl_swift}
  UMBRELLA_HEADER "${_scl}/SearchableComboView/SearchableComboListView.h")
framework_resources(SearchableComboListView "${_scl}" SearchableComboListView ${SEARCHABLE_COMBO_LIST_VIEW_RESOURCES})
# platform: SearchableComboVibrantVisualEffectView subclasses NSVisualEffectView, which 10.9's AppKit does not have;
#           the SDK view declares the class (new in 10.10, so Swift references it weakly), but the 10.9 SDK's AppKit
#           exports nothing for it to link to. AppKit-NSVisualEffectView.tbd exports it under AppKit's install name,
#           so the reference is a weak import from AppKit: on 10.9 it binds to nothing, and the Objective-C runtime
#           ignores the subclass, which nothing there makes (weak-absent-on-10.9.txt names the guard).
#           A per-repo workaround, declared in INGREDIENTS.md: a Recaulk link stub for NSVisualEffectView retires it.
#           load-commands.cmake (below) checks AppKit's load command stays LC_LOAD_DYLIB.
set(_vev_stub "${CMAKE_CURRENT_SOURCE_DIR}/AppKit-NSVisualEffectView.tbd")
target_link_libraries(SearchableComboListView PRIVATE "${_vev_stub}" "-framework AppKit")

# comboFilter's program: SearchableComboListView's own Swift sources and combo-filter/main.swift, one module, as the
# list model it checks is made only by the framework's nib (which 10.9 cannot load) or from inside the module.
mavergreen_swift_executable(iterm2_combo_filter SOURCES ${_scl_swift} "${CMAKE_CURRENT_SOURCE_DIR}/combo-filter/main.swift")
target_link_libraries(iterm2_combo_filter PRIVATE "${_vev_stub}" "-framework AppKit")

# The demo apps are built, never run: @NSApplicationMain in AppDelegate.swift.
mavergreen_swift_executable(BetterFontPickerDemo SOURCES ${_bfp_demo_swift} PARSE_AS_LIBRARY LINK BetterFontPicker)
mavergreen_swift_executable(SearchableComboListViewDemo SOURCES ${_scl_demo_swift} PARSE_AS_LIBRARY
  LINK SearchableComboListView)

foreach(_t BetterFontPicker SearchableComboListView BetterFontPickerDemo SearchableComboListViewDemo iterm2_combo_filter)
  target_compile_options(${_t} PRIVATE "${_swift5}")
  target_link_options(${_t} PRIVATE "${_padding}")
endforeach()

add_executable(iterm2_fixture caller/main.m)
target_compile_options(iterm2_fixture PRIVATE -fobjc-arc)
target_link_libraries(iterm2_fixture PRIVATE "-framework Cocoa")
target_link_options(iterm2_fixture PRIVATE "${_padding}")
mavergreen_swift_link(iterm2_fixture BetterFontPicker)
mavergreen_swift_link(iterm2_fixture SearchableComboListView)
# Installed, the frameworks sit beside it.
foreach(_p BUILD_RPATH INSTALL_RPATH)
  set_property(TARGET iterm2_fixture APPEND PROPERTY ${_p} @loader_path)
endforeach()

# Every class the nibs archive by name (a custom class: an @objc name, or a Swift class's mangled _TtC name) must be
# one the frameworks define, or the nib cannot load it.
set(_nib_files "${ITERM2_NIBS}/BetterFontPicker/MainViewController.nib/keyedobjects.nib"
               "${ITERM2_NIBS}/SearchableComboListView/SearchableComboView.nib/keyedobjects.nib")
get_filename_component(_clang_dir "${CMAKE_OBJC_COMPILER}" DIRECTORY)
find_program(ITERM2_OTOOL NAMES llvm-otool otool HINTS "${_clang_dir}" NO_DEFAULT_PATH)
find_program(ITERM2_OTOOL NAMES llvm-otool otool)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/nib-classes.ok"
  COMMAND "${CMAKE_COMMAND}" "-DNIBS=${_nib_files}"
          "-DFRAMEWORKS=$<TARGET_FILE:BetterFontPicker>;$<TARGET_FILE:SearchableComboListView>"
          "-DOTOOL=${ITERM2_OTOOL}" "-DAWK=${CMAKE_CURRENT_SOURCE_DIR}/nib-classes.awk"
          "-DOUT=${CMAKE_CURRENT_BINARY_DIR}/nib-classes.ok" -P "${CMAKE_CURRENT_SOURCE_DIR}/nib-classes.cmake"
  DEPENDS BetterFontPicker SearchableComboListView ${_nib_files}
          "${CMAKE_CURRENT_SOURCE_DIR}/nib-classes.cmake" "${CMAKE_CURRENT_SOURCE_DIR}/nib-classes.awk"
  COMMENT "Checking that the frameworks define every class their nibs name" VERBATIM)
add_custom_target(nib_classes ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/nib-classes.ok")
add_dependencies(iterm2_fixture nib_classes)

# AppKit's load command in each binary that links it is LC_LOAD_DYLIB, and its only weak imports from AppKit are the
# ones weak-absent-on-10.9.txt names (AppKit-NSVisualEffectView.tbd, above).
find_program(ITERM2_NM NAMES llvm-nm nm HINTS "${_clang_dir}" NO_DEFAULT_PATH)
find_program(ITERM2_NM NAMES llvm-nm nm)
set(_lc_binaries $<TARGET_FILE:BetterFontPicker> $<TARGET_FILE:SearchableComboListView> $<TARGET_FILE:iterm2_fixture>
                 $<TARGET_FILE:iterm2_combo_filter>)
add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/load-commands.ok"
  COMMAND "${CMAKE_COMMAND}" "-DBINARIES=${_lc_binaries}" "-DOTOOL=${ITERM2_OTOOL}" "-DNM=${ITERM2_NM}"
          "-DALLOW=${CMAKE_CURRENT_SOURCE_DIR}/weak-absent-on-10.9.txt" "-DOUT=${CMAKE_CURRENT_BINARY_DIR}/load-commands.ok"
          -P "${CMAKE_CURRENT_SOURCE_DIR}/load-commands.cmake"
  DEPENDS BetterFontPicker SearchableComboListView iterm2_fixture iterm2_combo_filter
          "${CMAKE_CURRENT_SOURCE_DIR}/load-commands.cmake" "${CMAKE_CURRENT_SOURCE_DIR}/weak-absent-on-10.9.txt"
  COMMENT "Checking that AppKit's load command is LC_LOAD_DYLIB" VERBATIM)
add_custom_target(load_commands ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/load-commands.ok")

install(TARGETS iterm2_fixture iterm2_combo_filter RUNTIME DESTINATION bin)
install(TARGETS BetterFontPicker SearchableComboListView FRAMEWORK DESTINATION bin)
