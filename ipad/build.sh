#!/bin/sh
set -eu
swiftui=OFF
variant=device
action=build
configuration=Debug
build_number=${Y2_BUILD_NUMBER:-1}
for arg do
    case "$arg" in
        --unsigned) variant=unsigned ;;
        --swiftui) swiftui=ON ;;
        --archive) action=archive; configuration=Release ;;
        *) echo "Usage: ipad/build.sh [--swiftui] [--unsigned] [--archive]" >&2; exit 2 ;;
    esac
done
if [ "$variant" = unsigned ]; then
    Y2_APP_ID=${Y2_APP_ID:-org.example.SpectrometerUI}
    Y2_TEAM=
    set -- CODE_SIGNING_ALLOWED=NO
else
    : "${Y2_APP_ID:?Set the app bundle identifier registered to your team}"
    : "${Y2_TEAM:?Set your Apple Developer team ID}"
    set -- -allowProvisioningUpdates "DEVELOPMENT_TEAM=$Y2_TEAM"
fi
src=$(cd "$(dirname "$0")/.." && pwd)
out="$src/build/ipad/$variant"
if [ "$swiftui" = ON ]; then
    out="$out-swiftui"
fi
if [ "$action" = archive ]; then
    out="$out-archive"
fi
mkdir -p "$out"
xcodebuild -project "$src/ipad/driver/Y2Driver.xcodeproj" -target Y2Driver \
    -configuration "$configuration" -sdk driverkit "$@" \
    "CONFIGURATION_BUILD_DIR=$out/driver" "SYMROOT=$out/driver-build" "OBJROOT=$out/driver-objects" \
    "Y2_APP_ID=$Y2_APP_ID" "CURRENT_PROJECT_VERSION=$build_number"
if [ -z "${QT_IOS:-}" ]; then
    qt_version=6.12.1
    qt_cache="$src/build/ipad/qt"
    cmake "-DQT_CACHE=$qt_cache" "-DQT_VERSION=$qt_version" \
        "-DQT_MANIFEST=$src/ipad/qt-$qt_version.sha256" -P "$src/cmake/DownloadQt.cmake"
    QT_IOS="$qt_cache/$qt_version/ios"
    QT_HOST_PATH="$qt_cache/$qt_version/macos"
fi
toolchain="$(cd "$QT_IOS" && pwd)/lib/cmake/Qt6/qt.toolchain.cmake"
fresh=
if [ -f "$out/app/CMakeCache.txt" ] && ! grep -Fqx "CMAKE_TOOLCHAIN_FILE:FILEPATH=$toolchain" "$out/app/CMakeCache.txt"; then
    fresh=--fresh
fi
cmake ${fresh:+"$fresh"} -S "$src" -B "$out/app" -G Xcode \
    "-DCMAKE_TOOLCHAIN_FILE:FILEPATH=$toolchain" ${QT_HOST_PATH:+"-DQT_HOST_PATH=$QT_HOST_PATH"} \
    -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    "-DBUILD_SWIFTUI=$swiftui" \
    "-DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM=$Y2_TEAM" \
    "-DY2_APP_ID=$Y2_APP_ID" "-DY2_BUILD_NUMBER=$build_number" "-DY2_DRIVER_BUNDLE=$out/driver/Y2Driver.dext"
if [ "$action" = archive ]; then
    archive="$out/SpectrometerUI.xcarchive"
    set -- "$@" -archivePath "$archive"
fi
xcodebuild -project "$out/app/SpectrometerUI.xcodeproj" -scheme SpectrometerUI \
    -configuration "$configuration" -destination 'generic/platform=iOS' "$@" "$action"
if [ "$action" = archive ]; then
    app_path=$(plutil -extract ApplicationProperties.ApplicationPath raw -o - "$archive/Info.plist")
    app="$archive/Products/$app_path"
    driver=$(find "$app" -type d -name Y2Driver.dext)
    if [ -z "$driver" ] || [ ! -x "$driver/Y2Driver" ]; then
        echo "Missing embedded Y2Driver in $app" >&2
        exit 1
    fi
    if [ "$variant" = device ]; then
        codesign --verify --deep --strict "$app"
    fi
    printf 'Created %s\n' "$archive"
fi
