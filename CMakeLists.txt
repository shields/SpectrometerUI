cmake_minimum_required(VERSION 3.31)

project(SpectrometerUI VERSION 1.0.2 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 23)

set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

option(BUILD_TESTS "Build tests" OFF)
option(USE_ASAN "Use Address Sanitizer" OFF)

set(MEASUREMENT_FILES
    Headers.hpp
    BlackBody.hpp BlackBody.cpp
    Exposure.hpp
    SpdData.hpp
    Capture.hpp Capture.cpp
    SpectrometerWorker.hpp SpectrometerWorker.cpp
    TorchBearerWorker.hpp TorchBearerWorker.cpp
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

if(USE_ASAN)
    add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:-fsanitize=address;-fno-omit-frame-pointer>")
    add_link_options(-fsanitize=address)
endif()

include(apple/SwiftUI.cmake)

if(BUILD_TESTS)
    enable_testing()

    find_package(Qt6 REQUIRED COMPONENTS Test)

    add_executable(AlgorithmTests
        tests/AlgorithmTests.hpp
        tests/AlgorithmTests.cpp
        tests/AlgorithmTests.qrc
        Tm30.cpp
        Tm30Report.cpp
        Metrics.cpp
        Cri.cpp
        Tm30Data.cpp
        CriData.cpp
        BlackBody.cpp
        CieXyz1931TwoDegData.cpp
        CieXyz1964TenDegData.cpp
        CieDIlluminantData.cpp
        Ohno2013.cpp
        Helpers.cpp
    )
    target_precompile_headers(AlgorithmTests PRIVATE Headers.hpp)
    target_include_directories(AlgorithmTests PRIVATE ${CMAKE_SOURCE_DIR})
    target_link_libraries(AlgorithmTests PRIVATE Qt6::Test)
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
