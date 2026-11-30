cmake_minimum_required(VERSION 3.20)

project(PulseBarWindows VERSION 0.2.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
  # Static CRT keeps the shipped exe free of any runtime installer, which also
  # keeps the private working set predictable.
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
  add_compile_options(/utf-8 /permissive- /W4)
endif()

add_library(pulsebar_core STATIC
  src/format.cpp
  src/geometry.cpp
  src/layout.cpp
)
target_include_directories(pulsebar_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

add_executable(PulseBar WIN32
  src/main.cpp
  src/sampler.cpp
  src/strip.cpp
  src/fullscreen.cpp
  src/hook.cpp
  src/ime.cpp
  src/settings.cpp
  src/paint.cpp
  src/processes.cpp
  src/dashboard.cpp
  src/window.cpp
  src/settingswindow.cpp
  src/autostart.cpp
)
target_link_libraries(PulseBar PRIVATE
  pulsebar_core user32 gdi32 shell32 advapi32 iphlpapi psapi ws2_32 pdh)
target_compile_definitions(PulseBar PRIVATE UNICODE _UNICODE)
target_include_directories(PulseBar PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)

add_executable(pulsebar_tests tests/tests.cpp)
target_link_libraries(pulsebar_tests PRIVATE pulsebar_core)

enable_testing()
add_test(NAME core COMMAND pulsebar_tests)
