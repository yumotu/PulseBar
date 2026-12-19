cmake_minimum_required(VERSION 3.20)

project(PulseBarWindows VERSION 1.6.1 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
  # Static CRT keeps the shipped exe free of any runtime installer, which also
  # keeps the private working set predictable.
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
  add_compile_options(/utf-8 /permissive- /W4)
else()
  add_compile_options(-Wall -Wextra)
endif()

# Zstandard v1.5.7 decompression (already vendored in ../Sources/CZstd/zstd)
set(ZSTD_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../Sources/CZstd/zstd")
add_library(pulsebar_zstd STATIC
  "${ZSTD_ROOT}/common/debug.c"
  "${ZSTD_ROOT}/common/entropy_common.c"
  "${ZSTD_ROOT}/common/error_private.c"
  "${ZSTD_ROOT}/common/fse_decompress.c"
  "${ZSTD_ROOT}/common/pool.c"
  "${ZSTD_ROOT}/common/threading.c"
  "${ZSTD_ROOT}/common/xxhash.c"
  "${ZSTD_ROOT}/common/zstd_common.c"
  "${ZSTD_ROOT}/decompress/huf_decompress.c"
  "${ZSTD_ROOT}/decompress/zstd_ddict.c"
  "${ZSTD_ROOT}/decompress/zstd_decompress.c"
  "${ZSTD_ROOT}/decompress/zstd_decompress_block.c"
)
target_include_directories(pulsebar_zstd PUBLIC "${ZSTD_ROOT}" "${ZSTD_ROOT}/common")
target_compile_definitions(pulsebar_zstd PRIVATE ZSTD_DISABLE_ASM)
if(NOT MSVC)
  target_compile_options(pulsebar_zstd PRIVATE -w)
endif()

add_library(pulsebar_core STATIC
  src/format.cpp
  src/geometry.cpp
  src/layout.cpp
)
target_include_directories(pulsebar_core PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

# Pure C++17 AI stats core (no Windows.h dependency; unit-tested directly).
add_library(pulsebar_ai STATIC
  src/ai/json_lite.cpp
  src/ai/protobuf.cpp
  src/ai/model_pricing.cpp
  src/ai/ai_models.cpp
  src/ai/ai_parsers.cpp
)
target_include_directories(pulsebar_ai PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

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
  src/ai_view.cpp
  src/window.cpp
  src/settingswindow.cpp
  src/autostart.cpp
  src/ai/zstd_inflate.cpp
  src/ai/sqlite_ro.cpp
  src/ai/ai_collector.cpp
  src/ai/quota_client.cpp
)
target_link_libraries(PulseBar PRIVATE
  pulsebar_core pulsebar_ai pulsebar_zstd
  user32 gdi32 shell32 advapi32 iphlpapi psapi ws2_32 pdh winhttp)
target_compile_definitions(PulseBar PRIVATE UNICODE _UNICODE)
target_include_directories(PulseBar PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
if(MINGW)
  target_link_options(PulseBar PRIVATE -static -municode)
endif()

add_executable(pulsebar_tests tests/tests.cpp)
target_link_libraries(pulsebar_tests PRIVATE pulsebar_core pulsebar_ai)
if(MINGW)
  target_link_options(pulsebar_tests PRIVATE -static)
endif()

enable_testing()
add_test(NAME core COMMAND pulsebar_tests)
