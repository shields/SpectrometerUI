Crumpets
========

Crumpets is a native SwiftUI app for macOS and iPad that reads the Torch Bearer Y2 spectrometer over USB. It shows a live ANSI/IES TM-30 color rendition report and live light metrics, and saves full-resolution captures with the same report. A C++23 engine computes TM-30, CRI and the other metrics.

This fork carries only the native app. The upstream project's Qt/QML desktop and Android app is not included.

## Native macOS app

On a Mac with Xcode 27, run these commands from the checkout. The build signs the app to run locally, so it needs no Apple Developer team.

```sh
make mac
open build/DerivedData/Build/Products/Release/Crumpets.app
```

Connect the Y2 to the Mac by USB. The app starts reading as soon as it finds the Y2, and switches the Y2 to automatic exposure. If several CH340 serial ports are present, choose the Y2’s port from the menu; to find it, compare the list before and after plugging it in. Each new reading updates two tabs. **Color Rendition** is the full TM-30 report: Rf, Rg, CCT, Duv, the color vector graphic, local fidelity, chroma shift and hue shift for the 16 hue bins, fidelity for each of the 99 color evaluation samples, the test and reference spectra at equal luminance, and CIE 13.3 Ra with the special indices R1–R14. **Metrics** shows illuminance, CCT, Duv, melanopic EDI and DER, total irradiance, peak and dominant wavelength, chromaticity, S/P ratio, PPFD and PAR, above the measured spectral irradiance. Melanopic EDI and DER follow CIE S 026, relative to CIE D65; WELL v2's equivalent melanopic lux (EML) and M/P ratio are about 1.104 times these values, so compare a target only with values computed the same way. Both tabs show values only when the Y2 confirms a normal exposure; Color Rendition also needs a spectrum that covers 380–780 nm and a CCT from 1667 K to 25000 K. Otherwise a tab states the reason instead of showing values. Hover over a chart or the color vector graphic to see exact values. **Pause** stops acquisition and keeps the last reading on screen; **Resume** continues. If the Y2 stops with an error, the app waits until you choose **Resume** or the serial ports change.

Choose **Save capture…** to freeze the displayed reading for export while live acquisition continues. Pick a destination folder. Inside `Captures/`, each measurement has its own folder with the full `spectrum.csv`, original `device-frame.bin`, exposure, timestamp and the main TM-30, CRI and light metric values in `measurement.json`, and `report.html`, a self-contained copy of both tabs. **Show in Finder** selects the saved folder so you can share the whole capture.

## Requirements

- Xcode 27 or later
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), to regenerate `Crumpets.xcodeproj` after changing `project.yml`
- [uv](https://docs.astral.sh/uv/), for the tests

## Tests

The tests use Swift Testing and live in the Swift package `CrumpetsKit`:

```sh
make test
```

`ColorCoreTests` compare TM-30, CRI and the light metrics against the Python `colour-science` package, which each test fetches by running `uv run --no-project --with colour-science --with scipy python3`, so `uv` must be on `PATH` and able to reach PyPI. `Y2Tests` drive the Y2 protocol engine through a pseudo-terminal that plays a fake Y2, and check the analysis and the exported capture.

`make check` runs the tests and then `make build`, which builds the macOS app and the unsigned iPad app.

## Supported Devices
- Currently the only supported spectrometer is the Torchbearer device identified as "Y21B7W10034CCPD".

## Acknowledgements
- Special thanks to the [Torch-Bearer-Tools](https://github.com/ZoidTechnology/Torch-Bearer-Tools) project for reverse-engineering work on the communication protocol used by the Torchbearer device.

## Platform Status
The app runs on macOS 15 or later and on iPads with an M-series chip running iPadOS 26 or later. The [iPad guide](ipad/README.md) covers its USB driver, signing and TestFlight.

## License
Crumpets is licensed under the BSD 3-Clause License; see [LICENSE](LICENSE). It is a fork of [SpectrometerUI](https://github.com/zaps166/SpectrometerUI) by Błażej Szczygieł. Source files with an `SPDX-FileCopyrightText` line name their copyright holders there. `tools/gitcalver.sh` is vendored from gitcalver under the MIT License, as its header states. The spectral tables taken from CIE datasets are © CIE and licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); [NOTICE](NOTICE) lists the datasets. The apps show the license and the notices in the Mac app's About window and, on the iPad, in Settings → Apps → Crumpets → Acknowledgements.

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
