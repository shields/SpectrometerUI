// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Charts
import SwiftUI
import UniformTypeIdentifiers
import Y2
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

struct Callout: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption.bold())
            ForEach(lines, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
        .fixedSize()
    }
}

private struct ChartSelection<Value: Equatable>: ViewModifier {
    @Binding var selection: Value?
    let resolve: (ChartProxy, CGFloat) -> Value?
    @State private var hovering = false
    @State private var tappedX: CGFloat?
    // A finger rarely lands on the same point twice, and a chart can hold several values per point.
    private let sameTapDistance = 12.0

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = proxy.plotFrame.map { geometry[$0] } ?? .zero
                let value = { (location: CGPoint) in
                    plot.contains(location) ? resolve(proxy, location.x - plot.minX) : nil
                }
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let location) = phase {
                            hovering = true
                            selection = value(location)
                        } else {
                            hovering = false
                            selection = nil
                        }
                    }
                    .onTapGesture { location in
                        let tapped = value(location)
                        let repeated = tapped == selection
                            || tappedX.map { abs($0 - location.x) <= sameTapDistance } == true
                        // A touch screen has no hover to end the selection, so a repeated tap ends it there.
                        selection = selection != nil && repeated && !hovering ? nil : tapped
                        tappedX = selection == nil ? nil : location.x
                    }
            }
        }
    }
}

extension View {
    func chartSelection<Value: Equatable>(_ selection: Binding<Value?>,
                                          _ resolve: @escaping (ChartProxy, CGFloat) -> Value?) -> some View {
        modifier(ChartSelection(selection: selection, resolve: resolve))
    }
}

// A callout that reaches past the plot area runs into the axis label, which is drawn over it.
@MainActor private var calloutFit: AnnotationOverflowResolution { .init(x: .fit(to: .plot), y: .fit(to: .plot)) }

private struct HueBars: View {
    let hues: [Hue]
    let value: KeyPath<Hue, Double>
    let name: String
    let domain: ClosedRange<Double>
    let digits: Int
    let unit: String
    @State private var selected: Int?

    var body: some View {
        Chart {
            ForEach(hues) { hue in
                // Charts draws a bar past the plot area when its value is outside the scale's domain.
                BarMark(x: .value("Hue bin", String(hue.number)),
                        y: .value(name, min(max(hue[keyPath: value], domain.lowerBound), domain.upperBound)))
                    .foregroundStyle(Color(hue.color))
                    .opacity(selected == nil || selected == hue.number ? 1 : 0.4)
            }
            if let hue = hues.first(where: { $0.number == selected }) {
                RuleMark(x: .value("Hue bin", String(hue.number)))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: calloutFit) {
                        Callout(title: "Hue bin \(hue.number)",
                                lines: ["Rf,hj \(number(hue.rf, 1))", "Rcs,hj \(number(hue.rcs, 1)) %",
                                        "Rhs,hj \(number(hue.rhs, 3))"])
                    }
            }
        }
        .chartYScale(domain: domain)
        .chartYAxisLabel(name)
        .chartSelection($selected) { proxy, x in proxy.value(atX: x, as: String.self).flatMap { Int($0) } }
        .accessibilityLabel(name)
        .accessibilityValue(hues.map { "Bin \($0.number) \(number($0[keyPath: value], digits))\(unit)" }
            .joined(separator: ", "))
    }
}

private struct SpectraChart: View {
    let result: Tm30Result
    @State private var selected: Int?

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
            if let selected, let point = result.spectrum.first(where: { Int($0.wavelength) == selected }) {
                RuleMark(x: .value("Wavelength", point.wavelength))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .annotation(position: .top, spacing: 0, overflowResolution: calloutFit) {
                        Callout(title: "\(number(point.wavelength, 0)) nm",
                                lines: ["Test \(number(point.test, 1))", "Reference \(number(point.reference, 1))"])
                    }
                PointMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.test))
                    .foregroundStyle(testColor)
                    .symbolSize(30)
                PointMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.reference))
                    .foregroundStyle(Color.primary)
                    .symbolSize(30)
            }
        }
        .chartForegroundStyleScale(["Test": testColor, "Reference": Color.primary])
        .chartXScale(domain: 380...780)
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("Relative power")
        .chartLegend(position: .top, alignment: .trailing)
        .chartSelection($selected) { proxy, x in proxy.value(atX: x, as: Double.self).map { Int($0.rounded()) } }
        .accessibilityLabel("Test and reference spectra from 380 to 780 nanometres at equal luminance")
    }
}

private struct SampleBars: View {
    let result: Tm30Result
    @State private var selected: Int?

    var body: some View {
        Chart {
            ForEach(result.samples) { sample in
                BarMark(x: .value("CES", sample.number), y: .value("Rf,CES", sample.rf), width: .automatic)
                    .foregroundStyle(Color(sample.color))
                    .opacity(selected == nil || selected == sample.number ? 1 : 0.4)
            }
            if let sample = result.samples.first(where: { $0.number == selected }) {
                RuleMark(x: .value("CES", sample.number))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: calloutFit) {
                        Callout(title: "CES \(sample.number)", lines: ["Rf,CES \(number(sample.rf, 1))"])
                    }
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: 0...100)
        .chartXAxis(.hidden)
        .chartXAxisLabel("CES 1–99")
        .chartYAxisLabel("Rf,CES")
        .chartSelection($selected) { proxy, x in
            proxy.value(atX: x, as: Double.self).map { Int($0.rounded()) }.flatMap { (1...99).contains($0) ? $0 : nil }
        }
        .accessibilityLabel("Fidelity of each of the 99 color evaluation samples")
    }
}

private struct CriBars: View {
    let result: Tm30Result
    @State private var selected: Int?

    // Narrower than this, a three-character value such as -12 runs into its neighbours.
    private let minimumLabelledWidth = 20.0
    private let axisWidth = 32.0

    var body: some View {
        GeometryReader { geometry in
            chart(labelled: (geometry.size.width - axisWidth) / Double(result.cri.count) >= minimumLabelledWidth)
        }
    }

    private func chart(labelled: Bool) -> some View {
        let lowest = result.cri.map(\.r).min() ?? 0
        return Chart {
            ForEach(result.cri) { sample in
                BarMark(x: .value("Test color sample", String(sample.number)), y: .value("Ri", sample.r))
                    .foregroundStyle(Color(sample.color))
                    .opacity(selected == nil || selected == sample.number ? 1 : 0.4)
            }
            if let sample = result.cri.first(where: { $0.number == selected }) {
                RuleMark(x: .value("Test color sample", String(sample.number)))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0, overflowResolution: calloutFit) {
                        Callout(title: "R\(sample.number) \(number(sample.r, 1))", lines: [sample.name])
                    }
            }
        }
        .chartYScale(domain: min(0, (lowest / 20).rounded(.down) * 20)...100)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel(collisionResolution: .disabled) {
                    if let sample = value.as(String.self).flatMap(Int.init).map({ result.cri[$0 - 1] }) {
                        VStack(spacing: 0) {
                            Text(String(sample.number)).foregroundStyle(.secondary)
                            if labelled {
                                Text(number(sample.r, 0)).fontWeight(.semibold).foregroundStyle(.primary)
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .fixedSize()
                    }
                }
            }
        }
        .chartYAxisLabel("Ri")
        .chartSelection($selected) { proxy, x in proxy.value(atX: x, as: String.self).flatMap { Int($0) } }
        .accessibilityLabel("CIE special color rendering indices R1 to R14")
        .accessibilityValue(result.cri.map { "R\($0.number) \(number($0.r, 0))" }.joined(separator: ", "))
    }
}

private struct IrradianceChart: View {
    let samples: [Sample]
    @State private var selected: Double?

    var body: some View {
        let peak = samples.map(\.irradiance).max() ?? 0
        let digits = peak > 0 ? max(0, 3 - Int(log10(peak).rounded(.down))) : 3
        Chart {
            ForEach(samples, id: \.wavelength) { sample in
                LineMark(x: .value("Wavelength", sample.wavelength), y: .value("Spectral irradiance", sample.irradiance))
            }
            if let sample = samples.first(where: { $0.wavelength == selected }) {
                RuleMark(x: .value("Wavelength", sample.wavelength))
                    .foregroundStyle(.secondary.opacity(0.5))
                    .annotation(position: .top, spacing: 0, overflowResolution: calloutFit) {
                        Callout(title: "\(number(sample.wavelength, 0)) nm",
                                lines: ["\(number(sample.irradiance, digits)) W m⁻² nm⁻¹"])
                    }
                PointMark(x: .value("Wavelength", sample.wavelength), y: .value("Spectral irradiance", sample.irradiance))
                    .symbolSize(30)
            }
        }
        .chartXScale(domain: (samples.first?.wavelength ?? 0)...(samples.last?.wavelength ?? 1))
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("W m⁻² nm⁻¹")
        .chartSelection($selected) { proxy, x in
            proxy.value(atX: x, as: Double.self).flatMap { wavelength in
                samples.min(by: { abs($0.wavelength - wavelength) < abs($1.wavelength - wavelength) })?.wavelength
            }
        }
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
    let tm30: Tm30Outcome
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

private struct MetricTile: View {
    let metric: Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(metric.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(metric.value)
                .font(.title2.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(metric.caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

struct MetricsBody: View {
    let metrics: MetricsOutcome
    let samples: [Sample]
    let regular: Bool

    var body: some View {
        if regular {
            GeometryReader { geometry in
                let columns = geometry.size.width >= 900 ? 5 : 3
                // A scroll view lays its content out at its ideal height, which holds the chart at its minimum
                // however tall the window is, so it is the fallback for when the tiles and that minimum do not fit.
                ViewThatFits(in: .vertical) {
                    content(columns: columns, chartHeight: nil)
                    ScrollView { content(columns: columns, chartHeight: 200) }
                }
            }
        } else {
            ScrollView { content(columns: 2, chartHeight: 260) }
        }
    }

    private func content(columns: Int, chartHeight: Double?) -> some View {
        VStack(alignment: .leading, spacing: spacing) {
            switch metrics {
            case .unavailable(let reason):
                UnavailableBanner(subject: "Light metrics", reason: reason)
            case .available(let result):
                let all = tiles(result)
                // A tile is as tall as its text, which a scaled-down value or a one-line caption makes
                // shorter, so each row stretches its tiles to one height.
                Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                    ForEach(Array(stride(from: 0, to: all.count, by: columns)), id: \.self) { start in
                        GridRow {
                            ForEach(all[start..<min(start + columns, all.count)]) { MetricTile(metric: $0) }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
                .frame(minHeight: chartHeight ?? 200, maxHeight: chartHeight ?? .infinity)
        }
    }

    // In five columns each row is one theme: light levels, color, then spectral effects.
    private func tiles(_ result: MetricsResult) -> [Metric] {
        let nominal = result.duv.map { abs($0) > 0.05 } ?? false
        return [
            Metric(name: "Illuminance", value: number(result.illuminance, 1) + " lx",
                   caption: "Light on a surface as the eye sees it"),
            Metric(name: "Melanopic EDI", value: number(result.melanopicEdi, 1) + " lx",
                   caption: "Daylight lux with the same circadian effect"),
            Metric(name: "Irradiance", value: number(result.irradiance, 3) + " W/m²",
                   caption: "Total power from \(number(result.minNm, 0)) to \(number(result.maxNm, 0)) nm"),
            Metric(name: "PPFD", value: number(result.ppfd, 2) + " µmol/m²/s",
                   caption: "Photons from 400 to 700 nm, for plant growth"),
            Metric(name: "PAR", value: number(result.par, 3) + " W/m²",
                   caption: "Power from 400 to 700 nm, for plant growth"),
            Metric(name: "CCT", value: result.cct.map { number($0, 0) + " K" } ?? "—",
                   caption: result.cct == nil ? "Defined from 1000 to 25000 K"
                       : nominal ? "Nominal only: too far from the blackbody colors"
                       : "Temperature of the blackbody with the nearest color"),
            Metric(name: "Duv", value: result.duv.map { number($0, 4) } ?? "—",
                   caption: "Off the blackbody colors: + greener, − pinker"),
            Metric(name: "x, y", value: number(result.x, 4) + ", " + number(result.y, 4),
                   caption: "CIE 1931 chromaticity"),
            Metric(name: "u′, v′", value: number(result.u, 4) + ", " + number(result.v, 4),
                   caption: "CIE 1976 UCS chromaticity"),
            Metric(name: "Dominant wavelength", value: result.dominantWavelength.map { number($0, 0) + " nm" } ?? "—",
                   caption: result.dominantWavelength == nil ? "None: the color is a purple"
                       : "Single wavelength that matches the hue"),
            Metric(name: "Peak wavelength", value: number(result.peakWavelength, 0) + " nm",
                   caption: "Where the spectral irradiance is highest"),
            Metric(name: "S/P ratio", value: number(result.spRatio, 2),
                   caption: "Night (rod) vision effect relative to day vision"),
            Metric(name: "Melanopic DER", value: number(result.melanopicDer, 3),
                   caption: "Circadian effect per lux relative to D65 daylight"),
            Metric(name: "Blue-light hazard EB", value: number(result.blueLightHazard, 4) + " W/m²",
                   caption: "Weighted for retinal blue-light hazard (IEC 62471)"),
            Metric(name: "Blue-light efficacy KB,v", value: number(result.blueLightEfficacy * 1000, 3) + " mW/lm",
                   caption: "Blue-light hazard per lumen of light")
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
            } else if let reason = Discovery.unsupportedReason {
                ContentUnavailableView("Not supported on this device", systemImage: "exclamationmark.triangle",
                                       description: Text(reason))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Waiting for a spectrum", systemImage: "waveform.path.ecg")
                } description: {
                    #if os(iOS)
                    if instrument.ports.isEmpty {
                        Text(instrument.noDeviceAdvice)
                        if let failure = instrument.driverSettingFailure {
                            Text("iPadOS did not say whether the driver is on: \(failure)")
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                    }
                    #endif
                }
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
                saved = try exporting.map { try Capture.save($0, to: directory) }
            } catch {
                if (error as NSError).code != NSUserCancelledError {
                    saveError = error.localizedDescription
                }
            }
        }
        .task {
            while !Task.isCancelled {
                instrument.connectIfReady()
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
        .onDisappear { instrument.stop() }
        #if os(iOS)
        // A task of its own, so that looking for the Y2 never waits for the system's answer.
        .task {
            while !Task.isCancelled {
                await instrument.refreshDriverSetting()
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                instrument.setForeground(true)
            case .background:
                instrument.setForeground(false)
                let task = UIApplication.shared.beginBackgroundTask(withName: "Stop the Y2", expirationHandler: nil)
                Task {
                    await Session.stopAll()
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
                    ForEach(instrument.ports, id: \.self) { Text(Instrument.portName($0)).tag($0) }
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
                .disabled(instrument.state == .stopping || Discovery.unsupportedReason != nil)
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
        "\(reading.device) · \(reading.samples.count) samples · \(reading.exposure.timeText) · \(reading.exposure.status.text)"
    }
}

#if DEBUG
func previewColor(_ hue: Double, _ saturation: Double, _ brightness: Double) -> RGB {
    func channel(_ offset: Double) -> UInt8 {
        let k = (offset + hue * 6).truncatingRemainder(dividingBy: 6)
        let value = brightness - brightness * saturation * max(0, min(k, 4 - k, 1))
        return UInt8((value * 255).rounded())
    }
    return RGB(red: channel(5), green: channel(3), blue: channel(1))
}

func previewResult() -> Tm30Result {
    let hues = (0..<16).map { index in
        let angle = (22.5 * Double(index) + 11.25) * .pi / 180
        let shift = 0.1 * sin(Double(index))
        return Hue(number: index + 1, rf: 80 + 10 * cos(Double(index)), rcs: 20 * sin(Double(index)),
                   rhs: 0.2 * cos(Double(index)),
                   reference: CIEPoint(x: cos(angle), y: sin(angle)),
                   test: CIEPoint(x: (1 + shift) * cos(angle), y: (1 + shift) * sin(angle)),
                   color: previewColor(Double(index) / 16, 0.7, 0.9))
    }
    let samples = (1...99).map { index in
        CesSample(number: index, rf: 60 + 35 * abs(sin(Double(index) / 9)),
                  color: previewColor(Double(index) / 99, 0.5, 0.8))
    }
    let cri = (1...14).map { index in
        CriSample(number: index, r: index == 9 ? -12 : 70 + 25 * abs(cos(Double(index))),
                  color: previewColor(Double(index) / 14, 0.5, 0.8))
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
