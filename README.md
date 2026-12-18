Crumpets
========

Crumpets is a native SwiftUI app for macOS and iPad that reads the Torch Bearer Y2 spectrometer over USB. With each reading it shows a live ANSI/IES TM-30-24 color rendition report and a set of light metrics, and it saves full-resolution captures with the same report.

The Y2 measures spectral irradiance from 340 to 1000 nm in 1 nm steps. A C++23 engine, `ColorCore`, computes the color science from that spectrum. The Swift package `CrumpetsKit` holds it, along with the Y2 protocol engine, the USB-serial and DriverKit transports and the capture export.

Crumpets is a fork of [SpectrometerUI](https://github.com/zaps166/SpectrometerUI) by Błażej Szczygieł. It carries only the native app, not upstream's Qt/QML desktop and Android app.

## What it shows

The app starts reading as soon as it finds the Y2 and switches the Y2 to automatic exposure. Each reading updates two tabs. A tab shows values only when the Y2 reports a normal exposure; otherwise it states the reason.

**Color Rendition** follows the report layout of ANSI/IES TM-30-24:

- Rf, Rg, CCT and Duv, and Rf,h1 and Rcs,h1 for the red hue bin.
- The design intent levels of TM-30 Annex E, such as `P2 V- F1`, for Preference, Vividness and Fidelity. The levels assume a space with objects of many hues at about 200–700 lx, and the app says so when a reading is outside that range.
- The color vector graphic, and local color fidelity, chroma shift and hue shift for the 16 hue-angle bins.
- Fidelity for each of the 99 color evaluation samples.
- The test and reference spectra at equal luminance, or the whole measured spectrum.
- CIE 13.3-1995 (CRI) Ra and the special indices R1–R14.

Color Rendition needs a spectrum that covers 380–780 nm and a CCT from 1150 K to 25000 K.

**Metrics** groups the other quantities, above the measured spectral irradiance:

- **Light level:** illuminance, and irradiance over the measured range.
- **Color:** CCT with Duv, CIE 1931 x, y and CIE 1976 u′, v′, and peak and dominant wavelength.
- **Non-visual (CIE S 026):** the α-opic equivalent daylight (D65) illuminances. Melanopic EDI with DER, the S-, M- and L-cone EDIs, and rhodopic EDI with the S/P ratio. WELL v2's equivalent melanopic lux (EML) is about 1.104 times melanopic EDI. These are values at the sensor, not at the eye, so the app shows no health thresholds.
- **Plants:** PPFD with PAR over 400–700 nm, and photon flux in the blue, green, red and far-red bands of ANSI/ASABE S640 (400–500, 500–600, 600–700 and 700–800 nm).

A value shows a dash (—) when the spectrum does not cover the range it is defined over: 380–780 nm for illuminance, the non-visual values and every color value except peak wavelength, and its own band for each plant value. The Y2 measures 340–1000 nm, so this applies only to a device that reports a narrower range.

On the Mac, hover over a chart or the color vector graphic to see exact values; on the iPad, tap it, or drag across it. The toolbar has the two tabs and two buttons. **Pause** stops acquisition and keeps the last reading on screen, and **Resume** continues. **Save Capture…** saves the displayed reading. If the Y2 stops with an error, the app waits until you choose **Resume** or the Y2 is connected again.

The menu bar has the toolbar's commands, with keyboard shortcuts: **Save Capture…** (⌘S) in the File menu, **Pause** and **Resume** (⌘R) in the Spectrometer menu, and the two tabs (⌘1 and ⌘2) and the spectrum range in the View menu.

To take values to another app, use the Edit menu. **Copy Reading** (⇧⌘C) copies the values of both tabs, one name and value to a line, and **Copy Spectrum** (⌥⌘C) copies the measured spectrum as a table of wavelength and spectral irradiance. Both paste into the cells of a spreadsheet. To copy one value, right-click it on the Mac, or touch and hold it on the iPad.

### Captures

**Save Capture…** freezes the displayed reading for export while acquisition continues. In the folder you choose, each capture gets its own folder under `Captures/` with:

- `spectrum.spdx`: the full spectrum as spectral irradiance in W/(m²·nm), in the ANSI/IES TM-27-20 SPDX format, which the [IES Spectral Calculator](https://ies.org/standards/standards-toolbox/tm-30-spectral-calculator/) imports.
- `device-frame.bin`: the frame exactly as the Y2 sent it.
- `measurement.json`: the exposure, the timestamp and the computed values, including the TM-30 values per hue bin and per sample and the design intent levels.
- `report.html`: a self-contained copy of both tabs.

The app shows the name of the saved folder. On the Mac, **Show in Finder** selects it. If a capture cannot be saved, an alert gives the reason.

## Use it

**Mac:** macOS 15 or later. Connect the Y2 by USB. If several CH340 serial ports are present, choose the Y2's port from the pop-up menu in the window or from Spectrometer → Serial Port; to find it, compare the list before and after plugging it in. The Mac app remembers the port, the tab and the spectrum range for the next time it opens.

**iPad:** an iPad with an M-series chip and iPadOS 26 or later. The app reaches the Y2 through its own USBDriverKit driver, which you turn on in Settings → Apps → Crumpets. The [iPad guide](ipad/README.md) covers the driver, signing and TestFlight.

Crumpets has been developed and tested with the Y2 that identifies itself as `Y21B7W10034CCPD`. It refuses a device whose ID does not start with `Y2`.

## Build

You need Xcode 27 or later. Run these from the checkout:

| Command | What it does |
|---|---|
| `make mac` | Builds the Mac app, signed to run locally, at `build/DerivedData/Build/Products/Release/Crumpets.app`. |
| `make ipad-unsigned` | Builds the iPad app and its driver without signing. |
| `make build` | Runs both of the above. |
| `make run` | Runs `make mac`, then opens the Mac app. If the app is already open, it stops with an error before building, because opening the app again would bring the running copy forward and not start the new build. |
| `make ipad`, `make ipad-install DEVICE=…` | Build with development signing, and install on an iPad. These need a team ID; see the [iPad guide](ipad/README.md). |
| `make ios-archive`, `make ios-upload` | Archive, and upload to App Store Connect for TestFlight. |
| `make test` | Runs the tests. |
| `make check` | Runs the tests, then `make build`. |
| `make project` | Regenerates `Crumpets.xcodeproj` from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). |
| `make icon` | Renders the app icons from `icon/make_icon.py`. It needs [uv](https://docs.astral.sh/uv/), `rsvg-convert` and ImageMagick. |

## Tests

`make test` runs the Swift Testing suites in `CrumpetsKit`:

- `ColorCoreTests` compare TM-30, CRI and the light metrics with the Python [colour-science](https://www.colour-science.org) package. Each comparison runs `uv run --no-project --with colour-science --with scipy python3`, so `uv` must be on `PATH` and able to reach PyPI.
- `Y2Tests` drive the protocol engine against a fake Y2 on a pseudo-terminal, and check the analysis and the exported capture.

## Layout

- `Crumpets/`: the SwiftUI app, shared by macOS and iPad.
- `CrumpetsKit/Sources/ColorCore/`: the color science in C++23, with the spectral data tables.
- `CrumpetsKit/Sources/Y2/`: the Y2 protocol engine, the transports, the session, the analysis bridge to `ColorCore` and the capture export. `API.md` there describes its threading.
- `ipad/`: the iPad app's resources and its USBDriverKit driver, `Y2Driver`.
- `docs/y2-wire-clean-room.md`: the clean-room record of the Y2 wire format.
- `project.yml`: the XcodeGen spec for `Crumpets.xcodeproj`, which is committed.

## Acknowledgements

Upstream SpectrometerUI's support for the Y2 built on the [Torch-Bearer-Tools](https://github.com/ZoidTechnology/Torch-Bearer-Tools) project's reverse engineering of the Y2's protocol. Crumpets' Y2 wire codec is a clean-room implementation, recorded in [docs/y2-wire-clean-room.md](docs/y2-wire-clean-room.md).

## License

Crumpets is licensed under the BSD 3-Clause License; see [LICENSE](LICENSE). Source files with an `SPDX-FileCopyrightText` line name their copyright holders there. `tools/gitcalver.sh` is vendored from gitcalver under the MIT License, as its header states. The spectral tables taken from CIE datasets are © CIE and licensed under [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); [NOTICE](NOTICE) lists the datasets. The apps show the license and the notices in the Mac app's About window and, on the iPad, in Settings → Apps → Crumpets → Acknowledgements.
