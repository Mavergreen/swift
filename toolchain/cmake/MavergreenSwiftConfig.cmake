# MavergreenSwiftConfig.cmake -- the CMake package of Swift for Mavericks: Swift frameworks and programs
# for OS X 10.9 from a CMake project, with this toolchain's swiftc.
#
#   project(X LANGUAGES C OBJC)
#   find_package(MavergreenSwift CONFIG REQUIRED)   # CMAKE_PREFIX_PATH=<toolchain>, or -DMavergreenSwift_DIR
#
# Finding the package makes <toolchain>/bin/swiftc the Swift compiler and enables Swift; it refuses a Swift
# compiler already chosen otherwise, any generator but Ninja (Ninja Multi-Config included), and a
# CMAKE_OSX_SYSROOT that is not the Mac OS X 10.9 SDK; Swift reads that SDK too, whatever SDKROOT says.
# MavergreenSwift_PREFIX is the toolchain; by default the one this file is installed in
# (<toolchain>/share/cmake/MavergreenSwift).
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
# platform: CMake builds Swift with the Ninja and Xcode generators only, and Xcode's would be Xcode's swiftc;
#           Ninja Multi-Config puts each configuration's framework in its own directory, which the generated
#           header's copy cannot name.
if(NOT CMAKE_GENERATOR STREQUAL "Ninja")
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
# The SDK: CMAKE_OSX_SYSROOT must be the Mac OS X 10.9 SDK, which Objective-C reads, and Swift reads the same.
# platform: swiftc records the SDK version in what it links only from an SDK's SDKSettings.json, which the
#           10.9 SDK lacks; the family's toolchain file pins it bare. The toolchain's fetch_sdk.sh gives a copy
#           of the pinned SDK with one, which Swift reads instead when the sysroot is that SDK without it.
if(NOT CMAKE_OSX_SYSROOT)
  message(FATAL_ERROR "MavergreenSwift: CMAKE_OSX_SYSROOT is not set; set it to the Mac OS X 10.9 SDK "
                      "(shipyard's MavericksToolchain.cmake does)")
endif()
set(_mgs_sdk_version "")
if(EXISTS "${CMAKE_OSX_SYSROOT}/SDKSettings.plist")
  file(READ "${CMAKE_OSX_SYSROOT}/SDKSettings.plist" _mgs_settings)
  if(_mgs_settings MATCHES "<key>Version</key>[ \t\r\n]*<string>([0-9.]+)</string>")
    set(_mgs_sdk_version "${CMAKE_MATCH_1}")
  endif()
endif()
if(NOT _mgs_sdk_version MATCHES "^10\\.9(\\.|$)")
  message(FATAL_ERROR "MavergreenSwift: CMAKE_OSX_SYSROOT ${CMAKE_OSX_SYSROOT} is not the Mac OS X 10.9 SDK "
                      "(its SDKSettings.plist says '${_mgs_sdk_version}')")
endif()
if(EXISTS "${CMAKE_OSX_SYSROOT}/SDKSettings.json")
  set(MavergreenSwift_SDK "${CMAKE_OSX_SYSROOT}")
else()
  execute_process(COMMAND "${CMAKE_COMMAND}" -E env MAVERICKS_SDK_SETTINGS_JSON=1
                          sh "${MavergreenSwift_PREFIX}/libexec/mavergreen-swift/fetch_sdk.sh"
                  OUTPUT_VARIABLE MavergreenSwift_SDK OUTPUT_STRIP_TRAILING_WHITESPACE RESULT_VARIABLE _mgs_rc)
  set(_mgs_same FALSE)
  if(_mgs_rc EQUAL 0 AND EXISTS "${MavergreenSwift_SDK}/SDKSettings.json")
    file(REAL_PATH "${MavergreenSwift_SDK}/SDKSettings.plist" _mgs_theirs)
    file(REAL_PATH "${CMAKE_OSX_SYSROOT}/SDKSettings.plist" _mgs_ours)
    if(_mgs_theirs STREQUAL _mgs_ours)
      set(_mgs_same TRUE)
    endif()
  endif()
  if(NOT _mgs_same)
    message(FATAL_ERROR "MavergreenSwift: CMAKE_OSX_SYSROOT ${CMAKE_OSX_SYSROOT} has no SDKSettings.json, and the "
                        "toolchain's copy of the pinned 10.9 SDK with one ('${MavergreenSwift_SDK}') is not of it")
  endif()
endif()
# platform: CMake would hand swiftc -sdk ${CMAKE_OSX_SYSROOT}, and the wrapper reads $SDKROOT from wherever the
#           build runs; Swift has no compiler launcher in CMake, so each Swift rule runs swiftc with SDKROOT set
#           to the SDK resolved here, which the wrapper passes as -sdk and roots its importer overlay at.
set(CMAKE_Swift_SYSROOT_FLAG "")
foreach(_mgs_rule COMPILE_OBJECT CREATE_SHARED_LIBRARY CREATE_SHARED_MODULE CREATE_STATIC_LIBRARY
                  LINK_EXECUTABLE LINK_EXECUTABLE_WITH_EXPORTS)
  if(DEFINED CMAKE_Swift_${_mgs_rule})
    string(REPLACE "<CMAKE_Swift_COMPILER>" "\"${CMAKE_COMMAND}\" -E env \"SDKROOT=${MavergreenSwift_SDK}\" <CMAKE_Swift_COMPILER>"
           CMAKE_Swift_${_mgs_rule} "${CMAKE_Swift_${_mgs_rule}}")
  endif()
endforeach()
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
  # The module map names the umbrella header by its own name, which is the name it ships under
  # (PUBLIC_HEADER): callers keep writing #import <M/Its.h>, and its quoted includes of its neighbours still
  # resolve. Renaming it <M>.h would break both.
  get_filename_component(umbrella_name "${umbrella}" NAME)
  add_library(${target} SHARED ${_mgs_SOURCES} "${umbrella}")
  set(modulemap "${CMAKE_CURRENT_BINARY_DIR}/${target}.modulemap/module.modulemap")
  set(body "framework module ${m} {\n  umbrella header \"${umbrella_name}\"\n  export *\n  module * { export * }\n")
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
  file(CREATE_LINK "${umbrella}" "${underlying}/${m}.framework/Headers/${umbrella_name}" SYMBOLIC)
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
  # platform: swiftc writes <M>-Swift.h as a side effect of the Swift compile, which no Ninja edge declares,
  #           so Ninja would never see it change, and an Objective-C file that includes it would not be
  #           recompiled. swiftc writes it privately; a custom command whose output it is copies it into the
  #           framework (only when it differs, so an unchanged header recompiles nothing), and the
  #           framework's callers depend on that output.
  get_target_property(outdir ${target} LIBRARY_OUTPUT_DIRECTORY)
  if(NOT outdir)
    set(outdir "${CMAKE_CURRENT_BINARY_DIR}")
  endif()
  set(headers "${outdir}/${m}.framework/Versions/A/Headers")
  set(private_header "${CMAKE_CURRENT_BINARY_DIR}/${target}.swift-h/${m}-Swift.h")
  file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/${target}.swift-h")
  target_compile_options(${target} PRIVATE
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-F \"${underlying}\">"
    "$<$<COMPILE_LANGUAGE:Swift>:-import-underlying-module>"
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-emit-objc-header -emit-objc-header-path \"${private_header}\">")
  add_custom_command(OUTPUT "${headers}/${m}-Swift.h"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${private_header}" "${headers}/${m}-Swift.h"
    DEPENDS ${target} COMMENT "Copying ${m}-Swift.h into ${m}.framework" VERBATIM)
  add_custom_target(${target}_SwiftHeader ALL DEPENDS "${headers}/${m}-Swift.h")
  if(_mgs_LINK)
    target_link_libraries(${target} PRIVATE ${_mgs_LINK})
  endif()
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_HEADERS "${headers}")
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_HEADER "${headers}/${m}-Swift.h")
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
  #           add_dependencies changes that); as a source of this target, the framework's <M>-Swift.h, a
  #           custom command's output, is made before them, and a change to it recompiles what includes it.
  get_target_property(header ${framework} _MAVERGREEN_SWIFT_HEADER)
  set_source_files_properties("${header}" TARGET_DIRECTORY ${target} PROPERTIES GENERATED TRUE HEADER_FILE_ONLY TRUE)
  target_sources(${target} PRIVATE "${header}")
  add_dependencies(${target} ${framework}_SwiftHeader)
  foreach(p BUILD_RPATH INSTALL_RPATH)
    set_property(TARGET ${target} APPEND PROPERTY ${p} /usr/local/mavergreen/swift-runtime/lib/swift @loader_path/../Frameworks)
  endforeach()
endfunction()
