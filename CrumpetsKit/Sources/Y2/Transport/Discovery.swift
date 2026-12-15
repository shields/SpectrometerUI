// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
internal import CY2IOKit

public struct DeviceCandidate: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable {
        /// macOS: a USB serial port with VID 0x1a86 and PID 0x7523.
        case serialPort
        /// iPadOS: the Y2Driver DriverKit user-client service.
        case driverKitService
    }

    /// The serial port path, or the IOKit registry entry ID of the service.
    public let id: String
    public let kind: Kind

    public init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }
}

/// Whether the iPad driver is turned on in Settings, as the system reports it.
public enum DriverSetting: Sendable, Equatable {
    case on
    case off
    /// The system did not say: before iPadOS 27, on macOS, or because the query failed with `failure`.
    case unknown(failure: String?)
}

public enum Discovery {
    static let driverMissingText = """
        Connect the Y2 and turn on its driver, Y2 Spectrometer, in Settings → Apps → Crumpets. If both are done, \
        unplug the Y2 and plug it in again.
        """

    /// Why the app cannot reach a Y2 where it runs, or nil when nothing rules it out. The iPad app reaches the Y2
    /// through its DriverKit driver, which runs neither on a Mac nor on Apple Vision Pro. The app can tell that it
    /// runs on Apple Vision Pro only from visionOS 26.1.
    public static var unsupportedReason: String? {
        #if os(iOS)
            let info = ProcessInfo.processInfo
            if info.isiOSAppOnMac {
                return "The iPad version of Crumpets can't reach the Y2 on a Mac. Use the Mac version of Crumpets."
            }
            if #available(iOS 26.1, *), info.isiOSAppOnVision {
                return "Crumpets needs an iPad with an M1 or later chip to reach the Y2."
            }
        #endif
        return nil
    }

    /// Asks the system whether the app's driver extension is turned on in Settings. It waits for the system's
    /// answer, so call it off the main actor. The answer only explains why no Y2 is found: a driver that is on does
    /// not run until a Y2 is plugged in, and may need the Y2 replugged after it is turned on.
    public static func driverSetting() -> DriverSetting {
        #if os(iOS)
            let folder = Bundle.main.bundleURL.appending(path: "SystemExtensions")
            let dexts: [URL]
            do {
                dexts = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "dext" }
            } catch {
                return .unknown(failure: "Cannot list \(folder.path): \(error)")
            }
            guard dexts.count == 1, let app = Bundle.main.bundleIdentifier,
                  let driver = Bundle(url: dexts[0])?.bundleIdentifier
            else {
                return .unknown(failure: "Expected one driver extension with a bundle identifier in \(folder.path), "
                    + "found \(dexts.map(\.lastPathComponent))")
            }
            var failure = [CChar](repeating: 0, count: 1024)
            switch y2io_driver_setting(app, driver, &failure, failure.count) {
            case Y2IO_DRIVER_SETTING_ON: return .on
            case Y2IO_DRIVER_SETTING_OFF: return .off
            default:
                let text = string(fromCString: failure)
                return .unknown(failure: text.isEmpty ? nil : text)
            }
        #else
            return .unknown(failure: nil)
        #endif
    }

    /// Lists the Y2 candidates now present, in a stable order.
    public static func candidates() -> [DeviceCandidate] {
        #if os(macOS)
            var capacity = 1024
            while true {
                var buffer = [CChar](repeating: 0, count: capacity)
                let needed = y2io_serial_ports(0x1a86, 0x7523, &buffer, capacity)
                if needed < capacity {
                    return string(fromCString: buffer).split(separator: "\n").map(String.init).sorted()
                        .map { DeviceCandidate(id: $0, kind: .serialPort) }
                }
                capacity = needed + 1
            }
        #else
            var entryID: UInt64 = 0
            guard y2io_find_driver(&entryID) == 0 else { return [] }
            return [DeviceCandidate(id: String(entryID), kind: .driverKitService)]
        #endif
    }

    /// Opens a transport to the candidate. Throws Y2Error with the open failure.
    public static func openTransport(_ candidate: DeviceCandidate) throws -> any Transport {
        switch candidate.kind {
        case .serialPort:
            guard !candidate.id.isEmpty else {
                throw Y2Error("No serial port was chosen")
            }
            return try SerialTransport(path: candidate.id)
        case .driverKitService:
            guard let entryID = UInt64(candidate.id) else {
                throw Y2Error("Not a DriverKit registry entry ID: \(candidate.id)")
            }
            return try DriverKitTransport(entryID: entryID)
        }
    }
}
