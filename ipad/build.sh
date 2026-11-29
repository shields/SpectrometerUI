#!/bin/sh
set -eu
: "${QT_IOS:?Set the path to your Qt for iOS installation}"
case "${1:-}" in
    --unsigned)
        Y2_APP_ID=${Y2_APP_ID:-org.example.SpectrometerUI}
        Y2_TEAM=
        variant=unsigned
        set -- CODE_SIGNING_ALLOWED=NO
        ;;
    '')
        : "${Y2_APP_ID:?Set the app bundle identifier registered to your team}"
        : "${Y2_TEAM:?Set your Apple Developer team ID}"
        variant=device
        set -- -allowProvisioningUpdates "DEVELOPMENT_TEAM=$Y2_TEAM"
        ;;
    *) echo "Usage: ipad/build.sh [--unsigned]" >&2; exit 2 ;;
esac
src=$(cd "$(dirname "$0")/.." && pwd)
out="$src/build/ipad/$variant"
mkdir -p "$out"
xcodebuild -project "$src/ipad/driver/Y2Driver.xcodeproj" -target Y2Driver \
    -configuration Debug -sdk driverkit "$@" \
    "CONFIGURATION_BUILD_DIR=$out/driver" "SYMROOT=$out/driver-build" "OBJROOT=$out/driver-objects" \
    "Y2_APP_ID=$Y2_APP_ID"
"$QT_IOS/bin/qt-cmake" -S "$src" -B "$out/app" -G Xcode \
    -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    "-DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM=$Y2_TEAM" \
    "-DY2_APP_ID=$Y2_APP_ID" "-DY2_DRIVER_BUNDLE=$out/driver/Y2Driver.dext"
xcodebuild -project "$out/app/SpectrometerUI.xcodeproj" -scheme SpectrometerUI \
    -configuration Debug -destination 'generic/platform=iOS' "$@" build
