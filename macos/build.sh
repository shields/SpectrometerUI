#!/bin/sh
set -eu
src=$(cd "$(dirname "$0")/.." && pwd)
out="$src/build/macos"
version=6.12.1
qt="$out/qt/$version/macos"
cmake "-DQT_CACHE=$out/qt" "-DQT_VERSION=$version" \
    "-DQT_MANIFEST=$src/macos/qt-$version.sha256" -P "$src/cmake/DownloadQt.cmake"
cmake -S "$src" -B "$out/app" -G Xcode -DBUILD_SWIFTUI=ON \
    "-DCMAKE_PREFIX_PATH=$qt" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0
cmake --build "$out/app" --config Release --target SpectrometerUI
app="$out/app/Release/SpectrometerUI.app"
"$qt/bin/macdeployqt" "$app" "-libpath=$qt/lib" -no-plugins -always-overwrite -codesign=-
codesign --verify --deep --strict "$app"
printf 'Built %s\n' "$app"
