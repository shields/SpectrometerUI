// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import UniformTypeIdentifiers
import Y2
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One of the values above the Color Rendition charts.
struct ScalarValue: Identifiable {
    let name: String
    let value: String
    let help: String
    var id: String { name }
}

func scalarValues(_ result: Tm30Result) -> [ScalarValue] {
    let first = result.hues[0]
    return [
        ScalarValue(name: "Rf", value: number(result.rf, 0),
                    help: "Fidelity index: how closely colors match the reference light, from 0 to 100"),
        ScalarValue(name: "Rg", value: number(result.rg, 0),
                    help: "Gamut index: average saturation against the reference light, where 100 is equal"),
        ScalarValue(name: "CCT", value: number(result.cct, 0) + " K", help: "Correlated color temperature"),
        ScalarValue(name: "Duv", value: number(result.duv, 4),
                    help: "Distance from the blackbody locus: positive is greener, negative is pinker"),
        ScalarValue(name: "Rf,h1 (red bin 1)", value: number(first.rf, 0),
                    help: "Fidelity in hue-angle bin 1, the reds"),
        ScalarValue(name: "Rcs,h1 (red bin 1)", value: number(first.rcs, 0) + "%",
                    help: "Chroma shift in hue-angle bin 1, the reds: positive is more saturated"),
        ScalarValue(name: "CRI Ra (CIE 13.3-1995)", value: number(result.ra, 0),
                    help: "General color rendering index: the mean of R1 to R8"),
        ScalarValue(name: "R9 (CIE 13.3-1995)", value: number(result.r9, 0),
                    help: "Special color rendering index for a saturated red, which Ra leaves out")
    ]
}

/// One tile of the Metrics tab: a single value, or several labeled values, with an optional second value below.
struct Metric: Identifiable {
    let name: String
    var value = ""
    var second: (label: String, value: String)?
    var values: [(label: String, value: String)] = []
    let caption: String
    var id: String { name }

    /// The tile as lines of a name, a tab and a value.
    var lines: [String] {
        (values.isEmpty ? ["\(name)\t\(value)"] : values.map { "\(name), \($0.label)\t\($0.value)" })
            + (second.map { ["\($0.label)\t\($0.value)"] } ?? [])
    }
}

struct MetricGroup {
    let name: String
    let tiles: [Metric]
}

func metricGroups(_ result: MetricsResult) -> [MetricGroup] {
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
                   second: ("Duv", result.duv.map { number($0, 4) } ?? "—"),
                   caption: !visible ? needsVisible
                       : result.cct == nil ? "Defined from 1000 to 25000 K"
                       : nominal ? "Nominal only: too far from the blackbody colors"
                       : "Temperature of the blackbody with the nearest color"),
            Metric(name: "x, y", value: chromaticity(result.x, result.y),
                   caption: visible ? "CIE 1931 chromaticity" : needsVisible),
            Metric(name: "u′, v′", value: chromaticity(result.u, result.v),
                   caption: visible ? "CIE 1976 UCS chromaticity" : needsVisible),
            Metric(name: "Peak wavelength", value: number(result.peakWavelength, 0) + " nm",
                   second: ("Dominant", dominant),
                   caption: visible ? "Where the spectral irradiance is highest"
                       : "Dominant needs a spectrum from 380 to 780 nm")
        ]),
        MetricGroup(name: "Non-visual (CIE S 026)", tiles: [
            Metric(name: "Melanopic EDI", value: result.melanopicEdi.map { significant($0) + " lx" } ?? "—",
                   second: ("DER", ratio(result.melanopicDer)),
                   caption: visible ? "Daylight-equivalent lux for melanopsin, at the sensor" : needsVisible),
            Metric(name: "Cone EDIs (lx)",
                   values: [("S", lux(result.sConeEdi)), ("M", lux(result.mConeEdi)), ("L", lux(result.lConeEdi))],
                   caption: visible ? "Daylight-equivalent lux for each cone type, at the sensor" : needsVisible),
            Metric(name: "Rods", value: result.rhodopicEdi.map { significant($0) + " lx" } ?? "—",
                   second: ("S/P ratio", ratio(result.spRatio)),
                   caption: visible ? "Rhodopic EDI: daylight-equivalent lux for rods, at the sensor" : needsVisible)
        ]),
        MetricGroup(name: "Plants", tiles: [
            Metric(name: "PPFD", value: result.ppfd.map { significant($0) + " µmol/m²/s" } ?? "—",
                   second: ("PAR", result.par.map { significant($0) + " W/m²" } ?? "—"),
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

/// The reading's values as the two tabs show them, one line each of a name, a tab and a value, so that a
/// spreadsheet pastes them into two columns.
func readingText(_ reading: Reading) -> String {
    var lines = [
        "Device\t\(reading.device)",
        "Measured\t\(reading.capturedAt.formatted(.iso8601))",
        "Exposure\t\(reading.exposure.timeText)",
        "Exposure status\t\(reading.exposure.status.text)",
        "",
        ReportTab.colorRendition.title
    ]
    switch reading.tm30 {
    case .unavailable(let reason):
        lines.append("Unavailable\t\(reason)")
    case .available(let result):
        lines += scalarValues(result).map { "\($0.name)\t\($0.value)" }
        lines.append("Design intent\t\(result.designIntent.code)")
    }
    switch reading.metrics {
    case .unavailable(let reason):
        lines += ["", ReportTab.metrics.title, "Unavailable\t\(reason)"]
    case .available(let result):
        for group in metricGroups(result) {
            lines += ["", group.name] + group.tiles.flatMap(\.lines)
        }
    }
    return lines.joined(separator: "\n") + "\n"
}

/// The measured spectrum as a table of wavelength and spectral irradiance, with a header row. The numbers use the
/// user's decimal separator, so that a spreadsheet pastes them as numbers.
func spectrumText(_ reading: Reading) -> String {
    let format = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...6)).grouping(.never)
    return "Wavelength (nm)\tSpectral irradiance (W m⁻² nm⁻¹)\n"
        + reading.samples.map { "\($0.wavelength.formatted(format))\t\($0.irradiance.formatted(format))\n" }.joined()
}

@MainActor enum Clipboard {
    /// Puts text on the general pasteboard. Tabular text is also offered as tab-separated values, which a
    /// spreadsheet pastes into cells.
    static func copy(_ text: String, tabular: Bool = false) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if tabular { pasteboard.setString(text, forType: .tabularText) }
        pasteboard.setString(text, forType: .string)
        #else
        var item = [UTType.utf8PlainText.identifier: text]
        if tabular { item[UTType.utf8TabSeparatedText.identifier] = text }
        UIPasteboard.general.setItems([item])
        #endif
    }
}
