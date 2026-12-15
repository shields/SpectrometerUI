# Y2 module

Swift module for the Torch Bearer Y2 spectrometer: the serial/DriverKit protocol engine, the colour
analysis bridge to ColorCore, and capture export. The app imports `Y2`; it receives only Swift value
types.

## C++ interop

Y2 and every target that imports it (including Y2Tests and the app) must set
`.interoperabilityMode(.Cxx)`. A client without interop fails to build, even though Y2's public API has
no C++ types and imports ColorCore as `internal import`: SwiftPM still hands the client ColorCore's
module map and the client's clang scan fails on `<algorithm>`. Only files under `Analysis/` import
ColorCore. There, `Measurement`, `Analysis`, `Data`, `ExposureMode` and `ExposureStatus` name C++ types
(`Data` clashes with Foundation's, so write `ColorCore.Data` and keep `import Foundation` out of those
files if possible); the Swift types are namespaced (`Exposure.Mode`, `Tm30Outcome`, `MetricsOutcome`).

`Sources/CY2IOKit` is a small C target (the iOS SDK's IOKit has no Swift module) that wraps the DriverKit
user client and, on macOS, the IOKit lookup of USB serial ports by vendor and product ID. Its one
Objective-C file, `DriverSetting.m`, asks iPadOS whether the driver is turned on in Settings: the query
can throw an Objective-C exception, which Swift cannot catch.

## Data flow

    Discovery.unsupportedReason -> String?  (non-nil for the iPad app on a Mac, or on visionOS 26.1 or later)
    Discovery.driverSetting() -> DriverSetting  (iPadOS 27 or later; blocks on the system, so call it off the main actor)
    Discovery.candidates() -> DeviceCandidate
    Session.start(candidate) -> Session  (engine thread)
        Transport  --bytes-->  engine  --RawReading-->  Analyzer.analyze  --Reading-->  events
    Capture.save(reading, to: directory) -> URL

## Threading

- `Session` is Sendable. Each session runs one `Thread` that owns its Transport and is the only caller
  of read/write. `stop()`, `pause()` and `resume()` may be called from any actor; they only set state
  that the thread checks between frames, so a read timeout bounds how long they take to act. Releasing
  the last reference to a `Session` stops it, and so does cancelling the task that consumes `events`.
- `Analyzer.analyze` runs on the session thread before the reading is yielded; it is pure.
- `events` is an unbounded `AsyncStream`; the thread yields and finishes it. The last event is
  `.finished(error:)`; `isFinished` and `waitUntilFinished` become true once the engine has returned and
  the transport is closed, just before the thread yields `.finished`. `Session.stopAll` stops every live
  session (a registry inside Session).
