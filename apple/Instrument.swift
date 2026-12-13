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

struct CriSample: Sendable, Identifiable {
    let number: Int
    let r: Double
    let color: Color
    var id: Int { number }

    static let names = [
        "light greyish red", "dark greyish yellow", "strong yellow green", "moderate yellowish green",
        "light bluish green", "light blue", "light violet", "light reddish purple", "strong red",
        "strong yellow", "strong green", "strong blue", "light yellowish pink (skin)", "moderate olive green (leaf)"
    ]
    var name: String { Self.names[number - 1] }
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
    let cri: [CriSample]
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
              let rfCes = report.rf_ces, let criR = report.cri_r, let testSpd = report.test_spd,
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
        let cri = (0..<Int(Y2_CRI_SAMPLES)).map { index in
            CriSample(number: index + 1, r: criR[index], color: Color(y2_cri_color(Int32(index))))
        }
        let spectrum = (0..<Int(Y2_TM30_POINTS)).map { index in
            SpectrumPoint(wavelength: Double(Int(Y2_TM30_FIRST_NM) + index),
                          test: testSpd[index], reference: referenceSpd[index])
        }
        self = .available(Tm30Result(
            cct: report.cct, duv: report.duv, x: report.x, y: report.y, u: report.u, v: report.v,
            ra: report.ra, r9: report.r9, rf: report.rf, rg: report.rg,
            hues: hues, samples: samples, cri: cri, spectrum: spectrum))
    }
}

struct MetricsResult: Sendable {
    let illuminance, irradiance, minNm, maxNm, x, y, u, v, peakWavelength: Double
    let cct, duv, dominantWavelength: Double?
    let spRatio, melanopicEdi, melanopicDer, blueLightHazard, blueLightEfficacy, par, ppfd: Double
}

enum Metrics: Sendable {
    case available(MetricsResult)
    case unavailable(String)

    init(_ handle: OpaquePointer) {
        let metrics = y2_reading_metrics(handle)
        guard Int(metrics.status) == Int(Y2_METRICS_OK) else {
            self = .unavailable(metrics.reason.map { String(cString: $0) } ?? "The light metrics are unavailable")
            return
        }
        let hasCct = metrics.cct > 0
        self = .available(MetricsResult(
            illuminance: metrics.illuminance, irradiance: metrics.irradiance,
            minNm: metrics.min_nm, maxNm: metrics.max_nm,
            x: metrics.x, y: metrics.y, u: metrics.u, v: metrics.v, peakWavelength: metrics.peak_nm,
            cct: hasCct ? metrics.cct : nil, duv: hasCct ? metrics.duv : nil,
            dominantWavelength: metrics.dominant_nm > 0 ? metrics.dominant_nm : nil,
            spRatio: metrics.sp_ratio, melanopicEdi: metrics.melanopic_edi, melanopicDer: metrics.melanopic_der,
            blueLightHazard: metrics.blue_light_hazard, blueLightEfficacy: metrics.blue_light_efficacy,
            par: metrics.par, ppfd: metrics.ppfd))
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
    let metrics: Metrics

    init(_ handle: OpaquePointer) {
        self.handle = handle
        let info = y2_reading_info(handle)
        device = String(cString: info.device)
        exposure = info.exposure_ms
        exposureStatus = String(cString: info.exposure_status)
        tm30 = Tm30(handle)
        metrics = Metrics(handle)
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

@MainActor func stopAllSessions() async {
    y2_stop_all()
    let deadline = ContinuousClock.now + .seconds(16)
    while y2_all_finished() == 0 && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(50))
    }
}

@MainActor @Observable final class Instrument {
    enum State {
        case disconnected
        case connecting
        case live
        case stopping
    }

    private var connection: Connection?
    private var failedPorts: [String]?
    private var chosenPort: String?
    var state = State.disconnected
    var paused = false
    var inForeground = true
    var ports: [String] = []
    var port = "" {
        didSet { if port != oldValue { failedPorts = nil } }
    }
    var reading: Reading?
    var error: String?

    var canResume: Bool { paused || failedPorts != nil }

    var needsPortChoice: Bool { ports.count > 1 || (chosenPort != nil && port.isEmpty && !ports.isEmpty) }

    var status: String {
        switch state {
        case .connecting: return "Connecting"
        case .live: return "Live"
        case .stopping: return paused ? "Pausing" : "Stopping"
        case .disconnected:
            if paused { return "Paused" }
            if failedPorts != nil { return "Stopped" }
            #if os(macOS)
            if let chosenPort, !ports.contains(chosenPort) { return "Waiting for \(chosenPort)" }
            if ports.isEmpty { return "Looking for the Y2" }
            if port.isEmpty { return "Choose the Y2's serial port" }
            #endif
            return "Waiting for the Y2"
        }
    }

    func refreshPorts() {
        let found = String(cString: y2_serial_ports()).split(separator: "\n").map(String.init)
        if found != ports { ports = found }
        if let chosenPort {
            port = ports.contains(chosenPort) ? chosenPort : ""
        } else if port.isEmpty || !ports.contains(port) {
            port = ports.count == 1 ? ports[0] : ""
        }
    }

    func choose(_ selection: String) {
        chosenPort = selection.isEmpty ? nil : selection
        port = selection
    }

    func connectIfReady() {
        guard connection == nil, inForeground else { return }
        #if os(macOS)
        refreshPorts()
        #endif
        guard !paused else { return }
        if let failedPorts {
            guard failedPorts != ports else { return }
            self.failedPorts = nil
        }
        #if os(macOS)
        guard !port.isEmpty else { return }
        #endif
        start()
    }

    func setForeground(_ active: Bool) {
        inForeground = active
        if active { failedPorts = nil } else { stop() }
    }

    func pause() {
        paused = true
        stop()
    }

    func resume() {
        paused = false
        failedPorts = nil
        error = nil
        connectIfReady()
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
            error = nil
            if state != .stopping { state = .live }
        }
        if finished {
            if let text = y2_error(connection.handle) {
                error = String(cString: text)
                // A session stopped for the background reconnects in the foreground even if its stop failed.
                if state != .stopping { recordFailure() }
            }
            self.connection = nil
            state = .disconnected
        }
    }

    private func recordFailure() {
        #if os(macOS)
        // The list is not refreshed during a session, and only a change after the failure is a reason to retry.
        let failed = port
        refreshPorts()
        failedPorts = port == failed ? ports : nil
        #else
        failedPorts = ports
        #endif
    }

    private func start() {
        guard connection == nil else { return }
        guard let session = Connection(port: port) else {
            error = "Unable to start the Y2 session."
            failedPorts = ports
            return
        }
        connection = session
        state = .connecting
    }
}
