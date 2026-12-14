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

public enum Discovery {
    static let driverMissingText = "Connect the Y2 and enable its driver in Settings → General → Drivers."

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
