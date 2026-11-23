# MavergreenSwiftConfig.cmake -- the CMake package of Swift for Mavericks: Swift frameworks and programs
# for OS X 10.9 from a CMake project, with this toolchain's swiftc.
#
#   project(X LANGUAGES C OBJC)
#   find_package(MavergreenSwift CONFIG REQUIRED)   # CMAKE_PREFIX_PATH=<toolchain>, or -DMavergreenSwift_DIR
#
# Finding the package makes <toolchain>/bin/swiftc the Swift compiler and enables Swift; it refuses a Swift
# compiler already chosen otherwise, and any generator but Ninja. MavergreenSwift_PREFIX is the toolchain;
# by default the one this file is installed in (<toolchain>/share/cmake/MavergreenSwift).
#
#   mavergreen_swift_framework(<target> SOURCES <swift>... UMBRELLA_HEADER <h> [MODULE_NAME <M>]
#                              [BRIDGING_HEADER <h>] [LINK <target>...])
#     <M>.framework (M defaults to <target>): a shared library whose Swift imports its own umbrella header
#     (its underlying module, through a generated framework module map, shipped in Modules/), and whose
#     generated Objective-C header is Headers/<M>-Swift.h. Its install name is
#     @rpath/<M>.framework/Versions/A/<M>, and it finds the Swift runtime and its sibling frameworks by its
#     rpaths: the installed runtime's and @loader_path/../Frameworks. Linking a framework does not copy it
#     into anything.
#   mavergreen_swift_executable(<target> SOURCES <swift>... [PARSE_AS_LIBRARY] [LINK <target>...])
#     A Swift program; PARSE_AS_LIBRARY when its entry point is @main or @NSApplicationMain in a file
#     not named main.swift.
#   mavergreen_swift_link(<target> <framework-target>)
#     An Objective-C or C target that calls a framework above: it includes the framework's Headers (the
#     umbrella header and <M>-Swift.h) and gets the same rpaths.
#
# Objective-C++ that imports a generated header with -fmodules does not build with clang 22 against the
# 10.9 SDK (a module cycle between Darwin and libc++'s string.h); compile it with -fno-cxx-modules.
include_guard(GLOBAL)

if(NOT MavergreenSwift_PREFIX)
  get_filename_component(MavergreenSwift_PREFIX "${CMAKE_CURRENT_LIST_DIR}/../../.." ABSOLUTE)
endif()
set(MavergreenSwift_PREFIX "${MavergreenSwift_PREFIX}" CACHE PATH "the Swift for Mavericks toolchain")
set(_mgs_swiftc "${MavergreenSwift_PREFIX}/bin/swiftc")
if(NOT EXISTS "${_mgs_swiftc}")
  message(FATAL_ERROR "MavergreenSwift: no swiftc at ${_mgs_swiftc}; set MavergreenSwift_PREFIX to the toolchain")
endif()
# platform: CMake builds Swift with the Ninja and Xcode generators only, and Xcode's would be Xcode's swiftc.
if(NOT CMAKE_GENERATOR MATCHES "Ninja")
  message(FATAL_ERROR "MavergreenSwift: Swift builds with the Ninja generator (cmake -G Ninja), not ${CMAKE_GENERATOR}")
endif()
get_property(_mgs_languages GLOBAL PROPERTY ENABLED_LANGUAGES)
if(CMAKE_Swift_COMPILER OR "Swift" IN_LIST _mgs_languages)
  file(REAL_PATH "${CMAKE_Swift_COMPILER}" _mgs_theirs)
  file(REAL_PATH "${_mgs_swiftc}" _mgs_ours)
  if(NOT _mgs_theirs STREQUAL _mgs_ours)
    message(FATAL_ERROR "MavergreenSwift: CMAKE_Swift_COMPILER is ${CMAKE_Swift_COMPILER}, not ${_mgs_swiftc}")
  endif()
endif()
set(CMAKE_Swift_COMPILER "${_mgs_swiftc}" CACHE FILEPATH "Swift for Mavericks' swiftc")
enable_language(Swift)
# platform: CMake hands swiftc CMAKE_OSX_SYSROOT (-sdk), after the wrapper's own; the family's toolchain file
#           pins the 10.9 SDK without SDKSettings.json, from which swiftc records SDK 0 in all it links. Given
#           no -sdk, the wrapper reads its copy of the same SDK, which has one.
if(CMAKE_OSX_SYSROOT AND NOT EXISTS "${CMAKE_OSX_SYSROOT}/SDKSettings.json")
  set(CMAKE_Swift_SYSROOT_FLAG "")
endif()
# platform: this toolchain's swiftc is the legacy driver, which ignores -incremental (CMake's default mode)
#           with a warning on every compile; single-file mode passes neither -incremental nor -wmo.
if(NOT DEFINED CMAKE_Swift_COMPILATION_MODE)
  set(CMAKE_Swift_COMPILATION_MODE singlefile)
endif()

# The rpaths: the installed runtime's, and @loader_path/../Frameworks, for a framework beside the program
# (an app's Contents/Frameworks).
# platform: swiftc already gives what it links the runtime's rpath, and ld64.lld warns on each duplicate,
#           so a target swiftc links (a framework, a Swift program) gets only the second from here.

function(mavergreen_swift_framework target)
  cmake_parse_arguments(PARSE_ARGV 1 _mgs "" "UMBRELLA_HEADER;MODULE_NAME;BRIDGING_HEADER" "SOURCES;LINK")
  if(_mgs_UNPARSED_ARGUMENTS)
    message(FATAL_ERROR "mavergreen_swift_framework(${target}): unknown arguments ${_mgs_UNPARSED_ARGUMENTS}")
  endif()
  if(NOT _mgs_SOURCES OR NOT _mgs_UMBRELLA_HEADER)
    message(FATAL_ERROR "mavergreen_swift_framework(${target}): SOURCES and UMBRELLA_HEADER are required")
  endif()
  if(NOT _mgs_MODULE_NAME)
    set(_mgs_MODULE_NAME "${target}")
  endif()
  set(m "${_mgs_MODULE_NAME}")
  get_filename_component(umbrella "${_mgs_UMBRELLA_HEADER}" ABSOLUTE)
  add_library(${target} SHARED ${_mgs_SOURCES} "${umbrella}")
  set(modulemap "${CMAKE_CURRENT_BINARY_DIR}/${target}.modulemap/module.modulemap")
  set(body "framework module ${m} {\n  umbrella header \"${m}.h\"\n  export *\n  module * { export * }\n")
  file(WRITE "${modulemap}" "${body}}\n")
  # The underlying module, as Swift imports it while the framework is built: <M>.framework with the module
  # map and the umbrella header (a link to the source, so its own includes resolve beside it).
  # platform: swiftc refuses -import-objc-header beside -import-underlying-module ("using bridging headers
  #           with framework targets is unsupported"), so a bridging header is a submodule of the underlying
  #           module instead, which only the framework's own Swift sees: the shipped module map has none.
  set(underlying "${CMAKE_CURRENT_BINARY_DIR}/${target}.underlying")
  file(MAKE_DIRECTORY "${underlying}/${m}.framework/Modules" "${underlying}/${m}.framework/Headers")
  if(_mgs_BRIDGING_HEADER)
    get_filename_component(bridging "${_mgs_BRIDGING_HEADER}" ABSOLUTE)
    string(APPEND body "  module ${m}_BridgingHeader {\n    header \"${bridging}\"\n    export *\n  }\n")
  endif()
  file(WRITE "${underlying}/${m}.framework/Modules/module.modulemap" "${body}}\n")
  file(CREATE_LINK "${umbrella}" "${underlying}/${m}.framework/Headers/${m}.h" SYMBOLIC)
  set_source_files_properties("${modulemap}" PROPERTIES MACOSX_PACKAGE_LOCATION Modules)
  target_sources(${target} PRIVATE "${modulemap}")
  set_target_properties(${target} PROPERTIES
    FRAMEWORK TRUE
    FRAMEWORK_VERSION A
    OUTPUT_NAME "${m}"
    Swift_MODULE_NAME "${m}"
    PUBLIC_HEADER "${umbrella}"
    INSTALL_NAME_DIR "@rpath"
    BUILD_WITH_INSTALL_NAME_DIR TRUE
    BUILD_RPATH "@loader_path/../Frameworks"
    INSTALL_RPATH "@loader_path/../Frameworks")
  # platform: CMake links a framework's Headers and Resources to Versions/Current, but not its Modules.
  add_custom_command(TARGET ${target} POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E create_symlink Versions/Current/Modules "$<TARGET_BUNDLE_DIR:${target}>/Modules" VERBATIM)
  set(headers "$<TARGET_BUNDLE_DIR:${target}>/Versions/A/Headers")
  target_compile_options(${target} PRIVATE
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-F \"${underlying}\">"
    "$<$<COMPILE_LANGUAGE:Swift>:-import-underlying-module>"
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-emit-objc-header -emit-objc-header-path \"${headers}/${m}-Swift.h\">")
  if(_mgs_LINK)
    target_link_libraries(${target} PRIVATE ${_mgs_LINK})
  endif()
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_HEADERS "${headers}")
endfunction()

function(mavergreen_swift_executable target)
  cmake_parse_arguments(PARSE_ARGV 1 _mgs "PARSE_AS_LIBRARY" "" "SOURCES;LINK")
  if(_mgs_UNPARSED_ARGUMENTS OR NOT _mgs_SOURCES)
    message(FATAL_ERROR "mavergreen_swift_executable(${target}): SOURCES <swift>... [PARSE_AS_LIBRARY] [LINK <target>...]")
  endif()
  add_executable(${target} ${_mgs_SOURCES})
  if(_mgs_PARSE_AS_LIBRARY)
    target_compile_options(${target} PRIVATE "$<$<COMPILE_LANGUAGE:Swift>:-parse-as-library>")
  endif()
  set_target_properties(${target} PROPERTIES BUILD_RPATH "@loader_path/../Frameworks" INSTALL_RPATH "@loader_path/../Frameworks")
  if(_mgs_LINK)
    target_link_libraries(${target} PRIVATE ${_mgs_LINK})
  endif()
endfunction()

function(mavergreen_swift_link target framework)
  get_target_property(headers ${framework} _MAVERGREEN_SWIFT_HEADERS)
  if(NOT headers)
    message(FATAL_ERROR "mavergreen_swift_link(${target} ${framework}): ${framework} is no mavergreen_swift_framework")
  endif()
  target_include_directories(${target} PRIVATE "${headers}")
  target_link_libraries(${target} PRIVATE ${framework})
  # platform: Ninja orders a target's compiles after only the custom commands of what it links (not even
  #           add_dependencies changes that), but <M>-Swift.h comes from the framework's Swift compile; a
  #           custom command of this target's own, after the framework, holds its compiles back until then.
  set(stamp "${CMAKE_CURRENT_BINARY_DIR}/${target}.dir-${framework}-Swift.h.stamp")
  add_custom_command(OUTPUT "${stamp}" COMMAND "${CMAKE_COMMAND}" -E touch "${stamp}" DEPENDS ${framework} VERBATIM)
  target_sources(${target} PRIVATE "${stamp}")
  foreach(p BUILD_RPATH INSTALL_RPATH)
    set_property(TARGET ${target} APPEND PROPERTY ${p} /usr/local/mavergreen/swift-runtime/lib/swift @loader_path/../Frameworks)
  endforeach()
endfunction()
