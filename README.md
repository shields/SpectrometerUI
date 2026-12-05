Spectrometer UI
===============

A small desktop application (C++23 and QML) providing a user interface for spectrometer measurements. The project can communicate with devices either via Qt's QSerialPort or directly through libusb. It computes TM-30 and CRI colour rendering metrics, among others.

The native SwiftUI app for macOS displays a live Y2 spectrum and saves full-resolution captures with TM-30 reports. [Build and run on a Mac](#native-macos-app)

The [experimental iPad port](ipad/README.md) adds direct USB support for the Torch Bearer Y2 and a shareable capture with a TM-30 report.

![Screenshot](screenshots/screenshot.webp)

## Native macOS app

On a Mac with Xcode 27 and CMake 3.31 or newer, run these commands from the checkout. The script downloads and checks the pinned Qt 6.12.1 macOS libraries for the measurement engine, bundles them with the app, and signs it locally. An Apple Developer team is optional for this local Mac build.

```sh
./macos/build.sh
open build/macos/app/Release/SpectrometerUI.app
```

Connect the Y2 to the Mac by USB. Choose **Refresh**, select its USB serial port, and click **Start live**. If you’re unsure which port is the Y2, compare the list before and after plugging it in. **Stop** ends acquisition and keeps the last spectrum available.

Choose **Save capture…** to freeze the displayed reading for export while live acquisition continues. Pick a destination folder. Inside `Captures/`, each measurement has its own folder with the full `spectrum.csv`, original `device-frame.bin`, exposure and timestamp in `measurement.json`, and a self-contained TM-30-18 `report.html`. **Show in Finder** selects the saved folder so you can share the whole capture.

## Requirements

- C++23 compiler
- CMake >= 3.31
- Qt 6.11 (QuickControls2, ShaderTools)
- Ninja (recommended generator)
- pkg-config and libusb-1.0 development package (if you intend to build with libusb)

## Default Release Build (Linux)

These commands create a Release build in `build/release` (no tests):

- Using Qt QSerialPort (default):

```bash
  cmake -B build/release -S . -G Ninja -DCMAKE_BUILD_TYPE=Release
  cmake --build build/release
```

- Using libusb:

```bash
  cmake -B build/release -S . -G Ninja -DCMAKE_BUILD_TYPE=Release -DUSE_QT_SERIAL_PORT=OFF
  cmake --build build/release
```

## Notes
- By default the project builds with QSerialPort support (CMake option `USE_QT_SERIAL_PORT` is `ON`). If you choose libusb, ensure `libusb-1.0` development files are installed and available to CMake/pkg-config.
- Tests are not built by default. To build tests enable `-DBUILD_TESTS=ON` at configure time.
- AddressSanitizer can be enabled at configure time with `-DUSE_ASAN=ON` (useful for memory debugging).

## Supported Devices
- Currently the only supported spectrometer is the Torchbearer device identified as "Y21B7W10034CCPD".
- The application can also analyze spectral power distribution (SPD) data from CSV files without a connected spectrometer.

## Acknowledgements
- The UI design is inspired by the [Flameeye](https://www.torchbearer.tech/support/download.html) software.
- Special thanks to the [Torch-Bearer-Tools](https://github.com/ZoidTechnology/Torch-Bearer-Tools) project for reverse-engineering work on the communication protocol used by the Torchbearer device.

## Platform Status
The program is intended to run on Android, desktop Linux, Windows, macOS. The codebase has not been compiled or validated on Windows or macOS yet.

## AI Contributions
The following parts of the program were in large part written by AI and validated by comparing their outputs against the Python colour-science library:

- CH341 libusb UART driver
- Robertson (CCT)
- Ohno 2013 (CCT)
- Duv (including graph with shader)
- CRI (partially including bars graph)
- TM-30 (including bars graph)
- Dominant wavelength
- Tests
- Markdown files
