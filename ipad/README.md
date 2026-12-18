# Crumpets on iPad

The iPad app is the Mac app’s SwiftUI interface, with the same live TM-30 report and light metrics, capture controls and measurement engine, for an M-series iPad running iPadOS 26 or later. It talks to the Y2 through an embedded USBDriverKit extension, `Y2Driver`, which moves bytes between the app and the Y2's CH340 USB-serial bridge. The app queries the instrument ID, wavelength range and exposure before starting a measurement.

## Build on a Mac

Install Xcode 27 or later. To compile the app and its driver without signing, run this from the repository root:

```sh
make ipad-unsigned
```

Running a build on the iPad needs a paid Apple Developer team and Developer Mode on the iPad. Register the app ID `dev.msrl.crumpets` with **Communicates with Drivers** and **System Extension**, and the driver ID `dev.msrl.crumpets.driver` with **DriverKit (development)** and **DriverKit USB Transport (development)**. An ID belongs to one team, so to sign with another team, replace `dev.msrl.crumpets` in both IDs in `project.yml` and run `make project`. Debug builds sign the driver with Apple’s wildcard USB vendor entitlement in `ipad/driver/DriverDebug.entitlements`. The driver matches vendor `0x1a86`, product `0x7523`, configuration 1, interface 0. Other CH340 devices share these identifiers, so connect only the Y2 while testing. The System Extension entitlement lets the app ask the system whether its driver is turned on in Settings; the app asks only on iPadOS 27 or later, since Apple calls the answer unreliable before then, and shows why below its advice when the query fails. [Apple’s DriverKit signing guide](https://developer.apple.com/forums/thread/809202) · [Workspace query reliability](https://developer.apple.com/forums/thread/843589) · [Communicates with Drivers](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.driverkit.communicates-with-drivers)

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

TestFlight needs Apple’s distribution grant for **DriverKit** and **DriverKit USB Transport** covering the vendor ID of the Y2’s CH340, `0x1a86` (6790). Once Apple grants them, enable both under **Additional Capabilities** on the driver’s App ID, `dev.msrl.crumpets.driver`; until then, the App Store profile that Xcode makes for the driver lacks them and the export fails. Release builds sign the driver with `ipad/driver/Driver.entitlements`, which must match the USB entitlement in that profile: the vendor ID alone. The driver’s hardware matching rules, which also name the CH340’s product ID (`0x7523`), are in `ipad/driver/Info.plist`. [Request DriverKit entitlements](https://developer.apple.com/system-extensions/)

With the grant in place and an App Store Connect app record for `dev.msrl.crumpets`, upload from a clean checkout of `main`:

```sh
make ios-upload
```

This archives the iPad app and uploads it through the App Store Connect account signed in to Xcode. `make ios-archive` archives without uploading. The marketing version is `0.YYYYMMDD.N`, which `tools/gitcalver.sh` derives from the commit, and the build number is always 1, so each upload needs its own commit; to upload again without a code change, make an empty commit with `git commit --allow-empty`. If the export reports a signing mismatch, `IDEDistribution.verbose.log` in the export's log folder names the entitlement that differs.

The app requires the `driverkit` device capability, so the App Store installs it only on iPads with an M1 or later chip. iPad apps are also offered on Apple silicon Macs and Apple Vision Pro, where the driver cannot run, unless their availability is turned off. In App Store Connect, under the app's **Pricing and Availability**, turn off **Make this app available** for Apple silicon Macs and **Make this app available on Apple Vision Pro**. If the app runs on a Mac anyway, or on Apple Vision Pro with visionOS 26.1 or later, it says so instead of looking for the Y2. [Mac availability](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-of-iphone-and-ipad-apps-on-macs-with-apple-silicon) · [Apple Vision Pro availability](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/manage-availability-of-iphone-and-ipad-apps-on-apple-vision-pro) · [Required device capabilities](https://developer.apple.com/documentation/bundleresources/information-property-list/uirequireddevicecapabilities)

After App Store Connect processes the build, add it to an internal TestFlight group and install it from TestFlight on an M-series iPad with Developer Mode off. [Internal TestFlight testing](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers)

`tools/gitcalver.sh` is a byte-identical copy of the `gitcalver.sh` asset of a [gitcalver release](https://github.com/gitcalver/sh/releases). To update it, replace it with a newer release's asset and record the release and its SHA-256 in the commit message.

## Read and save a measurement

Connect the Y2 directly by USB, and turn on its driver, **Y2 Spectrometer**, in Settings → Apps → Crumpets. A driver turned on while the Y2 is connected may not take the Y2 until it is unplugged and plugged in again. While no Y2 is found, iPadOS 27 and later tell the app whether the driver is on, and the app says which of the two steps is missing. While it looks for the Y2 and iPadOS has not said that the driver is on, the app also shows **Open Settings**, which opens Settings → Apps → Crumpets. The app starts reading as soon as it finds the Y2, switches the Y2 to automatic exposure, and updates the Color Rendition and Metrics tabs with each reading. While it connects to the Y2 and while readings arrive, the app keeps the screen from locking, because a locked screen stops the Y2; while paused or waiting for a Y2, the screen locks as usual. Tap a chart or the color vector graphic to see exact values, or drag across it to move through them; tap the same place again to hide them. **Pause** and **Save Capture…** are in the toolbar, with the two tabs; in a narrow window the tabs are below it. **Pause** stops acquisition and keeps the last reading on screen; **Resume** continues. If the Y2 stops with an error, the app waits until you tap **Resume** or connect the Y2 again. Tap **Save Capture…** and choose a folder in Files. The app writes the selected reading and its report under `Captures/` in that folder.

## Verification on a Mac

The [tests](../README.md#tests) run on a Mac. `Y2Tests` exercise the protocol engine through a pseudo-terminal that plays a fake Y2, and verify the complete exported measurement. The driver, USB matching, acquisition and Files transfer need an iPad and a Y2.
