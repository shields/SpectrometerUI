// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Accessibility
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
    // Titles to use, longest first, where `title` does not fit beside `trailing`. A title on a line of its own
    // above `trailing` takes that line's height from the content, which a short panel cannot spare.
    var shorterTitles: [String] = []
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    private func heading(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                // A row's identity is its position, not its text: a row is rebuilt when its identity changes, and
                // `trailing` can be the control that changes the title.
                ForEach(Array(([title] + shorterTitles).enumerated()), id: \.offset) { _, text in
                    HStack(alignment: .firstTextBaseline) {
                        heading(text).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        trailing
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading(title)
                    trailing
                }
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(10)
        .modifier(PanelBackground())
    }
}

private struct PanelBackground: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if contrast == .increased { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary) }
            }
    }
}

/// A context menu that copies each of `items`, and the whole reading where an instrument is in the environment.
private struct CopyMenu: ViewModifier {
    let items: [(title: String, text: String)]
    @Environment(Instrument.self) private var instrument: Instrument?

    func body(content: Content) -> some View {
        content.contextMenu {
            ForEach(items, id: \.title) { item in
                Button(item.title) { Clipboard.copy(item.text) }
            }
            if let instrument {
                Divider()
                Button("Copy Reading") {
                    if let reading = instrument.reading { Clipboard.copy(readingText(reading), tabular: true) }
                }
            }
        }
    }
}

extension View {
    fileprivate func copyMenu(_ values: String...) -> some View {
        modifier(CopyMenu(items: values.map { ("Copy “\($0)”", $0) }))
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
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption.bold())
            ForEach(lines, id: \.self) { Text($0).font(.caption.monospacedDigit()) }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.background, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(contrast == .increased ? 1 : 0.4)))
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
        .fixedSize()
    }
}

#if os(iOS)
/// A one-finger drag that begins only when it is more horizontal than vertical, which leaves a vertical drag to the
/// scroll view that the view is in.
struct HorizontalPan: UIGestureRecognizerRepresentable {
    let onChange: (CGPoint) -> Void

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let converter: CoordinateSpaceConverter

        init(converter: CoordinateSpaceConverter) {
            self.converter = converter
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let velocity = converter.localVelocity else { return false }
            return abs(velocity.x) > abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(converter: converter) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .began || recognizer.state == .changed {
            onChange(context.converter.localLocation)
        }
    }
}
#endif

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
                    #if os(iOS)
                    .gesture(HorizontalPan { location in
                        // A finger that leaves the plot keeps the value nearest to it.
                        let x = min(max(location.x, plot.minX), plot.maxX)
                        if let value = resolve(proxy, x - plot.minX) {
                            selection = value
                            tappedX = x
                        }
                    })
                    #endif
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

// A callout that reaches past the plot area runs into the axis label, which is drawn over it. Keep
// accessibilityHidden(true) off a mark that carries a callout: on iPad it stops the annotation from being drawn.
@MainActor private var calloutFit: AnnotationOverflowResolution { .init(x: .fit(to: .plot), y: .fit(to: .plot)) }

private let calloutGap = 8.0

// A line chart's callout goes beside the rule, toward the middle of the plot, because one centered on the rule
// covers the points it describes.
private func calloutSide(_ x: Double, in domain: ClosedRange<Double>) -> AnnotationPosition {
    x < (domain.lowerBound + domain.upperBound) / 2 ? .topTrailing : .topLeading
}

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
                                .foregroundStyle(selected == nil || selected == hue.number ? Color.black : .primary)
                                .fixedSize()
                        }
                    }
                    .accessibilityLabel("Hue bin \(hue.number)")
                    .accessibilityValue(valueLabel(raw) + accessibilityUnit)
            }
            if showsZeroLine {
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(Color.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .accessibilityHidden(true)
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

    private let referenceStroke = StrokeStyle(lineWidth: 1.5, dash: [5, 3])
    private let domain = 380.0...780.0

    // The automatic legend shows each series' color alone, and the dashes tell the lines apart without color.
    private func legendEntry(_ name: String, _ color: Color, _ stroke: StrokeStyle) -> some View {
        HStack(spacing: 4) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 4))
                path.addLine(to: CGPoint(x: 22, y: 4))
            }
            .stroke(color, style: stroke)
            .frame(width: 22, height: 8)
            Text(name).font(.caption).foregroundStyle(Color.secondary)
        }
    }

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
                    .lineStyle(referenceStroke)
            }
            if let selected, let point = result.spectrum.first(where: { Int($0.wavelength) == selected }) {
                RuleMark(x: .value("Wavelength", point.wavelength))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .annotation(position: calloutSide(point.wavelength, in: domain), spacing: calloutGap,
                                overflowResolution: calloutFit) {
                        Callout(title: "\(number(point.wavelength, 0)) nm",
                                lines: ["Test \(number(point.test, 1))", "Reference \(number(point.reference, 1))"])
                    }
                PointMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.test))
                    .foregroundStyle(testColor)
                    .symbolSize(30)
                    .accessibilityHidden(true)
                PointMark(x: .value("Wavelength", point.wavelength), y: .value("Relative power", point.reference))
                    .foregroundStyle(Color.primary)
                    .symbolSize(30)
                    .accessibilityHidden(true)
            }
        }
        .chartForegroundStyleScale(["Test": testColor, "Reference": Color.primary])
        .chartXScale(domain: domain)
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("Relative power", position: .leading)
        .chartLegend(position: .top, alignment: .trailing) {
            HStack(spacing: 12) {
                legendEntry("Test", testColor, StrokeStyle(lineWidth: 2))
                legendEntry("Reference", .primary, referenceStroke)
            }
        }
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
        .accessibilityValue(result.samples.min { $0.rf < $1.rf }
            .map { "Lowest is CES \($0.number), \(number($0.rf, 0))" } ?? "")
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
                    .accessibilityLabel("R\(sample.number), \(sample.name)")
                    .accessibilityValue(number(sample.r, 0))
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
                            Text(String(sample.number)).foregroundStyle(Color.secondary)
                            if labeled {
                                Text(number(sample.r, 0)).fontWeight(.semibold).foregroundStyle(Color.primary)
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
        let domain = (samples.first?.wavelength ?? 0)...(samples.last?.wavelength ?? 1)
        Chart {
            ForEach(samples, id: \.wavelength) { sample in
                LineMark(x: .value("Wavelength", sample.wavelength), y: .value("Spectral irradiance", sample.irradiance))
            }
            if let sample = samples.first(where: { $0.wavelength == selected }) {
                RuleMark(x: .value("Wavelength", sample.wavelength))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .annotation(position: calloutSide(sample.wavelength, in: domain), spacing: calloutGap,
                                overflowResolution: calloutFit) {
                        Callout(title: "\(number(sample.wavelength, 0)) nm",
                                lines: ["\(number(sample.irradiance, digits)) W m⁻² nm⁻¹"])
                    }
                PointMark(x: .value("Wavelength", sample.wavelength), y: .value("Spectral irradiance", sample.irradiance))
                    .symbolSize(30)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: domain)
        .chartXAxisLabel("Wavelength (nm)")
        .chartYAxisLabel("W m⁻² nm⁻¹")
        .chartSelection($selected) { proxy, x in
            proxy.value(atX: x, as: Double.self).flatMap { wavelength in
                samples.min(by: { abs($0.wavelength - wavelength) < abs($1.wavelength - wavelength) })?.wavelength
            }
        }
        .accessibilityLabel("Live spectral irradiance")
        .accessibilityValue(samples.max { $0.irradiance < $1.irradiance }
            .map { "Peak at \(number($0.wavelength, 0)) nanometers" } ?? "")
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .leading), count: columns),
                  alignment: .leading, spacing: 6) {
            ForEach(scalarValues(result)) { item in
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Text(item.value).font(.title3.monospacedDigit().weight(.semibold))
                }
                .copyMenu(item.value)
                .accessibilityElement(children: .combine)
                .help(item.help)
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
        .copyMenu(intent.code)
        .accessibilityElement(children: .combine)
    }

    private func level(_ value: Int?, _ letter: String) -> String { value.map { "\(letter)\($0)" } ?? "none" }
}

private struct UnavailableBanner: View {
    let subject: String
    let reason: String

    var body: some View {
        Label {
            Text(reason).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.title3.bold())
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("\(subject) unavailable: \(reason)")
    }
}

enum SpectrumRange: String, CaseIterable, Identifiable {
    case tm30
    case full
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tm30: "TM-30 Range"
        case .full: "Full Measured"
        }
    }
}

struct ReportBody: View {
    let tm30: Tm30Outcome
    let samples: [Sample]
    let illuminance: Double?
    let regular: Bool
    @Binding var spectrumRange: SpectrumRange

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
                    + "\(number(samples.last?.wavelength ?? 0, 0)) nm",
              shorterTitles: spectrumRange == .tm30 ? ["Test and reference", "Spectra"]
                : ["Spectral irradiance", "Irradiance"]) {
            Picker("Spectrum range", selection: $spectrumRange) {
                ForEach(SpectrumRange.allCases) { Text($0.title).tag($0) }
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
                Text("\(second.label) \(second.value)")
                    .font(.callout.monospacedDigit())
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(metric.caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(PanelBackground())
        #if os(iOS)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 8))
        #endif
        .modifier(CopyMenu(items: copyItems))
        .accessibilityElement(children: .combine)
    }

    private var copyItems: [(title: String, text: String)] {
        guard metric.values.isEmpty else {
            return [("Copy \(metric.name)", metric.lines.joined(separator: "\n"))]
        }
        // The two values can be the same text, such as two dashes, and the menu identifies its items by their titles.
        var values = [metric.value]
        if let second = metric.second, second.value != metric.value { values.append(second.value) }
        return values.map { ("Copy “\($0)”", $0) }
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
                    ForEach(metricGroups(result), id: \.name) { group in
                        GridRow {
                            Text(group.name)
                                .font(.headline)
                                .accessibilityAddTraits(.isHeader)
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
}

enum ReportTab: String, CaseIterable, Identifiable {
    case colorRendition
    case metrics
    var id: String { rawValue }

    var title: String {
        switch self {
        case .colorRendition: "Color Rendition"
        case .metrics: "Metrics"
        }
    }
}

/// What VoiceOver is told about the session when it changes.
private struct SessionNews: Equatable {
    let error: String?
    let status: String
}

private struct ErrorRow: View {
    let message: String

    var body: some View {
        Label {
            Text(message).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        }
    }
}

@MainActor struct ReportView: View {
    @State private var instrument = Instrument()
    @State private var exporting: Reading?
    @State private var chooseFolder = false
    @State private var saved: URL?
    @State private var saveError: String?
    // A Mac window's scene storage is discarded when the window closes, which is one way to quit this app. The iPad
    // app keeps scene storage, because UserDefaults there needs an entry in the privacy manifest.
    #if os(macOS)
    @AppStorage("reportTab") private var tab = ReportTab.colorRendition
    @AppStorage("spectrumRange") private var spectrumRange = SpectrumRange.tm30
    #else
    @SceneStorage("reportTab") private var tab = ReportTab.colorRendition
    @SceneStorage("spectrumRange") private var spectrumRange = SpectrumRange.tm30
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    #if os(iOS)
    @Environment(\.openURL) private var openURL
    #endif

    private var regular: Bool { sizeClass != .compact }

    var body: some View {
        session(announcements(saveDialogs(
            content
                .padding(regular ? 20 : 12)
                .toolbar { toolbar }
                .environment(instrument)
                .focusedSceneValue(\.instrument, instrument)
                .focusedSceneValue(\.reportActions,
                                   ReportActions(tab: $tab, spectrumRange: $spectrumRange, saveCapture: beginSave,
                                                 isChoosingFolder: chooseFolder, savedCapture: saved)))))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: spacing) {
            statusRow
            if let error = instrument.error {
                ErrorRow(message: error)
            }
            if let reading = instrument.reading {
                if !regular { tabPicker }
                Group {
                    switch tab {
                    case .colorRendition:
                        ReportBody(tm30: reading.tm30, samples: reading.samples, illuminance: illuminance(reading),
                                   regular: regular, spectrumRange: $spectrumRange)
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
                waiting
            }
        }
    }

    private var waiting: some View {
        ContentUnavailableView {
            Label("Waiting for a spectrum", systemImage: "waveform.path.ecg")
        } description: {
            if let advice = instrument.waitingAdvice {
                Text(advice)
            }
            #if os(iOS)
            if instrument.isLookingForDevice, let failure = instrument.driverSettingFailure {
                Text("iPadOS did not say whether the driver is on: \(failure)")
                    .font(.footnote)
                    .textSelection(.enabled)
            }
            #endif
        } actions: {
            #if os(iOS)
            if instrument.offersDriverSettings, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // A wide window holds two segments and two buttons beside its title. A narrow one keeps the tabs in the content,
    // so that the buttons stay out of the toolbar's overflow menu.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if regular {
            ToolbarItem(placement: .principal) {
                tabPicker.disabled(instrument.reading == nil)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            // One button, so that keyboard focus and the VoiceOver cursor stay on it when its title changes.
            Button(instrument.canResume ? "Resume" : "Pause",
                   systemImage: instrument.canResume ? "play.fill" : "pause.fill") {
                if instrument.canResume { instrument.resume() } else { instrument.pause() }
            }
            .disabled(!instrument.canPauseOrResume)
            .help(instrument.canResume ? "Continue reading" : "Stop reading and keep the last reading on screen")
            Button("Save Capture…", systemImage: "square.and.arrow.down", action: beginSave)
                .disabled(instrument.reading == nil)
                .help("Save the displayed reading in a folder you choose")
        }
    }

    private func saveDialogs(_ view: some View) -> some View {
        view
            .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                defer { exporting = nil }
                saveError = nil
                do {
                    guard let directory = try result.get().first else { return }
                    let scoped = directory.startAccessingSecurityScopedResource()
                    defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
                    saved = nil
                    saved = try exporting.map { try Capture.save($0, to: directory) }
                } catch {
                    if (error as NSError).code != NSUserCancelledError {
                        saveError = error.localizedDescription
                    }
                }
            } onCancellation: {
                exporting = nil
            }
            .fileDialogConfirmationLabel("Save")
            .fileDialogMessage("Choose a folder. The capture gets a folder of its own under Captures in it.")
            .alert("The capture could not be saved.",
                   isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK") {}
            } message: {
                Text(saveError ?? "")
            }
    }

    private func announcements(_ view: some View) -> some View {
        view
            .onChange(of: SessionNews(error: instrument.error, status: instrument.status)) { old, new in
                // A new error is announced in place of the state it leaves the session in, and a session that is
                // stopping announces the state it stops in.
                if let error = new.error, error != old.error {
                    announce(error, urgent: true)
                } else if new.status != old.status, instrument.state != .stopping {
                    announce(new.status)
                }
            }
            .onChange(of: unavailableReason) { _, reason in
                if let reason { announce(reason) }
            }
            .onChange(of: saved) { _, saved in
                if let saved { announce("Capture saved to \(saved.lastPathComponent)") }
            }
    }

    private func session(_ view: some View) -> some View {
        view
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
            // A locked screen puts the app in the background, which stops the Y2.
            .onChange(of: instrument.isConnectingOrLive, initial: true) { _, busy in
                UIApplication.shared.isIdleTimerDisabled = busy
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

    // The layout follows the size class, not what fits, so that a text that changes with a reading never moves
    // the report between one row and two.
    @ViewBuilder private var statusRow: some View {
        if regular {
            HStack(spacing: spacing) {
                connection.layoutPriority(1)
                header.layoutPriority(1)
                Spacer(minLength: 0)
                savedCapture
            }
        } else {
            HStack(spacing: spacing) {
                connection.layoutPriority(1)
                Spacer(minLength: 0)
                savedCapture
            }
            header
        }
    }

    @ViewBuilder private var connection: some View {
        #if os(macOS)
        if instrument.needsPortChoice {
            Picker("Serial port", selection: Binding(get: { instrument.port }, set: { instrument.choose($0) })) {
                Text("Choose a Port").tag("")
                ForEach(instrument.ports, id: \.self) { Text(Instrument.portName($0)).tag($0) }
            }
            .fixedSize()
            .disabled(instrument.state != .disconnected)
            .help("To tell which port is the Y2's, unplug the Y2 and see which port leaves the list.")
        }
        #endif
        Text(instrument.status).foregroundStyle(.secondary).lineLimit(1).help(instrument.status)
    }

    @ViewBuilder private var header: some View {
        if let reading = instrument.reading { headerText(reading) }
    }

    @ViewBuilder private var savedCapture: some View {
        if let saved {
            Text("Saved \(saved.lastPathComponent)")
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(saved.path(percentEncoded: false))
            #if os(macOS)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([saved])
            }
            #endif
        }
    }

    private var tabPicker: some View {
        Picker("Report", selection: $tab) {
            ForEach(ReportTab.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var unavailableReason: String? {
        guard let reading = instrument.reading else { return nil }
        switch tab {
        case .colorRendition:
            if case .unavailable(let reason) = reading.tm30 { return reason }
        case .metrics:
            if case .unavailable(let reason) = reading.metrics { return reason }
        }
        return nil
    }

    private func beginSave() {
        guard let reading = instrument.reading, !chooseFolder else { return }
        exporting = reading
        chooseFolder = true
    }

    private func announce(_ message: String, urgent: Bool = false) {
        var announcement = AttributedString(message)
        if urgent { announcement.accessibilitySpeechAnnouncementPriority = .high }
        AccessibilityNotification.Announcement(announcement).post()
    }

    // The device ID is a text of its own, so that a selection in it outlives the readings that change the rest. Where
    // the header does not fit, the ID is the part that shortens, because the exposure is what a reading changes.
    private func headerText(_ reading: Reading) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(reading.device).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            Text(" · \(reading.samples.count) samples · \(reading.exposure.timeText) · \(reading.exposure.status.text)")
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.headline)
        .monospacedDigit()
    }

    private func illuminance(_ reading: Reading) -> Double? {
        if case .available(let result) = reading.metrics { result.illuminance } else { nil }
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
    ReportBody(tm30: .available(previewResult()), samples: previewSamples(), illuminance: 512, regular: true,
               spectrumRange: .constant(.tm30))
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
               samples: previewSamples(), illuminance: nil, regular: true, spectrumRange: .constant(.tm30))
        .padding()
        .frame(width: 1000, height: 600)
}
#endif
