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

private struct Panel<Trailing: View, Content: View>: View {
    let title: String
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    private var heading: some View { Text(title).font(.subheadline.weight(.semibold)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    heading.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    trailing
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    trailing
                }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

extension Panel where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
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
    let title: String
    let domain: ClosedRange<Double>
    let tickStep: Double
    let tickLabel: (Double) -> String
    let valueLabel: (Double) -> String
    // The caption of the row of values above the plot, such as "Rcs (%) =".
    let valueCaption: String
    var accessibilityUnit = ""
    var showsZeroLine = false
    var showsCounts = false
    @State private var selected: Int?

    private let axisWidth = 48.0
    fileprivate let rowFont = Font.system(size: 7.5).monospacedDigit()
    // The height of the axis, its title and the chart title, which the plot area does not get.
    private let chromeHeight = 56.0
    private let rowHeight = 11.0
    private let minimumTickSpacing = 14.0

    fileprivate func textWidth(_ text: String) -> Double {
        text.reduce(0) { $0 + ($1.isNumber ? 4.6 : $1 == "-" ? 3.2 : $1 == "." ? 2.4 : 6.5) }
    }

    private var captionWidth: Double { textWidth(valueCaption) + 6 }

    var body: some View {
        GeometryReader { geometry in
            let slot = (geometry.size.width - axisWidth - captionWidth) / Double(hues.count)
            let widest = hues.map { textWidth(valueLabel($0[keyPath: value])) }.max() ?? 0
            let valueStride = slot >= widest ? 1 : slot * 2 >= widest ? 2 : nil
            let rows = (showsCounts ? 1 : 0) + (valueStride == nil ? 0 : 1)
            let plotHeight = geometry.size.height - chromeHeight - Double(rows) * rowHeight
            let steps = (domain.upperBound - domain.lowerBound) / tickStep
            let spacing = plotHeight / steps
            chart(slot: slot, valueStride: valueStride,
                  ticks: spacing >= minimumTickSpacing ? ticks(step: tickStep)
                    : spacing * 2 >= minimumTickSpacing ? ticks(step: tickStep * 2) : limitTicks)
        }
    }

    private func binLabels(every stride: Int) -> [String] {
        Swift.stride(from: 0, to: hues.count, by: stride).map { String(hues[$0].number) }
    }

    private var limitTicks: [Double] { [domain.lowerBound, (domain.lowerBound + domain.upperBound) / 2, domain.upperBound] }

    private func ticks(step: Double) -> [Double] {
        let first = Int((domain.lowerBound / step - 1e-9).rounded(.up))
        let last = Int((domain.upperBound / step + 1e-9).rounded(.down))
        return (first...last).map { Double($0) * step }
    }

    private func chart(slot: Double, valueStride: Int?, ticks: [Double]) -> some View {
        Chart {
            ForEach(hues) { hue in
                let raw = hue[keyPath: value]
                let clamped = min(max(raw, domain.lowerBound), domain.upperBound)
                // Charts draws a bar past the plot area when its value is outside the scale's domain.
                BarMark(x: .value("Hue bin", String(hue.number)), y: .value(title, clamped))
                    .foregroundStyle(Color(hue.barColor))
                    .opacity(selected == nil || selected == hue.number ? 1 : 0.4)
                    .annotation(position: .overlay, alignment: raw >= 0 ? .top : .bottom, spacing: 1) {
                        if clamped != raw {
                            Image(systemName: raw > 0 ? "chevron.up" : "chevron.down")
                                .font(.caption2.bold())
                                .foregroundStyle(.black)
                                .fixedSize()
                        }
                    }
            }
            if showsZeroLine {
                RuleMark(y: .value("Zero", 0)).foregroundStyle(.primary).lineStyle(StrokeStyle(lineWidth: 1))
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
        .chartYAxis {
            AxisMarks(values: ticks) { value in
                AxisTick()
                AxisValueLabel { if let tick = value.as(Double.self) { Text(tickLabel(tick)) } }
            }
        }
        .chartXAxis {
            AxisMarks(values: binLabels(every: slot >= 14 ? 1 : 2)) { value in
                AxisTick()
                AxisValueLabel(collisionResolution: .disabled) {
                    if let bin = value.as(String.self) { Text(bin).font(.system(size: 9)).fixedSize() }
                }
            }
            if showsCounts || valueStride != nil {
                AxisMarks(position: .top) { value in
                    AxisValueLabel(collisionResolution: .disabled) {
                        if let number = value.as(String.self).flatMap(Int.init),
                           let hue = hues.first(where: { $0.number == number }) {
                            labelRows(hue, isFirst: number == hues.first?.number, slot: slot, valueStride: valueStride)
                        }
                    }
                }
            }
        }
        .chartYAxisLabel(title)
        .chartXAxisLabel("Hue-Angle Bin (j)")
        .padding(.leading, captionWidth)
        .chartSelection($selected) { proxy, x in proxy.value(atX: x, as: String.self).flatMap { Int($0) } }
        .accessibilityLabel(title)
        .accessibilityValue(hues.map { "Bin \($0.number) \(valueLabel($0[keyPath: value]))\(accessibilityUnit)" }
            .joined(separator: ", "))
    }
}

extension HueBars {
    @ViewBuilder fileprivate func labelRows(_ hue: Hue, isFirst: Bool, slot: Double, valueStride: Int?) -> some View {
        VStack(spacing: 1) {
            if showsCounts { row("\(hue.count)", caption: isFirst ? "m =" : nil, slot: slot) }
            if let valueStride {
                let shown = (hues.firstIndex { $0.number == hue.number } ?? 0) % valueStride == 0
                row(shown ? valueLabel(hue[keyPath: value]) : "", caption: isFirst ? valueCaption : nil, slot: slot)
            }
        }
    }

    // A caption's trailing edge sits a few points left of the plot, which is half a slot left of the first label.
    fileprivate func row(_ text: String, caption: String?, slot: Double) -> some View {
        Text(text)
            .font(rowFont)
            .fixedSize()
            .frame(height: rowHeight)
            .overlay {
                if let caption {
                    Text(caption).font(rowFont).fixedSize().offset(x: -(slot / 2 + 4 + textWidth(caption) / 2))
                }
            }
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
        .chartYAxisLabel("Relative power", position: .leading)
        .chartLegend(position: .top, alignment: .trailing)
        .chartSelection($selected) { proxy, x in proxy.value(atX: x, as: Double.self).map { Int($0.rounded()) } }
        .accessibilityLabel("Test and reference spectra from 380 to 780 nanometers at equal luminance")
    }
}

private struct SampleBars: View {
    let result: Tm30Result
    @State private var selected: Int?

    private let axisWidth = 48.0
    // A rotated "CES01" label is about 11 pt wide.
    private let labelWidth = 11.0

    var body: some View {
        GeometryReader { geometry in
            let slot = (geometry.size.width - axisWidth) / 100
            chart(labelStride: slot * 3 >= labelWidth ? 3 : slot * 6 >= labelWidth ? 6 : nil)
        }
    }

    private func chart(labelStride: Int?) -> some View {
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
        .chartXAxis {
            AxisMarks(values: labelStride.map { Array(stride(from: 1, through: 97, by: $0)) } ?? []) { value in
                AxisTick()
                AxisValueLabel(orientation: .vertical) {
                    if let number = value.as(Int.self) {
                        Text("CES" + (number < 10 ? "0" : "") + String(number)).font(.caption2.monospacedDigit())
                    }
                }
            }
        }
        .chartXAxisLabel("Color Evaluation Sample")
        .chartYAxisLabel("Color Sample Fidelity (Rf,CESi)")
        .chartSelection($selected) { proxy, x in
            proxy.value(atX: x, as: Double.self).map { Int($0.rounded()) }.flatMap { (1...99).contains($0) ? $0 : nil }
        }
        .accessibilityLabel("Fidelity of each of the 99 color evaluation samples")
    }
}

private struct CriBars: View {
    let result: Tm30Result
    @State private var selected: Int?

    // Narrower than this, a three-character value such as -12 runs into its neighbors.
    private let minimumLabeledWidth = 20.0
    private let axisWidth = 32.0

    var body: some View {
        GeometryReader { geometry in
            chart(labeled: (geometry.size.width - axisWidth) / Double(result.cri.count) >= minimumLabeledWidth)
        }
    }

    private func chart(labeled: Bool) -> some View {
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
                            if labeled {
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
                    + "Rf,h1 \(number(result.hues[0].rf, 0)), Rcs,h1 \(number(result.hues[0].rcs, 0)) percent, "
                    + "CCT \(number(result.cct, 0)) kelvin, Duv \(number(result.duv, 4)), "
                    + "design intent \(result.designIntent.code)")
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
            ("Rf,h1 (red bin 1)", number(first.rf, 0)), ("Rcs,h1 (red bin 1)", number(first.rcs, 0) + "%"),
            ("CRI Ra (CIE 13.3-1995)", number(result.ra, 0)), ("R9 (CIE 13.3-1995)", number(result.r9, 0))
        ]
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .leading), count: columns),
                  alignment: .leading, spacing: 6) {
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.0).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text(item.1).font(.title3.monospacedDigit().weight(.semibold))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct DesignIntentRow: View {
    let intent: DesignIntent
    let illuminance: Double?

    private static let lowest = 200.0
    private static let highest = 700.0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: spacing) {
                Text(intent.code).font(.title2.monospaced().weight(.bold))
                Text("Preference \(level(intent.preference, "P"))  ·  Vividness \(level(intent.vividness, "V"))  ·  "
                    + "Fidelity \(level(intent.fidelity, "F"))")
                    .font(.callout)
                Spacer(minLength: 0)
            }
            Text("ANSI/IES TM-30-24 Table E-1. Assumes a space with objects of many hues at about 200–700 lx "
                + "average illuminance.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let illuminance, illuminance < Self.lowest || illuminance > Self.highest {
                Text("This reading is \(significant(illuminance)) lx: treat the levels as informative.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func level(_ value: Int?, _ letter: String) -> String { value.map { "\(letter)\($0)" } ?? "none" }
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

private enum SpectrumRange: String, CaseIterable, Identifiable {
    case tm30 = "TM-30 range"
    case full = "Full measured"
    var id: String { rawValue }
}

struct ReportBody: View {
    let tm30: Tm30Outcome
    let samples: [Sample]
    let illuminance: Double?
    let regular: Bool
    @State private var spectrumRange = SpectrumRange.tm30

    var body: some View {
        if regular {
            GeometryReader { outer in
                VStack(alignment: .leading, spacing: spacing) {
                    if case .available(let result) = tm30 {
                        ScalarStrip(result: result, columns: outer.size.width >= 1100 ? 8 : 4)
                        DesignIntentRow(intent: result.designIntent, illuminance: illuminance)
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
                let top = min(size.width * 0.5, size.height * 0.45)
                VStack(spacing: spacing) {
                    HStack(spacing: spacing) {
                        ColorVectorPanel(result: result)
                            .frame(width: top)
                        VStack(spacing: spacing) {
                            // The spectra chart's legend, axis titles and range control take more of its height than
                            // the CRI chart's labels do.
                            spectraPanel(result)
                                .frame(height: max(0, (top - spacing) * 0.6))
                            criPanel(result)
                        }
                    }
                    .frame(height: top)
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
                ScalarStrip(result: result, columns: 2)
                DesignIntentRow(intent: result.designIntent, illuminance: illuminance)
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
        Panel(title: spectrumRange == .tm30 ? "Test and reference, 380–780 nm, equal luminance"
                : "Measured spectral irradiance, \(number(samples.first?.wavelength ?? 0, 0))–"
                    + "\(number(samples.last?.wavelength ?? 0, 0)) nm") {
            Picker("Spectrum range", selection: $spectrumRange) {
                ForEach(SpectrumRange.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        } content: {
            switch spectrumRange {
            case .tm30: SpectraChart(result: result)
            case .full: IrradianceChart(samples: samples)
            }
        }
    }

    private func criPanel(_ result: Tm30Result) -> some View {
        Panel(title: "CIE 13.3-1995 (CRI) R1–R14 (Ra \(number(result.ra, 0)))") { CriBars(result: result) }
    }

    private func fidelityPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local color fidelity") {
            HueBars(hues: result.hues, value: \.rf, title: "Local Color Fidelity (Rf,hj)", domain: 0...100,
                    tickStep: 20, tickLabel: { number($0, 0) }, valueLabel: { number($0, 0) }, valueCaption: "Rf =")
        }
    }

    private func chromaPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local chroma shift") {
            HueBars(hues: result.hues, value: \.rcs, title: "Local Chroma Shift (Rcs,hj)", domain: -40...40,
                    tickStep: 10, tickLabel: { number($0, 0) + "%" }, valueLabel: { number($0, 0) }, valueCaption: "Rcs (%) =",
                    accessibilityUnit: " percent", showsZeroLine: true, showsCounts: true)
        }
    }

    private func huePanel(_ result: Tm30Result) -> some View {
        Panel(title: "Local hue shift") {
            HueBars(hues: result.hues, value: \.rhs, title: "Local Hue Shift (Rhs,hj)", domain: -0.5...0.5,
                    tickStep: 0.1, tickLabel: { number($0, 1) }, valueLabel: { number($0, 2) }, valueCaption: "Rhs =",
                    showsZeroLine: true, showsCounts: true)
        }
    }

    private func samplesPanel(_ result: Tm30Result) -> some View {
        Panel(title: "Fidelity by sample Rf,CES") { SampleBars(result: result) }
    }
}

private struct Metric: Identifiable {
    let name: String
    var value = ""
    var second: String?
    var values: [(label: String, value: String)] = []
    let caption: String
    var id: String { name }
}

private struct MetricGroup {
    let name: String
    let tiles: [Metric]
}

private struct MetricTile: View {
    let metric: Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(metric.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if metric.values.isEmpty {
                Text(metric.value)
                    .font(.title2.monospacedDigit().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { ForEach(metric.values, id: \.label) { labeled($0) } }
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                        ForEach(Array(stride(from: 0, to: metric.values.count, by: 2)), id: \.self) { start in
                            GridRow {
                                ForEach(metric.values[start..<min(start + 2, metric.values.count)], id: \.label) {
                                    labeled($0)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) { ForEach(metric.values, id: \.label) { labeled($0) } }
                }
            }
            if let second = metric.second {
                Text(second).font(.callout.monospacedDigit()).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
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

    private func labeled(_ item: (label: String, value: String)) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(item.value).font(.title3.monospacedDigit().weight(.semibold)).lineLimit(1)
        }
        .fixedSize()
    }
}

struct MetricsBody: View {
    let metrics: MetricsOutcome
    let samples: [Sample]
    let regular: Bool

    var body: some View {
        if regular {
            GeometryReader { geometry in
                let columns = geometry.size.width >= 900 ? 5 : geometry.size.width >= 700 ? 4 : 3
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
                // A tile is as tall as its text, which a scaled-down value or a one-line caption makes
                // shorter, so each row stretches its tiles to one height.
                Grid(horizontalSpacing: spacing, verticalSpacing: spacing) {
                    ForEach(groups(result), id: \.name) { group in
                        GridRow {
                            Text(group.name)
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .gridCellColumns(columns)
                        }
                        let rows = Self.spans(count: group.tiles.count, columns: columns)
                        ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, spans in
                            let first = rows[..<rowIndex].reduce(0) { $0 + $1.count }
                            GridRow {
                                ForEach(Array(spans.enumerated()), id: \.offset) { offset, span in
                                    MetricTile(metric: group.tiles[first + offset]).gridCellColumns(span)
                                }
                            }
                        }
                    }
                    // Gives the grid `columns` columns of equal width whatever the spans of the tiles.
                    GridRow {
                        ForEach(0..<columns, id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Panel(title: "Spectral irradiance") { IrradianceChart(samples: samples) }
                .frame(minHeight: chartHeight ?? 200, maxHeight: chartHeight ?? .infinity)
        }
    }

    // The tiles of a group fill ceil(count / columns) rows, earlier rows holding the extra tile, and the
    // tiles of a row widen to fill `columns` columns, the wider ones first, so no cell is empty.
    static func spans(count: Int, columns: Int) -> [[Int]] {
        guard count > 0 else { return [] }
        let rows = (count + columns - 1) / columns
        let base = count / rows
        let extra = count % rows
        return (0..<rows).map { row in
            let tiles = base + (row < extra ? 1 : 0)
            return (0..<tiles).map { columns / tiles + ($0 < columns % tiles ? 1 : 0) }
        }
    }

    private func groups(_ result: MetricsResult) -> [MetricGroup] {
        let nominal = result.duv.map { abs($0) > 0.05 } ?? false
        let visible = result.coversVisible
        let needsVisible = "Needs a spectrum from 380 to 780 nm"
        func lux(_ value: Double?) -> String { value.map { significant($0) } ?? "—" }
        func ratio(_ value: Double?) -> String { value.map { significant($0) } ?? "—" }
        func chromaticity(_ first: Double?, _ second: Double?) -> String {
            guard let first, let second else { return "—" }
            return number(first, 4) + ", " + number(second, 4)
        }
        let dominant = result.dominantWavelength.map { number($0, 0) + " nm" }
            ?? (visible ? "none: the color is a purple" : "—")
        return [
            MetricGroup(name: "Light level", tiles: [
                Metric(name: "Illuminance", value: result.illuminance.map { significant($0) + " lx" } ?? "—",
                       caption: visible ? "Light on a surface as the eye sees it" : needsVisible),
                Metric(name: "Irradiance", value: significant(result.irradiance) + " W/m²",
                       caption: "Power from \(number(result.minNm, 0)) to \(number(result.maxNm, 0)) nm")
            ]),
            MetricGroup(name: "Color", tiles: [
                Metric(name: "CCT", value: result.cct.map { number($0, 0) + " K" } ?? "—",
                       second: "Duv " + (result.duv.map { number($0, 4) } ?? "—"),
                       caption: !visible ? needsVisible
                           : result.cct == nil ? "Defined from 1000 to 25000 K"
                           : nominal ? "Nominal only: too far from the blackbody colors"
                           : "Temperature of the blackbody with the nearest color"),
                Metric(name: "x, y", value: chromaticity(result.x, result.y),
                       caption: visible ? "CIE 1931 chromaticity" : needsVisible),
                Metric(name: "u′, v′", value: chromaticity(result.u, result.v),
                       caption: visible ? "CIE 1976 UCS chromaticity" : needsVisible),
                Metric(name: "Peak wavelength", value: number(result.peakWavelength, 0) + " nm",
                       second: "Dominant " + dominant,
                       caption: visible ? "Where the spectral irradiance is highest"
                           : "Dominant needs a spectrum from 380 to 780 nm")
            ]),
            MetricGroup(name: "Non-visual (CIE S 026)", tiles: [
                Metric(name: "Melanopic EDI", value: result.melanopicEdi.map { significant($0) + " lx" } ?? "—",
                       second: "DER " + ratio(result.melanopicDer),
                       caption: visible ? "Daylight-equivalent lux for melanopsin, at the sensor" : needsVisible),
                Metric(name: "Cone EDIs (lx)",
                       values: [("S", lux(result.sConeEdi)), ("M", lux(result.mConeEdi)), ("L", lux(result.lConeEdi))],
                       caption: visible ? "Daylight-equivalent lux for each cone type, at the sensor" : needsVisible),
                Metric(name: "Rods", value: result.rhodopicEdi.map { significant($0) + " lx" } ?? "—",
                       second: "S/P ratio " + ratio(result.spRatio),
                       caption: visible ? "Rhodopic EDI: daylight-equivalent lux for rods, at the sensor" : needsVisible)
            ]),
            MetricGroup(name: "Plants", tiles: [
                Metric(name: "PPFD", value: result.ppfd.map { significant($0) + " µmol/m²/s" } ?? "—",
                       second: "PAR " + (result.par.map { significant($0) + " W/m²" } ?? "—"),
                       caption: "400–700 nm (ANSI/ASABE S640)"),
                Metric(name: "Photon bands (µmol/m²/s)",
                       values: [("Blue 400–500", result.blueFlux.map { significant($0) } ?? "—"),
                                ("Green 500–600", result.greenFlux.map { significant($0) } ?? "—"),
                                ("Red 600–700", result.redFlux.map { significant($0) } ?? "—"),
                                ("Far-red 700–800", result.farRedFlux.map { significant($0) } ?? "—")],
                       caption: "Band edges in nm (ANSI/ASABE S640)")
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
                        ReportBody(tm30: reading.tm30, samples: reading.samples, illuminance: illuminance(reading),
                                   regular: regular)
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

    private func illuminance(_ reading: Reading) -> Double? {
        if case .available(let result) = reading.metrics { result.illuminance } else { nil }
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
                   count: 6, barColor: previewColor(Double(index) / 16, 0.7, 0.9),
                   vectorColor: previewColor(Double(index) / 16, 0.8, 0.9))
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
                      designIntent: DesignIntent(preference: 2, vividness: nil, fidelity: 3),
                      hues: hues, samples: samples, cri: cri, spectrum: spectrum)
}

func previewMetrics() -> MetricsResult {
    MetricsResult(irradiance: 1.874, minNm: 340, maxNm: 1000, peakWavelength: 451, coversVisible: true,
                  illuminance: 512.3, x: 0.3805, y: 0.3768, u: 0.2253, v: 0.5020, cct: 4000, duv: 0.0021, dominantWavelength: 582,
                  spRatio: 1.52, sConeEdi: 223.0, mConeEdi: 468.4, lConeEdi: 540.2, rhodopicEdi: 316.7,
                  melanopicEdi: 301.6, melanopicDer: 0.589, par: 1.523, ppfd: 7.12,
                  blueFlux: 1.9, greenFlux: 2.6, redFlux: 2.62, farRedFlux: 1.1)
}

func previewSamples() -> [Sample] {
    (340...1000).map { nm in Sample(wavelength: Double(nm), irradiance: Double(nm - 340) / 4e5) }
}

#Preview("Regular") {
    ReportBody(tm30: .available(previewResult()), samples: previewSamples(), illuminance: 512, regular: true)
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
               samples: previewSamples(), illuminance: nil, regular: true)
        .padding()
        .frame(width: 1000, height: 600)
}
#endif
