Spectrometer UI
===============

A native SwiftUI app for macOS and iPad that reads the Torch Bearer Y2 spectrometer over USB. It shows a live ANSI/IES TM-30 color rendition report and live light metrics, and saves full-resolution captures with the same report. A C++23 engine computes TM-30, CRI and the other metrics.

This fork carries only the native app. The upstream project's Qt/QML desktop and Android app is not included.

## Native macOS app

On a Mac with Xcode 27 and CMake 3.31 or newer, run these commands from the checkout. The script downloads and checks the pinned Qt 6.12.1 macOS libraries for the measurement engine, bundles them with the app, and signs it locally. An Apple Developer team is optional for this local Mac build.

```sh
./macos/build.sh
open build/macos/app/Release/SpectrometerUI.app
```

Connect the Y2 to the Mac by USB. The app starts reading as soon as it finds the Y2, and switches the Y2 to automatic exposure. If several CH340 serial ports are present, choose the Y2’s port from the menu; to find it, compare the list before and after plugging it in. Each new reading updates two tabs. **Color Rendition** is the full TM-30 report: Rf, Rg, CCT, Duv, the color vector graphic, local fidelity, chroma shift and hue shift for the 16 hue bins, fidelity for each of the 99 color evaluation samples, the test and reference spectra at equal luminance, and CIE 13.3 Ra with the special indices R1–R14. **Metrics** shows illuminance, CCT, Duv, melanopic EDI and DER, total irradiance, peak and dominant wavelength, chromaticity, S/P ratio, blue-light hazard, PPFD and PAR, above the measured spectral irradiance. Both tabs show values only when the Y2 confirms a normal exposure; Color Rendition also needs a spectrum that covers 380–780 nm and a CCT from 1667 K to 25000 K. Otherwise a tab states the reason instead of showing values. Hover over a chart or the color vector graphic to see exact values. **Pause** stops acquisition and keeps the last reading on screen; **Resume** continues. If the Y2 stops with an error, the app waits until you choose **Resume** or the serial ports change.

Choose **Save capture…** to freeze the displayed reading for export while live acquisition continues. Pick a destination folder. Inside `Captures/`, each measurement has its own folder with the full `spectrum.csv`, original `device-frame.bin`, exposure, timestamp and the main TM-30, CRI and light metric values in `measurement.json`, and `report.html`, a self-contained copy of both tabs. **Show in Finder** selects the saved folder so you can share the whole capture.

## Requirements

- Xcode 27 or later
- CMake 3.31 or later
- Ninja, for the test build

`macos/build.sh` and `ipad/build.sh` download and verify the pinned Qt 6.12.1 kits that the engine still uses.

## Tests

The C++ colour-science core is in a Swift package, `CrumpetsKit`, whose `ColorCore` target is the C++ code and whose Swift Testing tests call it through Swift's C++ interoperability. They compare TM-30, CRI and the light metrics against the Python `colour-science` package, which each test fetches by running `uv run --no-project --with colour-science --with scipy python3`, so `uv` must be on `PATH` and able to reach PyPI:

```sh
cd CrumpetsKit
swift test
```

The remaining Qt code has one test, `CaptureReplay`. It drives the Y2 protocol worker and the native session through a pseudo-terminal that plays a fake Y2, and checks the exported capture. It needs the macOS Qt kit that `macos/build.sh` downloads. AddressSanitizer is available with `-DUSE_ASAN=ON`.

```sh
cmake -B build/ai-swift -S . -G Ninja -DCMAKE_BUILD_TYPE=Debug -DBUILD_TESTS=ON \
    -DCMAKE_PREFIX_PATH="$PWD/build/macos/qt/6.12.1/macos"
cmake --build build/ai-swift
ctest --test-dir build/ai-swift --output-on-failure
```

## Supported Devices
- Currently the only supported spectrometer is the Torchbearer device identified as "Y21B7W10034CCPD".

## Acknowledgements
- Special thanks to the [Torch-Bearer-Tools](https://github.com/ZoidTechnology/Torch-Bearer-Tools) project for reverse-engineering work on the communication protocol used by the Torchbearer device.

## Platform Status
The app runs on macOS and on iPads with an M-series chip. The [iPad guide](ipad/README.md) covers its USB driver, signing and TestFlight.

## AI Contributions
The following parts of the program were in large part written by AI and validated by comparing their outputs against the Python colour-science library:

- Robertson (CCT)
- Ohno 2013 (CCT)
- Duv
- CRI (partially)
- TM-30
- Dominant wavelength
- Tests
- Markdown files
