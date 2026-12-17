cmake_minimum_required(VERSION 3.22.1)
project(tinyasr_jni LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Configure whisper.cpp / ggml for static Android cross-compilation
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(WHISPER_ALL_WARNINGS OFF CACHE BOOL "" FORCE)

set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_CCACHE OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(GGML_ALL_WARNINGS OFF CACHE BOOL "" FORCE)

# Enable -O3 optimization on Release builds for ggml, whisper, and tinyasr_jni
add_compile_options($<$<CONFIG:Release>:-O3>)

add_subdirectory(whisper.cpp)

add_library(tinyasr_jni SHARED
    tinyasr_jni.cpp
)

target_compile_features(tinyasr_jni PRIVATE cxx_std_17)

find_library(LOG_LIB log REQUIRED)
find_library(ANDROID_LIB android REQUIRED)

target_link_libraries(tinyasr_jni PRIVATE
    whisper
    ${LOG_LIB}
    ${ANDROID_LIB}
)
