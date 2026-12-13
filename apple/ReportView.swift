import Charts
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

func number(_ value: Double, _ digits: Int) -> String {
    let scale = pow(10, Double(digits))
    let rounded = (value * scale).rounded() / scale
    return (rounded == 0 ? 0 : rounded).formatted(.number.precision(.fractionLength(digits)))
}

private let reportColumns = [GridItem(.flexible(), spacing: 16, alignment: .top),
                             GridItem(.flexible(), spacing: 16, alignment: .top)]

private struct HueBars: View {
    let hues: [Hue]
    let value: KeyPath<Hue, Double>
    let name: String
    let domain: ClosedRange<Double>
    let digits: Int
    let unit: String

    var body: some View {
        Chart(hues) { hue in
            // Charts draws a bar past the plot area when its value is outside the scale's domain.
            BarMark(x: .value("Hue bin", String(hue.number)),
                    y: .value(name, min(max(hue[keyPath: value], domain.lowerBound), domain.upperBound)))
                .foregroundStyle(hue.color)
        }
        .chartYScale(domain: domain)
        .chartXAxisLabel("Hue bin")
        .chartYAxisLabel(name)
        .frame(height: 220)
        .accessibilityLabel(name)
        .accessibilityValue(hues.map { "Bin \($0.number) \(number($0[keyPath: value], digits))\(unit)" }
            .joined(separator: ", "))
    }
}

struct TM30ReportContent: View {
    let result: Tm30Result
    let regular: Bool

    private static let testColor = Color(.sRGB, red: 0.94, green: 0.31, blue: 0.27)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            scalars
            LazyVGrid(columns: regular ? reportColumns : [GridItem(.flexible())], spacing: 16) {
                GroupBox("Color vector graphic") { cvg }
                GroupBox("Test and reference spectra") { spectra }
                GroupBox("Local color fidelity Rf,hj") {
                    HueBars(hues: result.hues, value: \.rf, name: "Rf,hj", domain: 0...100, digits: 0, unit: "")
                }
                GroupBox("Local chroma shift Rcs,hj") {
                    HueBars(hues: result.hues, value: \.rcs, name: "Rcs,hj (%)", domain: -40...40, digits: 1,
                            unit: " percent")
                }
                GroupBox("Local hue shift Rhs,hj") {
                    HueBars(hues: result.hues, value: \.rhs, name: "Rhs,hj", domain: -0.5...0.5, digits: 3, unit: "")
                }
            }
            GroupBox("Fidelity by sample Rf,CES") { samples }
        }
    }

    private var scalars: some View {
        let first = result.hues[0]
        let items: [(String, String)] = [
            ("Rf", number(result.rf, 0)), ("Rg", number(result.rg, 0)),
            ("CCT", number(result.cct, 0) + " K"), ("Duv", number(result.duv, 4)),
            ("Rf,h1", number(first.rf, 0)), ("Rcs,h1", number(first.rcs, 1) + " %"),
            ("Ra", number(result.ra, 0)), ("R9", number(result.r9, 0)),
            ("x", number(result.x, 4)), ("y", number(result.y, 4)),
            ("u′", number(result.u, 4)), ("v′", number(result.v, 4))
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16)], alignment: .leading, spacing: 8) {
            ForEach(items, id: \.0) { item in
                LabeledContent(item.0) { Text(item.1).monospacedDigit().bold() }
            }
        }
    }

    private var cvg: some View {
        ColorVectorGraphic(result: result)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Color vector graphic")
            .accessibilityValue("Rf \(number(result.rf, 0)), Rg \(number(result.rg, 0)), "
                + "CCT \(number(result.cct, 0)) kelvin, Duv \(number(result.duv, 4))")
    }

    private var spectra: some View {
        Chart {
            ForEach(result.spectrum) { point in
                LineMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.test),
                         series: .value("Series", "Test"))
                    .foregroundStyle(by: .value("Series", "Test"))
            }
            ForEach(result.spectrum) { point in
                LineMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.reference),
                         series: .value("Series", "Reference"))
                    .foregroundStyle(by: .value("Series", "Reference"))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
            }
        }
        .chartForegroundStyleScale(["Test": Self.testColor, "Reference": Color.primary])
        .chartXScale(domain: 380...780)
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("Relative power (equal luminance)")
        .frame(height: 220)
        .accessibilityLabel("Test and reference spectra from 380 to 780 nanometres")
    }

    private var samples: some View {
        Chart(result.samples) { sample in
            BarMark(x: .value("CES", sample.number), y: .value("Rf,CES", sample.rf), width: .automatic)
                .foregroundStyle(sample.color)
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: 0...100)
        .chartXAxis { AxisMarks(values: [1, 25, 50, 75, 99]) }
        .chartXAxisLabel("CES 1-99")
        .chartYAxisLabel("Rf,CES")
        .frame(height: 220)
        .accessibilityLabel("Fidelity of each of the 99 color evaluation samples")
    }
}

@MainActor struct ReportView: View {
    @State private var instrument = Instrument()
    @State private var exporting: Reading?
    @State private var chooseFolder = false
    @State private var saved: URL?
    @State private var saveError: String?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var regular: Bool { sizeClass != .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controls
            if let reading = instrument.reading {
                ScrollView {
                    content(reading)
                        .padding(.vertical, 4)
                        .transaction { $0.animation = nil }
                }
            } else {
                ContentUnavailableView("Waiting for a spectrum", systemImage: "waveform.path.ecg")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error = instrument.error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if let saveError {
                Text(saveError).foregroundStyle(.red).textSelection(.enabled)
            }
            saveRow
        }
        .padding(regular ? 24 : 12)
        .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
            defer { exporting = nil }
            saveError = nil
            do {
                let directory = try result.get()
                let scoped = directory.startAccessingSecurityScopedResource()
                defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
                saved = nil
                saved = try exporting?.save(in: directory)
            } catch {
                if (error as NSError).code != NSUserCancelledError {
                    saveError = error.localizedDescription
                }
            }
        }
        #if os(macOS)
        .onAppear { instrument.refreshPorts() }
        #endif
        .task(id: instrument.state != .disconnected) {
            while !Task.isCancelled && instrument.state != .disconnected {
                instrument.update()
                do { try await Task.sleep(for: .milliseconds(125)) } catch { break }
            }
        }
        .onDisappear { instrument.stop() }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            instrument.stop()
            let task = UIApplication.shared.beginBackgroundTask(withName: "Stop the Y2", expirationHandler: nil)
            Task {
                await stopAllSessions()
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        #endif
    }

    private var controls: some View {
        HStack {
            #if os(macOS)
            Picker("Serial port", selection: $instrument.port) {
                Text(instrument.ports.isEmpty ? "No CH340 serial ports found" : "Select a port").tag("")
                ForEach(instrument.ports, id: \.self) { Text($0).tag($0) }
            }
            .disabled(instrument.state != .disconnected)
            Button("Refresh", systemImage: "arrow.clockwise") { instrument.refreshPorts() }
                .disabled(instrument.state != .disconnected)
            #endif
            Spacer()
            Text(instrument.state.rawValue).foregroundStyle(.secondary)
            if instrument.state == .disconnected {
                Button("Start live", systemImage: "play.fill") { instrument.start() }
                    #if os(macOS)
                    .disabled(instrument.port.isEmpty)
                    #endif
            } else {
                Button("Stop", systemImage: "stop.fill") { instrument.stop() }
                    .disabled(instrument.state == .stopping)
            }
        }
    }

    private var saveRow: some View {
        HStack {
            Button("Save capture…", systemImage: "square.and.arrow.down") {
                exporting = instrument.reading
                chooseFolder = true
            }
            .disabled(instrument.reading == nil)
            if let saved {
                #if os(macOS)
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([saved])
                }
                #else
                Text("Saved \(saved.lastPathComponent)").font(.caption)
                #endif
            }
        }
    }

    private func exposureLine(_ reading: Reading) -> String {
        "\(reading.samples.count) samples · \(reading.exposure.formatted()) ms · \(reading.exposureStatus)"
    }

    private func content(_ reading: Reading) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(reading.device).font(.headline)
                Text(exposureLine(reading)).monospacedDigit().foregroundStyle(.secondary)
            }
            switch reading.tm30 {
            case .available(let result):
                TM30ReportContent(result: result, regular: regular)
            case .unavailable(let reason):
                Label(reason, systemImage: "exclamationmark.triangle")
                    .font(.title3.bold())
                    .foregroundStyle(.orange)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("TM-30 unavailable: \(reason)")
            }
            GroupBox("Spectral irradiance") {
                VStack(alignment: .leading) {
                    Chart(reading.samples, id: \.wavelength) { sample in
                        LineMark(x: .value("Wavelength", sample.wavelength),
                                 y: .value("Spectral irradiance", sample.irradiance))
                    }
                    .chartXAxisLabel("Wavelength (nm)")
                    .chartYAxisLabel("Spectral irradiance (W m⁻² nm⁻¹)")
                    .frame(height: 260)
                    .accessibilityLabel("Live spectral irradiance")
                    Text(exposureLine(reading)).monospacedDigit()
                }
            }
        }
    }
}

#if DEBUG
private func previewResult() -> Tm30Result {
    let hues = (0..<16).map { index in
        let angle = (22.5 * Double(index) + 11.25) * .pi / 180
        let shift = 0.1 * sin(Double(index))
        return Hue(number: index + 1, rf: 80 + 10 * cos(Double(index)), rcs: 20 * sin(Double(index)),
                   rhs: 0.2 * cos(Double(index)),
                   reference: CGPoint(x: cos(angle), y: sin(angle)),
                   test: CGPoint(x: (1 + shift) * cos(angle), y: (1 + shift) * sin(angle)),
                   color: Color(hue: Double(index) / 16, saturation: 0.7, brightness: 0.9))
    }
    let samples = (1...99).map { index in
        CesSample(number: index, rf: 60 + 35 * abs(sin(Double(index) / 9)),
                  color: Color(hue: Double(index) / 99, saturation: 0.5, brightness: 0.8))
    }
    let spectrum = (380...780).map { nm in
        let wavelength = Double(nm)
        return SpectrumPoint(wavelength: wavelength, test: 100 + 40 * sin(wavelength / 40),
                             reference: 100 + 20 * (wavelength - 580) / 200)
    }
    return Tm30Result(cct: 4000, duv: 0.002, x: 0.38, y: 0.38, u: 0.22, v: 0.5, ra: 90, r9: 70, rf: 85, rg: 98,
                      hues: hues, samples: samples, spectrum: spectrum)
}

#Preview {
    ScrollView { TM30ReportContent(result: previewResult(), regular: true).padding() }
        .frame(width: 1000, height: 900)
}
#endif
