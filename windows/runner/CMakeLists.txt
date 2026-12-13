cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "app_launch_bridge.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Reject duplicate flags before choosing the runner identity, just as on
# Android. The 18-byte key "YABUS_SUPER_ALPHA=" has no base64 padding.
get_directory_property(flutter_env DIRECTORY "${FLUTTER_MANAGED_DIR}"
                       DEFINITION FLUTTER_TOOL_ENVIRONMENT)
set(super_alpha_defines "")
foreach(setting IN LISTS flutter_env)
  if(setting MATCHES "^DART_DEFINES=(.*)$")
    string(REPLACE "," ";" entries "${CMAKE_MATCH_1}")
    list(APPEND super_alpha_defines ${entries})
  endif()
endforeach()
list(FILTER super_alpha_defines INCLUDE REGEX "^WUFCVVNfU1VQRVJfQUxQSEE9")
list(LENGTH super_alpha_defines super_alpha_count)
if(super_alpha_count GREATER 1)
  message(FATAL_ERROR "Specify YABUS_SUPER_ALPHA only once across --dart-define and --dart-define-from-file.")
elseif(super_alpha_defines STREQUAL "WUFCVVNfU1VQRVJfQUxQSEE9dHJ1ZQ==")
  target_compile_definitions(${BINARY_NAME} PRIVATE YABUS_SUPER_ALPHA)
endif()

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "windowsapp.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
