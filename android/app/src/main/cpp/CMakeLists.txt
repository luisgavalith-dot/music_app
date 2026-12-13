cmake_minimum_required(VERSION 3.18.1)
project(whisper_ffi LANGUAGES C CXX)

set(WHISPER_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp" CACHE PATH "Path to whisper.cpp source tree")

set(WHISPER_SRCS
  ${WHISPER_SRC_DIR}/ggml/src/ggml.c
  ${WHISPER_SRC_DIR}/ggml/src/ggml-alloc.c
  ${WHISPER_SRC_DIR}/ggml/src/ggml-backend.cpp
  ${WHISPER_SRC_DIR}/ggml/src/ggml-backend-reg.cpp
  ${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/ggml-cpu.c
  ${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/ops.cpp
  ${WHISPER_SRC_DIR}/ggml/src/ggml-quants.c
  ${WHISPER_SRC_DIR}/src/whisper.cpp
  ${CMAKE_CURRENT_SOURCE_DIR}/whisper_ffi.cpp
)

set(WHISPER_INC_DIRS
  ${WHISPER_SRC_DIR}
  ${WHISPER_SRC_DIR}/include
  ${WHISPER_SRC_DIR}/ggml/include
  ${WHISPER_SRC_DIR}/ggml/src
)

add_library(whisper SHARED ${WHISPER_SRCS})

target_include_directories(whisper PUBLIC ${WHISPER_INC_DIRS})

target_compile_options(whisper PRIVATE
  -O3
  -DNDEBUG
  -ffast-math
  -fno-finite-math-only
)

if(ANDROID_ABI STREQUAL "arm64-v8a")
  target_compile_options(whisper PRIVATE -march=armv8.2-a+dotprod)
elseif(ANDROID_ABI STREQUAL "armeabi-v7a")
  target_compile_options(whisper PRIVATE -mfpu=neon -mfp16-format=ieee)
endif()

if(CXX_COMPILER_ID MATCHES "Clang|GNU")
  target_compile_options(whisper PRIVATE -fexceptions -frtti)
endif()

target_compile_definitions(whisper PRIVATE
  WHISPER_VERSION="1.9.6"
)

target_link_libraries(whisper PRIVATE android log dl pthread m)

set_target_properties(whisper PROPERTIES
  LIBRARY_OUTPUT_NAME whisper
)
