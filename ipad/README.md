# Crumpets on iPad

The iPad app is the Mac app’s SwiftUI interface, with the same live TM-30 report and light metrics, capture controls and measurement engine, for an M-series iPad. It talks to the Y2 through an embedded USBDriverKit extension, `Y2Driver`, which moves bytes between the app and the Y2's CH340 USB-serial bridge. The app queries the instrument ID, wavelength range and exposure before starting a measurement.

## Build on a Mac

Install Xcode 27 or later. To compile the app and its driver without signing, run this from the repository root:

```sh
make ipad-unsigned
```

Running a build on the iPad needs a paid Apple Developer team and Developer Mode on the iPad. Register the app ID `dev.msrl.crumpets` with **Communicates with Drivers**, and the driver ID `dev.msrl.crumpets.driver` with **DriverKit (development)** and **DriverKit USB Transport (development)**. An ID belongs to one team, so to sign with another team, replace `dev.msrl.crumpets` in both IDs in `project.yml` and run `make project`. Debug builds sign the driver with Apple’s wildcard USB vendor entitlement in `ipad/driver/DriverDebug.entitlements`. The driver matches vendor `0x1a86`, product `0x7523`, configuration 1, interface 0. Other CH340 devices share these identifiers, so connect only the Y2 while testing. [Apple’s DriverKit signing guide](https://developer.apple.com/forums/thread/809202) · [Communicates with Drivers](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.driverkit.communicates-with-drivers)

Put your team ID in `Config/Signing.local.xcconfig`, which git ignores:

```
DEVELOPMENT_TEAM = YOUR_TEAM_ID
```

Then build with development signing and install on the connected iPad, naming it as `xcrun devicectl list devices` shows it:

```sh
make ipad-install DEVICE=YOUR_IPAD
```

Xcode's automatic signing creates the development profiles. If the iPad is not yet registered with the team, build once from Xcode with the iPad selected, or run `xcodebuild` with `-allowProvisioningDeviceRegistration` and `-destination id=UDID`. A provisioning error naming a missing entitlement needs to be resolved against the corresponding app or driver profile. [DriverKit provisioning](https://developer.apple.com/documentation/driverkit/requesting-entitlements-for-driverkit-development)

## TestFlight with Developer Mode off

TestFlight needs Apple’s distribution grant for **DriverKit** and **DriverKit USB Transport** covering the Y2’s CH340 (`0x1a86:0x7523`). Release builds sign the driver with `ipad/driver/Driver.entitlements`, which must match the USB entitlement Apple grants the team. The driver’s hardware matching rules are in `ipad/driver/Info.plist`. [Request DriverKit entitlements](https://developer.apple.com/system-extensions/)

## Read and save a measurement

Connect the Y2 directly by USB, and turn on its driver in Settings → Apps → Crumpets. The app starts reading as soon as it finds the Y2, switches the Y2 to automatic exposure, and updates the Color Rendition and Metrics tabs with each reading. Tap a chart or the color vector graphic to see exact values; tap the same place again to hide them. **Pause** stops acquisition and keeps the last reading on screen; **Resume** continues. If the Y2 stops with an error, the app waits until you tap **Resume** or connect the Y2 again. Tap **Save capture…** and choose a folder in Files. The app writes the selected reading and its report under `Captures/` in that folder.

## Verification on a Mac

The [tests](../README.md#tests) run on a Mac. `Y2Tests` exercise the protocol engine through a pseudo-terminal that plays a fake Y2, and verify the complete exported measurement. The driver, USB matching, acquisition and Files transfer need an iPad and a Y2.
