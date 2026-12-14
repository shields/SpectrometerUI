# Torch Bearer Y2 on iPad

This is an experimental direct-USB port of SpectrometerUI for an M-series iPad. The Qt app talks to an embedded USBDriverKit extension. The extension opens the CH340 USB interface at 115200 baud, 8N1. The app queries the instrument ID, wavelength range and exposure before starting a measurement. The physical USB path still needs testing on an iPad.

The optional SwiftUI app shares the Mac app’s live TM-30 report and light metrics, capture controls, and measurement engine. Build it on your Mac with `ipad/build.sh --swiftui --unsigned`. This produces the unsigned app under `build/ipad/unsigned-swiftui/`. The signed development variant uses `ipad/build.sh --swiftui` and `build/ipad/device-swiftui/`. Running a development build on the iPad requires Developer Mode. TestFlight distribution requires the team’s approved DriverKit USB distribution entitlement and distribution profiles. [Apple’s DriverKit signing guide](https://developer.apple.com/forums/thread/809202)

## Build on a Mac

Install Xcode 27 or later and CMake 3.31 or later. The first build downloads about 1.1 GB of Qt 6.12.1 archives for the iPad and matching macOS build tools. The script verifies each archive against its pinned SHA-256 checksum. The installed kits occupy about 9 GB in `build/ipad/qt/6.12.1/` and are shared by signed and unsigned builds. The iPad needs a version of iPadOS supported by the kit. [Qt for iOS](https://doc.qt.io/qt-6/ios.html)

To compile the app and extension before setting up signing, run this from the repository root.

```sh
ipad/build.sh --unsigned
```

If you previously exported `QT_IOS`, run `unset QT_IOS` to use the pinned download. You can also set `QT_IOS` to an existing iOS device kit with Qt Quick Controls and Shader Tools. Set `QT_HOST_PATH` to its matching macOS kit if the iOS installation does not locate it automatically.

For installation, choose an app bundle ID registered to your team. Enable **Communicates with Drivers** for the app ID. The extension uses the app ID with `.driver` appended and needs **DriverKit (development)** and **DriverKit USB Transport (development)**. These development capabilities are available to paid Apple Developer teams. Debug signing uses Apple’s wildcard USB vendor entitlement. The driver matches vendor `0x1a86`, product `0x7523`, configuration 1, interface 0. Other CH340 devices share these identifiers, so connect only the intended Y2 during the test. [Apple’s DriverKit signing guide](https://developer.apple.com/forums/thread/809202) · [Communicates with Drivers](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.driverkit.communicates-with-drivers)

```sh
export Y2_TEAM='YOUR_TEAM_ID'
export Y2_APP_ID='YOUR_REGISTERED_BUNDLE_ID'
ipad/build.sh
open build/ipad/device/app/SpectrometerUI.xcodeproj
```

Choose the SpectrometerUI scheme and your connected iPad, then run it. Enable Developer Mode on the iPad if prompted. The build script uses Xcode automatic signing with your selected team. A provisioning error naming a missing entitlement needs to be resolved against the corresponding app or driver profile. [DriverKit provisioning](https://developer.apple.com/documentation/driverkit/requesting-entitlements-for-driverkit-development)

## TestFlight with Developer Mode off

For the SwiftUI app, register the app bundle ID and its `.driver` extension ID with your team. The app needs **Communicates with Drivers** and the extension needs Apple’s distribution grant for **DriverKit** and **DriverKit USB Transport** covering the Y2’s CH340 (`0x1a86:0x7523`). Check `ipad/driver/Driver.entitlements` against the USB entitlement Apple grants your team. The driver’s hardware matching rules are in `ipad/driver/Info.plist`. [Request DriverKit entitlements](https://developer.apple.com/system-extensions/) · [Apple’s Xcode 27 signing instructions](https://developer.apple.com/forums/thread/809202)

Create an iOS app record in App Store Connect using the app bundle ID. On your Mac, set `Y2_TEAM` and `Y2_APP_ID` as above. Choose a new build number for each upload, then create the signed Release archive.

```sh
export Y2_BUILD_NUMBER=1
ipad/build.sh --swiftui --archive
open build/ipad/device-swiftui-archive/SpectrometerUI.xcarchive
```

The script builds the Release driver and checks for it inside the archived app. In Xcode Organizer, validate the archive and choose **Distribute App → TestFlight Internal Only** to upload. After processing, add the build and your account to an internal TestFlight group. Install it from TestFlight on your M-series iPad with Developer Mode off. [Internal TestFlight testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers) · [Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

While awaiting the grant, `ipad/build.sh --swiftui --archive --unsigned` checks Release packaging locally and writes a separate archive under `build/ipad/unsigned-swiftui-archive/`. TestFlight requires a signed upload.

## Read and save a measurement

In the SwiftUI app, enable **Y2Driver** in iPad Settings under **Drivers**, and connect the Y2 directly by USB. The app starts reading when it opens, switches the Y2 to automatic exposure, and updates the Color Rendition and Metrics tabs with each reading. Tap a chart or the color vector graphic to see exact values; tap the same place again to hide them. **Pause** stops acquisition and keeps the last reading on screen; **Resume** continues. If the Y2 was not connected when the app opened, or it stops with an error, tap **Resume** once it is connected. Tap **Save capture…** and choose a folder in Files. The app writes the selected reading and its report under `Captures/` in that folder.

### Qt app

1. On the iPad, enable Y2Driver under **Settings → General → Drivers**. Disconnect the Mac and plug the spectrometer into the iPad with a USB data cable.
2. In SpectrometerUI choose **Open → Spectrometer device**, accept the range, then select **Single**. Check that the device ID begins with `Y2` and the plot responds to a change in illumination under **Continuous**.
3. Choose **Save → Save capture and TM-30 report**. In Files open **On My iPad → SpectrometerUI → Captures** and find the folder named by the save confirmation. Long-press the folder and choose **Compress** to send the whole measurement by AirDrop or save it to iCloud Drive.
4. For a unit reporting 340–1000 nm, check that `spectrum.csv` has 661 data rows and includes both endpoints. This remains true when the live display shows a narrower band. `measurement.json` records the UTC capture time, exposure and wavelength range. `device-frame.bin` preserves the complete USB-serial protocol response for that spectrum, including its checksum.
5. Open `report.html` in a browser to see the full TM-30 report: Rf, Rg, CCT, Duv, the color vector graphic, local fidelity, chroma shift and hue shift for the 16 hue bins, fidelity for the 99 color evaluation samples, the test and reference spectra, and CRI R1–R14. Below it are the light metrics and the full measured spectrum. The light metrics cover the wavelength range accepted in step 2, which the report states. It uses SpectrometerUI’s TM-30-18 calculation over 380–780 nm. The report is self-contained and can be shared by itself.

## Linux and macOS verification

Configure with `-DBUILD_TESTS=ON`, build, and run CTest. `CaptureReplay` exercises the production serial worker through a pseudo-terminal. It splits and combines protocol frames, selects a narrower display range, and verifies the complete exported measurement. The algorithm suite compares TM-30 values against Python Colour, so `python3` must find the `colour-science` and `scipy` packages, for example by running `uv run --no-project --with colour-science --with scipy ctest --test-dir build/ai --output-on-failure`. The Xcode build, signing, driver toggle, USB matching, acquisition and Files transfer require Apple hardware.
