# Agent instructions

## Architecture
- A native SwiftUI app for macOS and iPad (`apple/`), with a USBDriverKit extension for the iPad (`ipad/driver/`).
- The measurement engine is C++23 in the repository root, in two static libraries. `ColorCore` (`CMakeLists.txt`) is the color science: TM-30, CRI, CCT, the light metrics and the spectral data tables. It is plain C++ and neither includes nor links Qt. `Y2Core` (`apple/SwiftUI.cmake`) is the Y2 protocol, the capture export and the session; it links `ColorCore` and uses Qt 6 Core, and Qt SerialPort on macOS. The Swift code reaches the engine through the C API in `apple/Y2Session.h`.
- CMake (3.31 or later) generates the Xcode projects.

## Build
- macOS app: `macos/build.sh`, which downloads the pinned Qt kit into `build/macos/qt/`.
- iPad app: `ipad/build.sh --unsigned`, or signed with `Y2_TEAM` and `Y2_APP_ID` set. See `ipad/README.md`.

## Code conventions
- **Strings:** `QT_NO_CAST_FROM_ASCII` is enforced in `Y2Core`. Wrap C strings passed to Qt APIs with `u"text"_s` or `QString::fromUtf8`.
- **Concatenation:** `QT_USE_QSTRINGBUILDER` is enabled in `Y2Core`, so use `+`, never `%`. Never assign a QStringBuilder expression to `auto`; assign it to `QString`.
- **`Core.hpp`** includes the common std headers, declares `using namespace std;` and defines the shared types for every engine file. `ColorCore` files include it and no Qt header.
- **`Headers.hpp`** includes `Core.hpp` and the common Qt headers and declares `using namespace Qt::StringLiterals;` for `Y2Core` files.
- **Warnings:** `-Wsign-compare` is enabled; match signed and unsigned types in comparisons.
- **Swift:** Swift 6 with strict concurrency.

## Tests
Tests live in `tests/` and build with `-DBUILD_TESTS=ON`. Configure against the macOS Qt kit, build, and run CTest under `uv`, which provides `colour-science` and `scipy` for `AlgorithmTests`:

```sh
cmake -B build/ai-swift -S . -G Ninja -DCMAKE_BUILD_TYPE=Debug -DBUILD_TESTS=ON \
    -DCMAKE_PREFIX_PATH="$PWD/build/macos/qt/6.12.1/macos"
cmake --build build/ai-swift
uv run --no-project --with colour-science --with scipy ctest --test-dir build/ai-swift --output-on-failure
```

- `-DUSE_ASAN=ON` enables AddressSanitizer; run CTest with `-j1` for clearer reports.
- After changing Swift or C++ code, also build the macOS app and `ipad/build.sh --unsigned`.
