cmake_minimum_required(VERSION 3.31)

project(SpectrometerUI VERSION 1.0.2 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 23)

set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

option(BUILD_TESTS "Build tests" OFF)
option(USE_ASAN "Use Address Sanitizer" OFF)

set(COLOR_CORE_FILES
    Core.hpp
    Analysis.hpp Analysis.cpp
    BlackBody.hpp BlackBody.cpp
    DataSeqIterp.hpp
    Cri.cpp Cri.hpp
    CriData.cpp CriData.hpp
    Tm30.cpp Tm30.hpp
    Tm30Report.cpp Tm30Report.hpp
    Metrics.cpp Metrics.hpp
    Tm30Data.cpp Tm30Data.hpp
    BlueLightHazardData.cpp BlueLightHazardData.hpp
    LuminousEfficiencyData.cpp LuminousEfficiencyData.hpp
    ErythemalActionData.cpp ErythemalActionData.hpp
    VitaminDActionData.cpp VitaminDActionData.hpp
    CieXyz1931TwoDegData.cpp CieXyz1931TwoDegData.hpp
    CieXyz1964TenDegData.cpp CieXyz1964TenDegData.hpp
    CieDIlluminantData.cpp CieDIlluminantData.hpp
    ScotopicEfficiencyData.cpp ScotopicEfficiencyData.hpp
    MelanopicActionData.cpp MelanopicActionData.hpp
    Ohno2013.hpp Ohno2013.cpp
    Helpers.hpp Helpers.cpp
    CMF10deg.inc
)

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
target_include_directories(ColorCore PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_options(ColorCore PRIVATE -Wsign-compare)
target_link_libraries(ColorCore PUBLIC Threads::Threads)
set_target_properties(ColorCore PROPERTIES AUTOMOC OFF AUTORCC OFF XCODE_ATTRIBUTE_SKIP_INSTALL YES)

include(apple/SwiftUI.cmake)

if(BUILD_TESTS)
    enable_testing()

    find_package(Qt6 REQUIRED COMPONENTS Test)

    add_executable(AlgorithmTests
        tests/AlgorithmTests.hpp
        tests/AlgorithmTests.cpp
        tests/AlgorithmTests.qrc
    )
    target_precompile_headers(AlgorithmTests PRIVATE Headers.hpp)
    target_include_directories(AlgorithmTests PRIVATE ${CMAKE_SOURCE_DIR})
    target_link_libraries(AlgorithmTests PRIVATE ColorCore Qt6::Test)
    target_compile_definitions(AlgorithmTests
        PRIVATE
            ALGORITHM_TESTS
            QT_NO_CAST_FROM_ASCII
            QT_USE_QSTRINGBUILDER
    )
    target_compile_options(AlgorithmTests
        PRIVATE
        -Wsign-compare
    )
    add_test(NAME AlgorithmTests COMMAND $<TARGET_FILE:AlgorithmTests>)
endif()
