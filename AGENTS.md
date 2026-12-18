# Agent instructions

## Architecture
- Crumpets is a native SwiftUI app for macOS and iPad. The app's Swift code is in `Crumpets/`, shared by both platforms. The iPad app embeds a USBDriverKit extension, `Y2Driver` (`ipad/driver/`).
- `CrumpetsKit` is a Swift package with two library targets:
  - `ColorCore`: the color science (TM-30, CRI, CCT, the light metrics and the spectral data tables) in plain C++23.
  - `Y2`: the Y2 protocol engine, the serial and DriverKit transports, the session, the analysis bridge to `ColorCore` and the capture export, in Swift. `Sources/Y2/API.md` describes its threading. `Sources/CY2IOKit` is a C target for the IOKit calls, since the iOS SDK's IOKit has no Swift module. Its one Objective-C file, `DriverSetting.m`, asks iPadOS whether the driver is turned on, in Objective-C because the query can throw an Objective-C exception, which Swift cannot catch.
- `Wire.checksum`, `Wire.buildMessage` and `Wire.decodeSpectrum` in `CrumpetsKit/Sources/Y2/Protocol/Wire.swift`, `response`, `measurementKeys` and `measurement` in `CrumpetsKit/Tests/Y2Tests/ProtocolSupport.swift`, and `CaptureSupport.frame` in `CrumpetsKit/Tests/Y2Tests/CaptureSupport.swift` are a clean-room implementation, recorded in `docs/y2-wire-clean-room.md`, because the code they replaced followed Torch-Bearer-Tools, which is licensed under GPL-3.0. When changing them, work from that record and the device's behavior, never from Torch-Bearer-Tools, upstream's `TorchBearerWorker.cpp` or commits before the one that added the record.
- XcodeGen generates `Crumpets.xcodeproj` from `project.yml`. Both are committed; after changing `project.yml`, run `make project` and commit the result.

## Build
- `make mac` builds the macOS app, signed to run locally. `make run` builds it and opens it, and fails if the app is already open.
- `make ipad-unsigned` builds the iPad app and driver without signing.
- `make ipad` signs a development build. It needs `DEVELOPMENT_TEAM` in the gitignored `Config/Signing.local.xcconfig`. See `ipad/README.md`.
- `make ios-archive` and `make ios-upload` archive and upload the iPad app for TestFlight, with the marketing version `0.YYYYMMDD.N` from `tools/gitcalver.sh`. They need a clean tree on `main`. `tools/gitcalver.sh` is vendored unchanged from a gitcalver release; never edit it.
- The app icons are generated: `icon/make_icon.py` draws the light, dark and tinted iPad icons as SVG, and `make icon` renders them into `ipad/Assets.xcassets` and the Mac icon into `mac/Assets.xcassets`. The PNGs are committed, so a build needs neither the script nor the tools `make icon` uses (`uv`, `rsvg-convert` and ImageMagick). Change the icon in the script and rerun `make icon`, never by editing the PNGs.
- BSD-3-Clause requires a binary distribution to reproduce the license, and CC BY-SA 4.0 requires it to credit the CIE datasets, so each app target ends with a build phase that runs `tools/license-resources.sh` to write `LICENSE` and `NOTICE` into the bundle: `Credits.html` for the Mac app's About window, and `Settings.bundle/Acknowledgements.plist` for the iPad app's Settings page, which `ipad/Settings.bundle/Root.plist` links to. The build copies `Root.plist` alone from `ipad/Settings.bundle`, so another file added there needs its own entry in `project.yml`.
- The spectral tables in `ColorCore` that come from CIE datasets are licensed under CC BY-SA 4.0 as well as BSD-3-Clause, as their SPDX lines state. A table taken from another CIE dataset needs the same SPDX lines and an entry in `NOTICE` with the dataset's title, year and DOI. A CIE dataset file among the test resources, such as `CIE_illum_LEDs_1nm.csv`, has no place for SPDX lines and needs the `NOTICE` entry alone.
- The iPad app's `ipad/PrivacyInfo.xcprivacy` declares the required-reason APIs the app calls. After adding a call to one, such as `stat` or `UserDefaults`, check the Release binary with `nm -u` and update the manifest.

## Code conventions
- **`Core.hpp`** includes the common std headers, declares `using namespace std;` and defines the shared types for every `ColorCore` file.
- **Warnings:** `ColorCore` builds with `-Wsign-compare`; match signed and unsigned types in comparisons. The app targets treat warnings as errors.
- **Swift:** Swift 6 with strict concurrency. Every target that imports `Y2` needs C++ interoperability and parses `ColorCore`'s headers as C++23; `project.yml` sets both for the app.
- **Spelling:** American spelling in code, identifiers, UI text, comments and docs (color, center, normalized, labeled). Proper names keep their own spelling, such as the titles and URLs of CIE datasets and the `colour-science` package.

## Tests
- All tests use Swift Testing and run with `make test`, which runs `swift test` in `CrumpetsKit`.
- `ColorCoreTests` call the C++ core through Swift's C++ interoperability. Each colour-science comparison runs `uv run --no-project --with colour-science --with scipy python3`, so `uv` must be on `PATH`; a test fails if it cannot run.
- `Y2Tests` drive the protocol engine against a fake Y2 on a pseudo-terminal, and check the analysis and the capture files. Every Y2 suite is nested in the serialized `SerializedTests` suite, because the protocol tests' timing assumes no other test runs beside them.
- After changing Swift or C++ code, also run `make build`, which builds the macOS app and the unsigned iPad app.
