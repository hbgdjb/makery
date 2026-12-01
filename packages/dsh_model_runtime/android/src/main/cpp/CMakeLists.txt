# Builds libdsh_llama.so (JNI shim + statically linked llama.cpp).
#
# The inference core is ported from llama.cpp's official Android example
# (examples/llama.android/lib/src/main/cpp/ai_chat.cpp): chat templates via
# llama-common, per-request sampler, system prompt + multi-turn conversation.
#
# Requires an Android NDK toolchain and a llama.cpp checkout:
#   cmake -S android/src/main/cpp -B build/llama-x86_64 -G Ninja \
#     -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
#     -DANDROID_ABI=x86_64 -DANDROID_PLATFORM=android-24 \
#     -DLLAMA_CPP_DIR=/path/to/llama.cpp
#
# See tools/build_llama_android.sh for the packaging step.

cmake_minimum_required(VERSION 3.18)
project(dsh_llama CXX)

if(NOT DEFINED LLAMA_CPP_DIR)
    message(FATAL_ERROR "LLAMA_CPP_DIR must point at a llama.cpp checkout")
endif()

set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "static llama.cpp" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON ON CACHE BOOL "chat templates + sampler helpers" FORCE)
set(LLAMA_BUILD_MTMD OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
set(LLAMA_SUBPROCESS OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "runtime CPU dispatch for cross builds" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "single shared object, static backends" FORCE)
set(GGML_CPU_KLEIDIAI OFF CACHE BOOL "avoid FetchContent download in offline builds" FORCE)

add_subdirectory(${LLAMA_CPP_DIR} ${CMAKE_BINARY_DIR}/llama.cpp EXCLUDE_FROM_ALL)

add_library(dsh_llama SHARED dsh_llama_jni.cpp)

target_compile_features(dsh_llama PRIVATE cxx_std_17)
target_compile_options(dsh_llama PRIVATE -O3 -fvisibility=hidden -Wall -Wextra)
target_include_directories(dsh_llama PRIVATE
        ${LLAMA_CPP_DIR}
        ${LLAMA_CPP_DIR}/common
        ${LLAMA_CPP_DIR}/include
        ${LLAMA_CPP_DIR}/ggml/include)

target_link_libraries(dsh_llama PRIVATE llama llama-common android log)

# EXCLUDE_FROM_ALL subdir targets are not always pulled in automatically, but
# llama-common's link interface references these archives; make the dependency
# explicit so single-target builds work.
add_dependencies(dsh_llama llama-common-base cpp-httplib)

# Android 15+ 16 KB page size compatibility
if(ANDROID)
    target_link_options(dsh_llama PRIVATE "-Wl,-z,max-page-size=16384")
endif()
