# Torch Bearer Y2 on iPad

This is an experimental direct-USB port of SpectrometerUI for an M-series iPad. The Qt app talks to an embedded USBDriverKit extension. The extension opens the CH340 USB interface at 115200 baud, 8N1. The app queries the instrument ID, wavelength range and exposure before starting a measurement. The physical USB path still needs testing on an iPad.

The optional SwiftUI app shares the Mac app’s chart, capture controls, and measurement engine. Build it on your Mac with `ipad/build.sh --swiftui --unsigned`. This produces the unsigned app under `build/ipad/unsigned-swiftui/`. The signed development variant uses `ipad/build.sh --swiftui` and `build/ipad/device-swiftui/`. Running a development build on the iPad requires Developer Mode. TestFlight distribution requires the team’s approved DriverKit USB distribution entitlement and distribution profiles. [Apple’s DriverKit signing guide](https://developer.apple.com/forums/thread/809202)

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

## Read and save a measurement

1. On the iPad, enable Y2Driver under **Settings → General → Drivers**. Disconnect the Mac and plug the spectrometer into the iPad with a USB data cable.
2. In SpectrometerUI choose **Open → Spectrometer device**, accept the range, then select **Single**. Check that the device ID begins with `Y2` and the plot responds to a change in illumination under **Continuous**.
3. Choose **Save → Save capture and TM-30 report**. In Files open **On My iPad → SpectrometerUI → Captures** and find the folder named by the save confirmation. Long-press the folder and choose **Compress** to send the whole measurement by AirDrop or save it to iCloud Drive.
4. For a unit reporting 340–1000 nm, check that `spectrum.csv` has 661 data rows and includes both endpoints. This remains true when the live display shows a narrower band. `measurement.json` records the UTC capture time, exposure and wavelength range. `device-frame.bin` preserves the complete USB-serial protocol response for that spectrum, including its checksum.
5. Open `report.html` in a browser to see the full spectrum, Rf, Rg, CCT, Duv, the color vector graphic and fidelity for 16 hue bins. It uses SpectrometerUI’s TM-30-18 calculation with the full measured visible range. The report is self-contained and can be shared by itself.

## Linux verification

Configure with `-DBUILD_TESTS=ON`, build, and run CTest. `CaptureReplay` exercises the production serial worker through a pseudo-terminal. It splits and combines protocol frames, selects a narrower display range, and verifies the complete exported measurement. The algorithm suite compares TM-30 values against Python Colour. The Xcode build, signing, driver toggle, USB matching, acquisition and Files transfer require Apple hardware.
