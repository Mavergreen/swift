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
#     not named main.swift. In either, LINK links each target named, and a framework above among them is one
#     the Swift can import.
#   mavergreen_swift_link(<target> <framework-target>)
#     An Objective-C or C target that calls a framework above: it includes the framework's Headers (the
#     umbrella header and <M>-Swift.h, as "M-Swift.h" or <M/M-Swift.h>) and gets the same rpaths.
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
# spec: "The overlays" -- the toolchain's swiftc makes its SDK view, SDKSettings.json included (from which swiftc
#       records the SDK version in what it links), from the plain SDK, by its real path. So Swift is handed the plain
#       SDK the sysroot is: the sysroot itself (the family's toolchain file pins it bare) or, for a copy that adds
#       SDKSettings.json beside links into it (fetch_sdk.sh's MAVERICKS_SDK_SETTINGS_JSON=1), the SDK its
#       SDKSettings.plist is of.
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
file(REAL_PATH "${CMAKE_OSX_SYSROOT}/SDKSettings.plist" _mgs_plist)
get_filename_component(MavergreenSwift_SDK "${_mgs_plist}" DIRECTORY)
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
# spec: "The overlays" -- a generated header is written as swiftc's SDK view shows the SDK (a [String] is
#       NSArray<NSString *>, which 10.9's own NSArray refuses), so whatever includes it reads the SDK through the
#       same view: the one the wrapper applies to this SDK, as its own -### names it (its -sdk, the view's
#       sdk/MacOSX10.9.sdk), never derived here. Each C, Objective-C, C++ and Objective-C++ compile then reads
#       that view's SDK and overlay.json, after its other flags, so they win over the sysroot's.
set(_mgs_probe "${CMAKE_BINARY_DIR}${CMAKE_FILES_DIRECTORY}/MavergreenSwift/sdk-view.swift")
file(WRITE "${_mgs_probe}" "")
# "-###" is quoted: unquoted, CMake reads its # as a comment and swiftc compiles stdin.
execute_process(COMMAND "${CMAKE_COMMAND}" -E env "SDKROOT=${MavergreenSwift_SDK}" "${_mgs_swiftc}" "-###" -typecheck "${_mgs_probe}"
                OUTPUT_VARIABLE _mgs_out ERROR_VARIABLE _mgs_err RESULT_VARIABLE _mgs_rc)
if(NOT _mgs_rc EQUAL 0 OR NOT _mgs_out MATCHES " -sdk \"?([^\" ]+)/sdk/MacOSX10\\.9\\.sdk\"? ")
  message(FATAL_ERROR "MavergreenSwift: ${_mgs_swiftc} names no SDK view of ${MavergreenSwift_SDK}: ${_mgs_err}")
endif()
set(MavergreenSwift_SDK_VIEW "${CMAKE_MATCH_1}")
if(NOT EXISTS "${MavergreenSwift_SDK_VIEW}/overlay.json")
  message(FATAL_ERROR "MavergreenSwift: the SDK view ${MavergreenSwift_SDK_VIEW} has no overlay.json")
endif()
foreach(_mgs_lang C OBJC CXX OBJCXX)
  if(DEFINED CMAKE_${_mgs_lang}_COMPILE_OBJECT)
    string(REPLACE "<FLAGS>" "<FLAGS> -isysroot \"${MavergreenSwift_SDK_VIEW}/sdk/MacOSX10.9.sdk\" -ivfsoverlay \"${MavergreenSwift_SDK_VIEW}/overlay.json\""
           CMAKE_${_mgs_lang}_COMPILE_OBJECT "${CMAKE_${_mgs_lang}_COMPILE_OBJECT}")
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

# _mgs_link_swift(<target> <linked>...) -- a Swift target's LINK: it links each, and imports a framework of the
# package's through its module map (mavergreen_swift_framework's <target>.imports).
# platform: a Swift client finds a framework's Swift module through the -I CMake gives it, and the clang module under
#           it only through -F; and Ninja compiles the client once the framework's Swift module is written, before
#           the framework is linked and so complete, so -F names a framework that is complete from configuration on.
function(_mgs_link_swift target)
  if(NOT ARGN)
    return()
  endif()
  target_link_libraries(${target} PRIVATE ${ARGN})
  foreach(l IN LISTS ARGN)
    if(TARGET ${l})
      get_target_property(d ${l} _MAVERGREEN_SWIFT_IMPORTS)
      if(d)
        target_compile_options(${target} PRIVATE "$<$<COMPILE_LANGUAGE:Swift>:SHELL:-F \"${d}\">")
      endif()
    endif()
  endforeach()
endfunction()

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
  # The module map it ships, written into <M>.framework as its clients' Swift imports it while it is built (the
  # framework itself is complete only once it is linked), with the umbrella header beside it as below.
  # platform: clang, looking for a module no search path has, loads the module map of each subdirectory of an
  #           include directory, the build directory among them; so no module map sits in one of its own.
  set(imports "${CMAKE_CURRENT_BINARY_DIR}/${target}.imports")
  set(modulemap "${imports}/${m}.framework/Modules/module.modulemap")
  set(body "framework module ${m} {\n  umbrella header \"${umbrella_name}\"\n  export *\n  module * { export * }\n")
  file(WRITE "${modulemap}" "${body}}\n")
  file(MAKE_DIRECTORY "${imports}/${m}.framework/Headers")
  file(CREATE_LINK "${umbrella}" "${imports}/${m}.framework/Headers/${umbrella_name}" SYMBOLIC)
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
  _mgs_link_swift(${target} ${_mgs_LINK})
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_HEADERS "${headers}")
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_FRAMEWORKS "${outdir}")
  set_property(TARGET ${target} PROPERTY _MAVERGREEN_SWIFT_IMPORTS "${imports}")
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
  _mgs_link_swift(${target} ${_mgs_LINK})
endfunction()

function(mavergreen_swift_link target framework)
  get_target_property(headers ${framework} _MAVERGREEN_SWIFT_HEADERS)
  if(NOT headers)
    message(FATAL_ERROR "mavergreen_swift_link(${target} ${framework}): ${framework} is no mavergreen_swift_framework")
  endif()
  # The framework's headers, by their own names ("M-Swift.h") and as the framework's (<M/M-Swift.h>).
  get_target_property(frameworks ${framework} _MAVERGREEN_SWIFT_FRAMEWORKS)
  target_include_directories(${target} PRIVATE "${headers}")
  target_compile_options(${target} PRIVATE "$<$<COMPILE_LANGUAGE:C,OBJC,CXX,OBJCXX>:SHELL:-F \"${frameworks}\">")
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
