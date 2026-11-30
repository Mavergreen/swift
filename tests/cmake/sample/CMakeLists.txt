# The CMake module's sample (tests/cmake-module-test.sh): a Swift framework with an Objective-C umbrella
# header, an Objective-C program that calls it through its generated header, another framework imported as a
# module under a name that is not its umbrella header's, and a Swift program with @main.
cmake_minimum_required(VERSION 3.29)
project(MavergreenSwiftSample LANGUAGES C OBJC)
find_package(MavergreenSwift CONFIG REQUIRED)

mavergreen_swift_framework(Greeter
  SOURCES Greeter/Greeter.swift Greeter/Shout.swift
  UMBRELLA_HEADER Greeter/Greeter.h
  BRIDGING_HEADER bridging/Bridge.h)

add_executable(app app/main.m)
target_link_libraries(app PRIVATE "-framework Foundation")
mavergreen_swift_link(app Greeter)

# A framework whose module name differs from its umbrella header's, imported as a module.
mavergreen_swift_framework(Engine MODULE_NAME EngineKit SOURCES Engine/Engine.swift UMBRELLA_HEADER Engine/Engine.h)
add_executable(modapp modapp/main.m)
target_compile_options(modapp PRIVATE -fmodules "-fmodules-cache-path=${CMAKE_BINARY_DIR}/modapp-module-cache")
mavergreen_swift_link(modapp Engine)

mavergreen_swift_executable(swiftapp SOURCES swiftapp/AppDelegate.swift PARSE_AS_LIBRARY)

# The same program without PARSE_AS_LIBRARY, built only when asked for: its @main is refused.
mavergreen_swift_executable(swiftapp_toplevel SOURCES swiftapp/AppDelegate.swift)
set_target_properties(swiftapp_toplevel PROPERTIES EXCLUDE_FROM_ALL TRUE)

# A Swift program that imports a framework built here.
mavergreen_swift_executable(swiftclient SOURCES swiftclient/main.swift LINK Greeter)
