import Foundation
import Observation
import SwiftUI

struct Sample {
    let wavelength: Double
    let irradiance: Double
}

struct Hue: Sendable, Identifiable {
    let number: Int
    let rf: Double
    let rcs: Double
    let rhs: Double
    let reference: CGPoint
    let test: CGPoint
    let color: Color
    var id: Int { number }
}

struct CesSample: Sendable, Identifiable {
    let number: Int
    let rf: Double
    let color: Color
    var id: Int { number }
}

struct SpectrumPoint: Sendable, Identifiable {
    let wavelength: Double
    let test: Double
    let reference: Double
    var id: Double { wavelength }
}

struct Tm30Result: Sendable {
    let cct, duv, x, y, u, v, ra, r9, rf, rg: Double
    let hues: [Hue]
    let samples: [CesSample]
    let spectrum: [SpectrumPoint]
}

enum Tm30: Sendable {
    case available(Tm30Result)
    case unavailable(String)

    init(_ handle: OpaquePointer) {
        let report = y2_reading_tm30(handle)
        guard Int(report.status) == Int(Y2_TM30_OK),
              let rfHj = report.rf_hj, let rcsHj = report.rcs_hj, let rhsHj = report.rhs_hj,
              let reference = report.cvg_reference_xy, let test = report.cvg_test_xy,
              let rfCes = report.rf_ces, let testSpd = report.test_spd,
              let referenceSpd = report.reference_spd
        else {
            self = .unavailable(report.reason.map { String(cString: $0) } ?? "TM-30 is unavailable")
            return
        }
        let hues = (0..<Int(Y2_TM30_BINS)).map { index in
            Hue(number: index + 1, rf: rfHj[index], rcs: rcsHj[index], rhs: rhsHj[index],
                reference: CGPoint(x: reference[2 * index], y: reference[2 * index + 1]),
                test: CGPoint(x: test[2 * index], y: test[2 * index + 1]),
                color: Color(y2_bin_color(Int32(index))))
        }
        let samples = (0..<Int(Y2_TM30_SAMPLES)).map { index in
            CesSample(number: index + 1, rf: rfCes[index], color: Color(y2_sample_color(Int32(index))))
        }
        let spectrum = (0..<Int(Y2_TM30_POINTS)).map { index in
            SpectrumPoint(wavelength: Double(Int(Y2_TM30_FIRST_NM) + index),
                          test: testSpd[index], reference: referenceSpd[index])
        }
        self = .available(Tm30Result(
            cct: report.cct, duv: report.duv, x: report.x, y: report.y, u: report.u, v: report.v,
            ra: report.ra, r9: report.r9, rf: report.rf, rg: report.rg,
            hues: hues, samples: samples, spectrum: spectrum))
    }
}

private extension Color {
    init(_ color: Y2Color) {
        self.init(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255,
                  blue: Double(color.blue) / 255)
    }
}

final class Reading {
    let handle: OpaquePointer
    let device: String
    let exposure: Double
    let exposureStatus: String
    let samples: [Sample]
    let tm30: Tm30

    init(_ handle: OpaquePointer) {
        self.handle = handle
        let info = y2_reading_info(handle)
        device = String(cString: info.device)
        exposure = info.exposure_ms
        exposureStatus = String(cString: info.exposure_status)
        tm30 = Tm30(handle)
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
