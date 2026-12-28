cmake_minimum_required(VERSION 3.18.1)
project(whisper_ffi LANGUAGES C CXX)

set(WHISPER_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/whisper.cpp" CACHE PATH "Path to whisper.cpp source tree")

# Only include the essential ggml source files for Android.
# ggml-cpu.c and ggml-version.h live in whisper_overrides because they need
# Android NDK compatibility fixes that are not in the pinned upstream commit.
set(WHISPER_SRCS
  "${WHISPER_SRC_DIR}/ggml/src/ggml.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-alloc.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-backend.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-backend-meta.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-backend-reg.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-opt.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-quants.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-threading.cpp"
  "${CMAKE_CURRENT_SOURCE_DIR}/whisper_overrides/ggml-cpu.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/ggml-cpu.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/binary-ops.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/hbm.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/ops.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/quants.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/traits.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/unary-ops.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/vec.cpp"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/arch/arm/quants.c"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/tiled/tiled.cpp"
  "${WHISPER_SRC_DIR}/src/whisper.cpp"
  "${CMAKE_CURRENT_SOURCE_DIR}/whisper_ffi.cpp"
)

set(WHISPER_INC_DIRS
  "${CMAKE_CURRENT_SOURCE_DIR}/whisper_overrides"
  "${WHISPER_SRC_DIR}"
  "${WHISPER_SRC_DIR}/include"
  "${WHISPER_SRC_DIR}/ggml/include"
  "${WHISPER_SRC_DIR}/ggml/src"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/arch/arm"
  "${WHISPER_SRC_DIR}/ggml/src/ggml-cpu/tiled"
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
  target_compile_definitions(whisper PRIVATE GGML_USE_NEON)
elseif(ANDROID_ABI STREQUAL "armeabi-v7a")
  target_compile_options(whisper PRIVATE -mfpu=neon)
  target_compile_definitions(whisper PRIVATE GGML_USE_NEON)
endif()

if(CXX_COMPILER_ID MATCHES "Clang|GNU")
  target_compile_options(whisper PRIVATE -fexceptions -frtti)
endif()

target_compile_definitions(whisper PRIVATE
  WHISPER_VERSION="1.9.6"
  PARAKEET_VERSION="1.9.6"
  # Registers the CPU backend in ggml's backend registry — without it
  # ggml_backend_dev_by_type(CPU) returns null and whisper_init aborts.
  GGML_USE_CPU
)

target_link_libraries(whisper PRIVATE android log dl m)

set_target_properties(whisper PROPERTIES
  LIBRARY_OUTPUT_NAME whisper
)
