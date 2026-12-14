# Agent instructions

## Architecture
- A native SwiftUI app for macOS and iPad (`apple/`), with a USBDriverKit extension for the iPad (`ipad/driver/`).
- The measurement engine is C++23 in the repository root. It is built as the static library `Y2Core` (`apple/SwiftUI.cmake`), which uses Qt 6 Core, and Qt SerialPort on macOS. The Swift code reaches it through the C API in `apple/Y2Session.h`.
- CMake (3.31 or later) generates the Xcode projects.

## Build
- macOS app: `macos/build.sh`, which downloads the pinned Qt kit into `build/macos/qt/`.
- iPad app: `ipad/build.sh --unsigned`, or signed with `Y2_TEAM` and `Y2_APP_ID` set. See `ipad/README.md`.

## Code conventions
- **Strings:** `QT_NO_CAST_FROM_ASCII` is enforced in the engine. Wrap C strings passed to Qt APIs with `u"text"_s` or `QString::fromUtf8`.
- **Concatenation:** `QT_USE_QSTRINGBUILDER` is enabled, so use `+`, never `%`. Never assign a QStringBuilder expression to `auto`; assign it to `QString`.
- **`Headers.hpp`** includes the common Qt and std headers and declares `using namespace Qt::StringLiterals;` and `using namespace std;` for every engine file.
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
