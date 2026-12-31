cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "session_clipboard.cc"
  "agreement_window.cc"
  "feedback_window.cc"
  "osmium_plugin.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
pkg_check_modules(XLIB REQUIRED IMPORTED_TARGET x11)
pkg_check_modules(WEBKIT REQUIRED IMPORTED_TARGET webkit2gtk-4.1>=2.40)
target_link_libraries(${BINARY_NAME} PRIVATE osmium_linux_engine PkgConfig::XLIB PkgConfig::WEBKIT)
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_20)

# Tray icon support is optional so the runner still builds where the library is
# not installed.
if(APPINDICATOR_FOUND)
  target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::APPINDICATOR)
  target_compile_definitions(${BINARY_NAME} PRIVATE HAVE_APPINDICATOR)
endif()

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
