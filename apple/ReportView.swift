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

func significant(_ value: Double) -> String {
    value.formatted(.number.precision(.significantDigits(1...4)).grouping(.never))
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

private struct CriBars: View {
    let result: Tm30Result
    private let digitWidth = 6.5
    private let labelHeight = 14.0

    var body: some View {
        let lowest = result.cri.map(\.r).min() ?? 0
        let widest = result.cri.map { number($0.r, 0).count }.max() ?? 0
        GeometryReader { geometry in
            // Value labels wider than a bar's share of the chart would run together.
            let labelled = geometry.size.width >= Double(result.cri.count) * (digitWidth * Double(widest) + 4)
            let padding = labelled ? labelHeight : 0
            Chart(result.cri) { sample in
                BarMark(x: .value("Test color sample", String(sample.number)), y: .value("Ri", sample.r))
                    .foregroundStyle(sample.color)
                    .annotation(position: sample.r < 0 ? .bottom : .top, spacing: 2,
                                overflowResolution: .init(x: .fit, y: .fit)) {
                        if labelled {
                            Text(number(sample.r, 0)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
            }
            .chartYScale(domain: min(0, (lowest / 20).rounded(.down) * 20)...100,
                         range: .plotDimension(startPadding: lowest < 0 ? padding : 0, endPadding: padding))
            .chartYAxisLabel("Ri")
            .accessibilityLabel("CIE special color rendering indices R1 to R14")
            .accessibilityValue(result.cri.map { "R\($0.number) \(number($0.r, 0))" }.joined(separator: ", "))
        }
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
    let subject: String
    let reason: String

    var body: some View {
        Label(reason, systemImage: "exclamationmark.triangle")
            .font(.title3.bold())
            .foregroundStyle(.orange)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel("\(subject) unavailable: \(reason)")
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
                UnavailableBanner(subject: "TM-30", reason: reason)
                irradiancePanel
            }
        case .available(let result):
            if size.width >= size.height * 1.15 {
                HStack(spacing: spacing) {
                    ColorVectorPanel(result: result)
                        .frame(width: max(0, min(size.height, (size.width - spacing) * 0.42)))
                    VStack(spacing: spacing) {
                        HStack(spacing: spacing) {
                            spectraPanel(result)
                            criPanel(result)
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
                            criPanel(result)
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
                UnavailableBanner(subject: "TM-30", reason: reason)
                irradiancePanel.frame(height: 220)
            case .available(let result):
                ScalarStrip(result: result, columns: 3)
                ColorVectorPanel(result: result).aspectRatio(0.92, contentMode: .fit)
                Group {
                    spectraPanel(result)
                    fidelityPanel(result)
                    chromaPanel(result)
                    huePanel(result)
                    samplesPanel(result)
                    criPanel(result)
                }
                .frame(height: 220)
            }
        }
    }

    private var irradiancePanel: some View {
        Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
    }

    private func spectraPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Test and reference spectra at equal luminance") { SpectraChart(result: result) }
    }

    private func criPanel(_ result: Tm30Result) -> some View {
        Panel(title: "CIE color rendering R1–R14 (Ra \(number(result.ra, 0)))") { CriBars(result: result) }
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

private struct Metric: Identifiable {
    let name: String
    let value: String
    let caption: String
    var id: String { name }
}

private struct MetricGroup: Identifiable {
    let title: String
    let metrics: [Metric]
    var id: String { title }
}

private struct MetricCell: View {
    let metric: Metric
    let prominent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(metric.name).font(.caption).foregroundStyle(.secondary)
            Text(metric.value)
                .font((prominent ? Font.title : .title3).monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(metric.caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct MetricsBody: View {
    let metrics: Metrics
    let samples: [Sample]
    let regular: Bool

    var body: some View {
        if regular {
            GeometryReader { geometry in
                // The metric grids do not shrink, so the height they need depends on the column count and text size.
                ScrollView {
                    fitted(wide: geometry.size.width >= 900)
                        .frame(minHeight: max(geometry.size.height, minimumFittedHeight))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: spacing) {
                    summary(headlineColumns: 2, groupColumns: 1)
                    irradiancePanel.frame(height: 260)
                }
            }
        }
    }

    private func fitted(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            summary(headlineColumns: wide ? 4 : 2, groupColumns: wide ? 5 : 3)
            irradiancePanel.frame(minHeight: 160)
        }
    }

    @ViewBuilder private func summary(headlineColumns: Int, groupColumns: Int) -> some View {
        switch metrics {
        case .unavailable(let reason):
            UnavailableBanner(subject: "Light metrics", reason: reason)
        case .available(let result):
            grid(columns: headlineColumns) {
                ForEach(headline(result)) { MetricCell(metric: $0, prominent: true) }
            }
            grid(columns: groupColumns) {
                ForEach(groups(result)) { group in
                    Panel(title: group.title) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(group.metrics) { MetricCell(metric: $0, prominent: false) }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                }
            }
        }
    }

    private func grid(columns: Int, @ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: columns),
                  alignment: .leading, spacing: spacing, content: content)
    }

    private var irradiancePanel: some View {
        Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
    }

    private func headline(_ result: MetricsResult) -> [Metric] {
        [
            Metric(name: "Illuminance", value: significant(result.illuminance) + " lx",
                   caption: "Light falling on a surface, weighted by the eye's daytime sensitivity"),
            Metric(name: "CCT", value: result.cct.map { number($0, 0) + " K" } ?? "—",
                   caption: result.cct == nil ? "Defined from 1000 to 25000 K within 0.05 of the blackbody colors"
                       : "Temperature of the blackbody with the nearest color"),
            Metric(name: "Duv", value: result.duv.map { number($0, 4) } ?? "—",
                   caption: "Distance from the blackbody colors: positive is greener, negative pinker"),
            Metric(name: "Melanopic EDI", value: significant(result.melanopicEdi) + " lx",
                   caption: "Daylight illuminance with the same circadian (melanopsin) effect")
        ]
    }

    private func groups(_ result: MetricsResult) -> [MetricGroup] {
        [
            MetricGroup(title: "Spectrum", metrics: [
                Metric(name: "Irradiance", value: significant(result.irradiance) + " W/m²",
                       caption: "Total power from \(number(result.minNm, 0)) to \(number(result.maxNm, 0)) nm"),
                Metric(name: "Peak wavelength", value: number(result.peakWavelength, 0) + " nm",
                       caption: "Where the spectral irradiance is highest"),
                Metric(name: "Dominant wavelength", value: result.dominantWavelength.map { number($0, 0) + " nm" } ?? "—",
                       caption: result.dominantWavelength == nil ? "None: the color is a purple"
                           : "Single wavelength that matches the hue")
            ]),
            MetricGroup(title: "Chromaticity", metrics: [
                Metric(name: "x, y", value: number(result.x, 4) + ", " + number(result.y, 4),
                       caption: "CIE 1931"),
                Metric(name: "u′, v′", value: number(result.u, 4) + ", " + number(result.v, 4),
                       caption: "CIE 1976 UCS")
            ]),
            MetricGroup(title: "Vision and circadian", metrics: [
                Metric(name: "S/P ratio", value: number(result.spRatio, 2),
                       caption: "Night (rod) vision effect relative to day vision"),
                Metric(name: "Melanopic DER", value: number(result.melanopicDer, 3),
                       caption: "Circadian effect per lux relative to D65 daylight")
            ]),
            MetricGroup(title: "Blue-light hazard", metrics: [
                Metric(name: "Weighted irradiance EB", value: significant(result.blueLightHazard) + " W/m²",
                       caption: "Weighted for retinal blue-light hazard (IEC 62471)"),
                Metric(name: "Efficacy KB,v", value: significant(result.blueLightEfficacy * 1000) + " mW/lm",
                       caption: "Blue-light hazard per lumen of light")
            ]),
            MetricGroup(title: "Plant growth", metrics: [
                Metric(name: "PPFD", value: significant(result.ppfd) + " µmol/m²/s",
                       caption: "Photons from 400 to 700 nm per second"),
                Metric(name: "PAR", value: significant(result.par) + " W/m²",
                       caption: "Power from 400 to 700 nm")
            ])
        ]
    }
}

enum ReportTab: String, CaseIterable, Identifiable {
    case colorRendition = "Color Rendition"
    case metrics = "Metrics"
    var id: String { rawValue }
}

@MainActor struct ReportView: View {
    @State private var instrument = Instrument()
    @State private var exporting: Reading?
    @State private var chooseFolder = false
    @State private var saved: URL?
    @State private var saveError: String?
    @SceneStorage("reportTab") private var tab = ReportTab.colorRendition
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
                if regular {
                    HStack(spacing: spacing) {
                        headerText(reading)
                        Spacer()
                        tabPicker
                    }
                } else {
                    headerText(reading)
                    tabPicker
                }
                Group {
                    switch tab {
                    case .colorRendition:
                        ReportBody(tm30: reading.tm30, samples: reading.samples, regular: regular)
                    case .metrics:
                        MetricsBody(metrics: reading.metrics, samples: reading.samples, regular: regular)
                    }
                }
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

    private var tabPicker: some View {
        Picker("Report", selection: $tab) {
            ForEach(ReportTab.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private func headerText(_ reading: Reading) -> some View {
        Text(header(reading))
            .font(.headline)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.middle)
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
    let cri = (1...14).map { index in
        CriSample(number: index, r: index == 9 ? -12 : 70 + 25 * abs(cos(Double(index))),
                  color: Color(hue: Double(index) / 14, saturation: 0.5, brightness: 0.8))
    }
    let planck = { (nm: Double) in 1 / (pow(nm, 5) * (exp(1.4388e7 / (nm * 4000)) - 1)) }
    let spectrum = (380...780).map { nm in
        let wavelength = Double(nm)
        return SpectrumPoint(wavelength: wavelength, test: 100 + 40 * sin(wavelength / 40),
                             reference: 100 * planck(wavelength) / planck(560))
    }
    return Tm30Result(cct: 4000, duv: 0.002, x: 0.38, y: 0.38, u: 0.22, v: 0.5, ra: 90, r9: -12, rf: 85, rg: 98,
                      hues: hues, samples: samples, cri: cri, spectrum: spectrum)
}

func previewMetrics() -> MetricsResult {
    MetricsResult(illuminance: 512.3, irradiance: 1.874, minNm: 340, maxNm: 1000, x: 0.3805, y: 0.3768,
                  u: 0.2253, v: 0.5020, peakWavelength: 451, cct: 4000, duv: 0.0021, dominantWavelength: 582,
                  spRatio: 1.52, melanopicEdi: 301.6, melanopicDer: 0.589, blueLightHazard: 0.1873,
                  blueLightEfficacy: 0.000366, par: 1.523, ppfd: 7.12)
}

func previewSamples() -> [Sample] {
    (340...1000).map { nm in Sample(wavelength: Double(nm), irradiance: Double(nm - 340) / 4e5) }
}

#Preview("Regular") {
    ReportBody(tm30: .available(previewResult()), samples: previewSamples(), regular: true)
        .padding()
        .frame(width: 1300, height: 760)
}

#Preview("Metrics") {
    MetricsBody(metrics: .available(previewMetrics()), samples: previewSamples(), regular: true)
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
