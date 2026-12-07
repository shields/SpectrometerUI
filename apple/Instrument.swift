import Foundation
import Observation

struct Sample {
    let wavelength: Double
    let irradiance: Double
}

final class Reading {
    let handle: OpaquePointer
    let device: String
    let exposure: Double
    let exposureStatus: String
    let samples: [Sample]

    init(_ handle: OpaquePointer) {
        self.handle = handle
        let info = y2_reading_info(handle)
        device = String(cString: info.device)
        exposure = info.exposure_ms
        exposureStatus = String(cString: info.exposure_status)
        samples = (0..<info.count).map { index in
            let point = y2_sample(handle, index)
            return Sample(wavelength: point.wavelength, irradiance: point.irradiance)
        }
    }

    deinit {
        y2_release_reading(handle)
    }

    func save(in directory: URL) throws -> URL {
        var error: UnsafePointer<CChar>?
        if let path = y2_save_reading(handle, directory.path, &error) {
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        throw CaptureError(message: error.map { String(cString: $0) } ?? "Unable to save capture")
    }
}

private struct CaptureError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private final class Connection {
    let handle: OpaquePointer

    init?(port: String) {
        guard let handle = y2_open(port) else { return nil }
        self.handle = handle
    }

    deinit {
        y2_close(handle)
    }
}

@MainActor @Observable final class Instrument {
    enum State: String {
        case disconnected = "Disconnected"
        case connecting = "Connecting"
        case live = "Live"
        case stopping = "Stopping"
    }

    private var connection: Connection?
    var state = State.disconnected
    var ports: [String] = []
    var port = ""
    var reading: Reading?
    var error: String?

    func refreshPorts() {
        ports = String(cString: y2_serial_ports()).split(separator: "\n").map(String.init)
        if port.isEmpty || !ports.contains(port) {
            port = ports.count == 1 ? ports[0] : ""
        }
    }

    func start() {
        guard connection == nil else { return }
        #if os(macOS)
        guard ports.contains(port) else {
            error = "The selected serial port is not available. Choose Refresh."
            return
        }
        #endif
        guard let session = Connection(port: port) else {
            error = "Unable to start the Y2 session."
            return
        }
        connection = session
        reading = nil
        error = nil
        state = .connecting
    }

    func stop() {
        guard let connection, state != .stopping else { return }
        state = .stopping
        y2_stop(connection.handle)
    }

    func update() {
        guard let connection else { return }
        let finished = y2_finished(connection.handle) != 0
        if let frame = y2_take_reading(connection.handle) {
            reading = Reading(frame)
            if state != .stopping { state = .live }
        }
        if finished {
            if let text = y2_error(connection.handle) { error = String(cString: text) }
            self.connection = nil
            state = .disconnected
        }
    }
}
