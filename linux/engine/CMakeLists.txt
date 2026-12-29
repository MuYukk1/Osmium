cmake_minimum_required(VERSION 3.22)
project(osmium_linux_engine LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

get_filename_component(ENGINE_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}" REALPATH)
get_filename_component(REPO "${ENGINE_SOURCE}/../.." ABSOLUTE)
set(MOBILE "${REPO}/mobile/android/app/src/main/cpp")
set(MBEDTLS "${REPO}/mobile/third_party/mbedtls")
if(NOT EXISTS "${MBEDTLS}/framework/CMakeLists.txt")
  message(FATAL_ERROR "Run git submodule update --init --recursive from the repository root.")
endif()

set(ENABLE_TESTING OFF CACHE BOOL "" FORCE)
set(ENABLE_PROGRAMS OFF CACHE BOOL "" FORCE)
set(USE_SHARED_MBEDTLS_LIBRARY OFF CACHE BOOL "" FORCE)
set(USE_STATIC_MBEDTLS_LIBRARY ON CACHE BOOL "" FORCE)
set(MBEDTLS_FATAL_WARNINGS OFF CACHE BOOL "" FORCE)
set(OPUS_BUILD_SHARED_LIBRARY OFF CACHE BOOL "" FORCE)
add_subdirectory("${MBEDTLS}" mbedtls EXCLUDE_FROM_ALL)
add_subdirectory("${REPO}/native/deps/opus" opus EXCLUDE_FROM_ALL)

find_package(PkgConfig REQUIRED)
find_package(Threads REQUIRED)
pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET libavcodec libavutil libswscale)
pkg_check_modules(XDESKTOP REQUIRED IMPORTED_TARGET x11 x11-xcb xcb xcb-shm xrandr xfixes xtst)
pkg_check_modules(PULSE REQUIRED IMPORTED_TARGET libpulse)
pkg_check_modules(GTK3 REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(WAYLAND_HOST IMPORTED_TARGET gio-unix-2.0 libpipewire-0.3 libei-1.0)
pkg_check_modules(XKBCOMMON IMPORTED_TARGET xkbcommon)

add_library(osmium_linux_engine SHARED
  LinuxVideoDecoder.cpp
  LinuxHost.cpp
  LinuxInk.cpp
  "${REPO}/native/posix/PosixTerminal.cpp"
  "${REPO}/native/posix/ClipboardFile.cpp"
  "${REPO}/native/posix/LanTls.cpp"
  "${MOBILE}/MobileLan.cpp"
  X11Desktop.cpp
  X11Clipboard.cpp
  PulseStream.cpp
  "${MOBILE}/MobileCrypto.cpp"
  "${MOBILE}/MobileTransport.cpp"
  "${MOBILE}/VideoReassembler.cpp"
  "${MOBILE}/AndroidAudioEngine.cpp"
  "${MOBILE}/OsmiumMobileApi.cpp"
)
set_target_properties(osmium_linux_engine PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_include_directories(osmium_linux_engine PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}"
  PRIVATE compat "${REPO}/mac/macos/engine/compat" "${MOBILE}" "${REPO}/native/osmium-engine/include")
target_link_libraries(osmium_linux_engine PRIVATE mbedtls mbedx509 mbedcrypto opus
  PkgConfig::GTK3 PkgConfig::FFMPEG PkgConfig::XDESKTOP PkgConfig::PULSE Threads::Threads util ${CMAKE_DL_LIBS})
target_link_options(osmium_linux_engine PRIVATE -Wl,--no-undefined)

if(WAYLAND_HOST_FOUND)
  target_sources(osmium_linux_engine PRIVATE WaylandDesktop.cpp WaylandCapture.cpp)
  target_link_libraries(osmium_linux_engine PRIVATE PkgConfig::WAYLAND_HOST)
  target_compile_definitions(osmium_linux_engine PRIVATE OSMIUM_WAYLAND_HOST)
endif()
if(XKBCOMMON_FOUND)
  target_link_libraries(osmium_linux_engine PRIVATE PkgConfig::XKBCOMMON)
  target_compile_definitions(osmium_linux_engine PRIVATE OSMIUM_XKBCOMMON)
endif()

add_executable(osmium_linux_session_test EXCLUDE_FROM_ALL tests/LinuxSessionTest.cpp)
target_include_directories(osmium_linux_session_test PRIVATE "${MOBILE}" "${REPO}/native/osmium-engine/include")
target_link_libraries(osmium_linux_session_test PRIVATE osmium_linux_engine
  PkgConfig::XDESKTOP Threads::Threads)
