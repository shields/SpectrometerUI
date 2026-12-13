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
    return (rounded == 0 ? 0 : rounded).formatted(.number.precision(.fractionLength(digits)).grouping(.never))
}

private let spacing = 12.0
private let minimumFittedHeight = 480.0
private let testColor = Color(.sRGB, red: 0.94, green: 0.31, blue: 0.27)

private struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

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
        .chartYAxisLabel(name)
        .accessibilityLabel(name)
        .accessibilityValue(hues.map { "Bin \($0.number) \(number($0[keyPath: value], digits))\(unit)" }
            .joined(separator: ", "))
    }
}

private struct SpectraChart: View {
    let result: Tm30Result

    var body: some View {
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
        .chartForegroundStyleScale(["Test": testColor, "Reference": Color.primary])
        .chartXScale(domain: 380...780)
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("Relative power")
        .chartLegend(position: .top, alignment: .trailing)
        .accessibilityLabel("Test and reference spectra from 380 to 780 nanometres at equal luminance")
    }
}

private struct SampleBars: View {
    let result: Tm30Result

    var body: some View {
        Chart(result.samples) { sample in
            BarMark(x: .value("CES", sample.number), y: .value("Rf,CES", sample.rf), width: .automatic)
                .foregroundStyle(sample.color)
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: 0...100)
        .chartXAxis { AxisMarks(values: [1, 25, 50, 75, 99]) }
        .chartXAxisLabel("CES 1–99")
        .chartYAxisLabel("Rf,CES")
        .accessibilityLabel("Fidelity of each of the 99 color evaluation samples")
    }
}

private struct IrradianceChart: View {
    let samples: [Sample]

    var body: some View {
        Chart(samples, id: \.wavelength) { sample in
            LineMark(x: .value("Wavelength", sample.wavelength), y: .value("Spectral irradiance", sample.irradiance))
        }
        .chartXScale(domain: (samples.first?.wavelength ?? 0)...(samples.last?.wavelength ?? 1))
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("W m⁻² nm⁻¹")
        .accessibilityLabel("Live spectral irradiance")
    }
}

private struct ColorVectorPanel: View {
    let result: Tm30Result

    var body: some View {
        Panel(title: "Color vector graphic") {
            ColorVectorGraphic(result: result)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Color vector graphic")
                .accessibilityValue("Rf \(number(result.rf, 0)), Rg \(number(result.rg, 0)), "
                    + "CCT \(number(result.cct, 0)) kelvin, Duv \(number(result.duv, 4))")
        }
    }
}

private struct ScalarStrip: View {
    let result: Tm30Result
    let columns: Int

    var body: some View {
        let first = result.hues[0]
        let items: [(String, String)] = [
            ("Rf", number(result.rf, 0)), ("Rg", number(result.rg, 0)),
            ("CCT", number(result.cct, 0) + " K"), ("Duv", number(result.duv, 4)),
            ("Rf,h1", number(first.rf, 0)), ("Rcs,h1", number(first.rcs, 1) + " %"),
            ("Ra", number(result.ra, 0)), ("R9", number(result.r9, 0)),
            ("x", number(result.x, 4)), ("y", number(result.y, 4)),
            ("u′", number(result.u, 4)), ("v′", number(result.v, 4))
        ]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .leading), count: columns),
                  alignment: .leading, spacing: 6) {
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.0).font(.caption).foregroundStyle(.secondary)
                    Text(item.1).font(.title3.monospacedDigit().weight(.semibold))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct UnavailableBanner: View {
    let reason: String

    var body: some View {
        Label(reason, systemImage: "exclamationmark.triangle")
            .font(.title3.bold())
            .foregroundStyle(.orange)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("TM-30 unavailable: \(reason)")
    }
}

struct ReportBody: View {
    let tm30: Tm30
    let samples: [Sample]
    let regular: Bool

    var body: some View {
        if regular {
            GeometryReader { outer in
                VStack(alignment: .leading, spacing: spacing) {
                    if case .available(let result) = tm30 {
                        ScalarStrip(result: result, columns: outer.size.width >= 1100 ? 12 : 6)
                    }
                    GeometryReader { geometry in
                        if geometry.size.height >= minimumFittedHeight {
                            fitted(geometry.size)
                        } else {
                            ScrollView {
                                fitted(CGSize(width: geometry.size.width, height: minimumFittedHeight))
                                    .frame(height: minimumFittedHeight)
                            }
                        }
                    }
                }
            }
        } else {
            ScrollView { stacked }
        }
    }

    @ViewBuilder private func fitted(_ size: CGSize) -> some View {
        switch tm30 {
        case .unavailable(let reason):
            VStack(spacing: spacing) {
                UnavailableBanner(reason: reason)
                Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
            }
        case .available(let result):
            if size.width >= size.height * 1.15 {
                HStack(spacing: spacing) {
                    ColorVectorPanel(result: result)
                        .frame(width: max(0, min(size.height, (size.width - spacing) * 0.42)))
                    VStack(spacing: spacing) {
                        HStack(spacing: spacing) {
                            spectraPanel(result)
                            irradiancePanel
                        }
                        HStack(spacing: spacing) {
                            fidelityPanel(result)
                            samplesPanel(result)
                        }
                        HStack(spacing: spacing) {
                            chromaPanel(result)
                            huePanel(result)
                        }
                    }
                }
            } else {
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) {
                        ColorVectorPanel(result: result)
                            .frame(width: min(size.width * 0.5, size.height * 0.45))
                        VStack(spacing: spacing) {
                            spectraPanel(result)
                            irradiancePanel
                        }
                    }
                    .frame(height: min(size.width * 0.5, size.height * 0.45))
                    HStack(spacing: spacing) {
                        fidelityPanel(result)
                        samplesPanel(result)
                    }
                    HStack(spacing: spacing) {
                        chromaPanel(result)
                        huePanel(result)
                    }
                }
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: spacing) {
            switch tm30 {
            case .unavailable(let reason):
                UnavailableBanner(reason: reason)
            case .available(let result):
                ScalarStrip(result: result, columns: 3)
                ColorVectorPanel(result: result).aspectRatio(0.92, contentMode: .fit)
                Group {
                    spectraPanel(result)
                    fidelityPanel(result)
                    chromaPanel(result)
                    huePanel(result)
                    samplesPanel(result)
                }
                .frame(height: 220)
            }
            irradiancePanel.frame(height: 220)
        }
    }

    private var irradiancePanel: some View {
        Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
    }

    private func spectraPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Test and reference spectra") { SpectraChart(result: result) }
    }

    private func fidelityPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local color fidelity Rf,hj") {
            HueBars(hues: result.hues, value: \.rf, name: "Rf,hj", domain: 0...100, digits: 0, unit: "")
        }
    }

    private func chromaPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local chroma shift Rcs,hj") {
            HueBars(hues: result.hues, value: \.rcs, name: "Rcs,hj (%)", domain: -40...40, digits: 1,
                    unit: " percent")
        }
    }

    private func huePanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local hue shift Rhs,hj") {
            HueBars(hues: result.hues, value: \.rhs, name: "Rhs,hj", domain: -0.5...0.5, digits: 3, unit: "")
        }
    }

    private func samplesPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Fidelity by sample Rf,CES") { SampleBars(result: result) }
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
        VStack(alignment: .leading, spacing: spacing) {
            controls
            if let error = instrument.error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if let saveError {
                Text(saveError).foregroundStyle(.red).textSelection(.enabled)
            }
            if let reading = instrument.reading {
                Text(header(reading))
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
                ReportBody(tm30: reading.tm30, samples: reading.samples, regular: regular)
                    .transaction { $0.animation = nil }
            } else {
                ContentUnavailableView("Waiting for a spectrum", systemImage: "waveform.path.ecg")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(regular ? 20 : 12)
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
        .task {
            while !Task.isCancelled {
                instrument.connectIfReady()
                instrument.update()
                let interval: Duration = instrument.state == .disconnected ? .seconds(1) : .milliseconds(125)
                do { try await Task.sleep(for: interval) } catch { break }
            }
        }
        .onDisappear { instrument.stop() }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                instrument.setForeground(true)
            case .background:
                instrument.setForeground(false)
                let task = UIApplication.shared.beginBackgroundTask(withName: "Stop the Y2", expirationHandler: nil)
                Task {
                    await stopAllSessions()
                    UIApplication.shared.endBackgroundTask(task)
                }
            default:
                break
            }
        }
        #endif
    }

    @ViewBuilder private var controls: some View {
        if regular {
            HStack(spacing: spacing) {
                connection
                Spacer()
                actions
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                connection
                HStack(spacing: spacing) { actions }
            }
        }
    }

    @ViewBuilder private var connection: some View {
        HStack(spacing: spacing) {
            #if os(macOS)
            if instrument.needsPortChoice {
                Picker("Serial port", selection: Binding(get: { instrument.port }, set: { instrument.choose($0) })) {
                    Text("Choose a port").tag("")
                    ForEach(instrument.ports, id: \.self) { Text($0).tag($0) }
                }
                .fixedSize()
                .disabled(instrument.state != .disconnected)
            }
            #endif
            Text(instrument.status).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    @ViewBuilder private var actions: some View {
        if instrument.canResume {
            Button("Resume", systemImage: "play.fill") { instrument.resume() }
        } else {
            Button("Pause", systemImage: "pause.fill") { instrument.pause() }
                .disabled(instrument.state == .stopping)
        }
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
            Text("Saved \(saved.lastPathComponent)").font(.caption).lineLimit(1).truncationMode(.middle)
            #endif
        }
    }

    private func header(_ reading: Reading) -> String {
        "\(reading.device) · \(reading.samples.count) samples · \(reading.exposure.formatted()) ms · \(reading.exposureStatus)"
    }
}

#if DEBUG
func previewResult() -> Tm30Result {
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

func previewSamples() -> [Sample] {
    (340...1000).map { nm in Sample(wavelength: Double(nm), irradiance: Double(nm - 340) / 4e5) }
}

#Preview("Regular") {
    ReportBody(tm30: .available(previewResult()), samples: previewSamples(), regular: true)
        .padding()
        .frame(width: 1300, height: 760)
}

#Preview("Unavailable") {
    ReportBody(tm30: .unavailable("The reading is saturated. Reduce the light or the exposure time."),
               samples: previewSamples(), regular: true)
        .padding()
        .frame(width: 1000, height: 600)
}
#endif
