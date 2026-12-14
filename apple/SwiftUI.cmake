find_package(Qt6 6.11 REQUIRED COMPONENTS Core)
add_library(Y2Core STATIC ${MEASUREMENT_FILES} apple/Y2Session.cpp)
target_include_directories(Y2Core PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}" PUBLIC apple)
target_compile_definitions(Y2Core PRIVATE Y2_NATIVE_UI QT_NO_CAST_FROM_ASCII QT_USE_QSTRINGBUILDER)
target_compile_options(Y2Core PRIVATE -Wsign-compare)
target_precompile_headers(Y2Core PRIVATE Headers.hpp)
target_link_libraries(Y2Core PRIVATE Qt6::Core)

if(IOS)
    target_sources(Y2Core PRIVATE ipad/Y2Device.cpp)
    set_target_properties(Y2Core PROPERTIES XCODE_ATTRIBUTE_SKIP_INSTALL YES)
    target_link_libraries(Y2Core PRIVATE "-framework IOKit")
else()
    find_package(Qt6 REQUIRED COMPONENTS SerialPort)
    target_compile_definitions(Y2Core PRIVATE USE_QT_SERIAL_PORT)
    target_link_libraries(Y2Core PRIVATE Qt6::SerialPort)
endif()

if(IOS OR CMAKE_GENERATOR STREQUAL "Xcode")
    enable_language(Swift)
    add_executable(SpectrometerUI MACOSX_BUNDLE apple/Instrument.swift apple/ReportGraphics.swift apple/ReportView.swift apple/SpectrometerApp.swift)
    target_link_libraries(SpectrometerUI PRIVATE Y2Core)
    set_target_properties(SpectrometerUI PROPERTIES
        AUTOMOC OFF AUTORCC OFF
        MACOSX_BUNDLE_GUI_IDENTIFIER "org.spectrometerui.SpectrometerUI"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "org.spectrometerui.SpectrometerUI"
        MACOSX_BUNDLE_BUNDLE_VERSION "1"
        MACOSX_BUNDLE_SHORT_VERSION_STRING "${PROJECT_VERSION}"
        XCODE_ATTRIBUTE_SWIFT_VERSION "6.0"
        XCODE_ATTRIBUTE_SWIFT_OBJC_BRIDGING_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/apple/Y2Session.h"
        XCODE_ATTRIBUTE_OTHER_SWIFT_FLAGS "$(inherited) -parse-as-library"
        XCODE_GENERATE_SCHEME TRUE
    )
    if(IOS)
        include(ipad/App.cmake)
    else()
        set_target_properties(SpectrometerUI PROPERTIES XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "-")
    endif()
endif()

if(BUILD_TESTS AND CMAKE_SYSTEM_NAME MATCHES "^(Linux|Darwin)$")
    enable_testing()
    find_package(Qt6 REQUIRED COMPONENTS Test)
    add_executable(CaptureReplay tests/CaptureReplay.cpp)
    target_include_directories(CaptureReplay PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_compile_definitions(CaptureReplay PRIVATE Y2_NATIVE_UI USE_QT_SERIAL_PORT QT_NO_CAST_FROM_ASCII QT_USE_QSTRINGBUILDER)
    target_compile_options(CaptureReplay PRIVATE -Wsign-compare)
    target_link_libraries(CaptureReplay PRIVATE Y2Core Qt6::Test Qt6::SerialPort)
    add_test(NAME CaptureReplay COMMAND CaptureReplay)
    set_tests_properties(CaptureReplay PROPERTIES TIMEOUT 90)
endif()
