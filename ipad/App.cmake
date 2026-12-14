if(NOT CMAKE_GENERATOR STREQUAL "Xcode" OR NOT Y2_APP_ID OR NOT Y2_DRIVER_BUNDLE)
    message(FATAL_ERROR "Configure the device build with ipad/build.sh")
endif()
set(Y2_BUILD_NUMBER "1" CACHE STRING "iPad app build number")
set(assets "${CMAKE_CURRENT_LIST_DIR}/Assets.xcassets")
set_source_files_properties("${assets}" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
target_sources(SpectrometerUI PRIVATE "${assets}")
# Without this, Qt6::EntryPointPrivate starts a second UIApplication ahead of
# SwiftUI's App.main and UIKit aborts at launch.
set_target_properties(SpectrometerUI PROPERTIES
    QT_NO_ENTRYPOINT TRUE
    MACOSX_BUNDLE_GUI_IDENTIFIER "${Y2_APP_ID}"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_LIST_DIR}/Info.plist"
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${Y2_APP_ID}"
    XCODE_ATTRIBUTE_CURRENT_PROJECT_VERSION "${Y2_BUILD_NUMBER}"
    XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME AppIcon
    XCODE_ATTRIBUTE_SKIP_INSTALL NO
    XCODE_ATTRIBUTE_INSTALL_PATH "/Applications"
    XCODE_ATTRIBUTE_CODE_SIGN_ENTITLEMENTS "${CMAKE_CURRENT_LIST_DIR}/App.entitlements"
    XCODE_GENERATE_SCHEME TRUE
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY 2
    XCODE_ATTRIBUTE_ENABLE_USER_SCRIPT_SANDBOXING NO
)
target_link_libraries(SpectrometerUI PRIVATE "-framework IOKit")
add_custom_command(TARGET SpectrometerUI POST_BUILD
    COMMAND /bin/sh "${CMAKE_CURRENT_LIST_DIR}/embed-driver.sh" "${Y2_DRIVER_BUNDLE}"
    VERBATIM
)
