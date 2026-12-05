#!/bin/sh
set -eu
swiftui=OFF
variant=device
for arg do
    case "$arg" in
        --unsigned) variant=unsigned ;;
        --swiftui) swiftui=ON ;;
        *) echo "Usage: ipad/build.sh [--swiftui] [--unsigned]" >&2; exit 2 ;;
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
mkdir -p "$out"
xcodebuild -project "$src/ipad/driver/Y2Driver.xcodeproj" -target Y2Driver \
    -configuration Debug -sdk driverkit "$@" \
    "CONFIGURATION_BUILD_DIR=$out/driver" "SYMROOT=$out/driver-build" "OBJROOT=$out/driver-objects" \
    "Y2_APP_ID=$Y2_APP_ID"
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
    "-DY2_APP_ID=$Y2_APP_ID" "-DY2_DRIVER_BUNDLE=$out/driver/Y2Driver.dext"
xcodebuild -project "$out/app/SpectrometerUI.xcodeproj" -scheme SpectrometerUI \
    -configuration Debug -destination 'generic/platform=iOS' "$@" build
