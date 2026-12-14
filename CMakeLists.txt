cmake_minimum_required(VERSION 3.31)

project(SpectrometerUI VERSION 1.0.2 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 23)

set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

option(BUILD_TESTS "Build tests" OFF)
option(USE_ASAN "Use Address Sanitizer" OFF)

set(COLOR_CORE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/CrumpetsKit/Sources/ColorCore")
set(COLOR_CORE_NAMES
    Analysis
    BlackBody
    Cri
    CriData
    Tm30
    Tm30Report
    Metrics
    Tm30Data
    BlueLightHazardData
    LuminousEfficiencyData
    ErythemalActionData
    VitaminDActionData
    CieXyz1931TwoDegData
    CieXyz1964TenDegData
    CieDIlluminantData
    ScotopicEfficiencyData
    MelanopicActionData
    Ohno2013
    Helpers
)
set(COLOR_CORE_FILES "${COLOR_CORE_DIR}/CMF10deg.inc")
foreach(name IN LISTS COLOR_CORE_NAMES)
    list(APPEND COLOR_CORE_FILES "${COLOR_CORE_DIR}/${name}.cpp" "${COLOR_CORE_DIR}/include/${name}.hpp")
endforeach()
list(APPEND COLOR_CORE_FILES "${COLOR_CORE_DIR}/include/Core.hpp" "${COLOR_CORE_DIR}/include/DataSeqIterp.hpp")

set(MEASUREMENT_FILES
    Headers.hpp
    Exposure.hpp
    SpdData.hpp
    Capture.hpp Capture.cpp
    SpectrometerWorker.hpp SpectrometerWorker.cpp
    TorchBearerWorker.hpp TorchBearerWorker.cpp
)

if(USE_ASAN)
    add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:-fsanitize=address;-fno-omit-frame-pointer>")
    add_link_options(-fsanitize=address)
endif()

find_package(Threads REQUIRED)
add_library(ColorCore STATIC ${COLOR_CORE_FILES})
target_include_directories(ColorCore PUBLIC "${COLOR_CORE_DIR}/include")
target_compile_options(ColorCore PRIVATE -Wsign-compare)
target_link_libraries(ColorCore PUBLIC Threads::Threads)
set_target_properties(ColorCore PROPERTIES AUTOMOC OFF AUTORCC OFF XCODE_ATTRIBUTE_SKIP_INSTALL YES)

include(apple/SwiftUI.cmake)
