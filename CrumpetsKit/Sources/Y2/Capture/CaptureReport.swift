// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The self-contained report.html of a capture: inline SVG, no scripts, no external references.
enum CaptureReport {
    private typealias F = CaptureFormat

    private static func point(_ x: Double, _ y: Double) -> String {
        F.fixed(x, 3) + "," + F.fixed(y, 3) + " "
    }

    private static func figure(_ caption: String, _ label: String, _ svg: String) -> String {
        "<figure role='img' aria-label='\(label)'>\(svg)<figcaption>\(caption)</figcaption></figure>"
    }

    private static func item(_ name: String, _ value: String) -> String {
        "<div><dt>\(name)</dt><dd>\(value)</dd></div>"
    }

    static func exposureModeName(_ mode: Exposure.Mode) -> String {
        switch mode {
        case .unknown: ""
        case .manual: "manual"
        case .automatic: "automatic"
        }
    }

    static func exposureStatusName(_ status: Exposure.Status) -> String {
        switch status {
        case .normal: "NORMAL"
        case .under: "UNDER"
        case .over: "OVER"
        case .unknown: "unknown"
        }
    }

    static let cvgSide = 320.0
    private static let cvgLeft = 10.0
    private static let cvgTop = 40.0
    private static let cvgWidth = 340.0
    private static let cvgHeight = 394.0
    private static let cvgScale = cvgSide / 3.0

    /// A point of the color vector graphic in SVG points; the plot spans -1.5 to 1.5 on both axes.
    static func cvgPoint(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        (cvgLeft + cvgScale * (x + 1.5), cvgTop + cvgScale * (1.5 - y))
    }

    private static let wash = "#ffffff"

    private static func smoothClosedPath(_ points: [(x: Double, y: Double)]) -> String {
        let n = points.count
        var path = "M\(F.num(points[0].x, 2)),\(F.num(points[0].y, 2))"
        for i in 0..<n {
            let p0 = points[(i + n - 1) % n], p1 = points[i], p2 = points[(i + 1) % n], p3 = points[(i + 2) % n]
            path +=
                "C\(F.num(p1.x + (p2.x - p0.x) / 6, 2)),\(F.num(p1.y + (p2.y - p0.y) / 6, 2)) \(F.num(p2.x - (p3.x - p1.x) / 6, 2)),\(F.num(p2.y - (p3.y - p1.y) / 6, 2)) \(F.num(p2.x, 2)),\(F.num(p2.y, 2))"
        }
        return path + "Z"
    }

    private static func svgCvg(_ report: Tm30Result) -> String {
        let centerX = cvgPoint(0, 0).x, centerY = cvgPoint(0, 0).y
        let binCount = report.hues.count
        let step = 2.0
        let wedgeCount = Int(360 / step)
        let reach = 2.2
        var svg =
            "<svg class='cvg' viewBox='0 0 \(F.num(cvgWidth, 0)) \(F.num(cvgHeight, 0))' width='\(F.num(cvgWidth, 0))pt' height='\(F.num(cvgHeight, 0))pt' font-family='system-ui, sans-serif' fill='#222'>"
        svg +=
            "<defs><clipPath id='cvg-clip'><rect x='\(F.num(cvgLeft, 0))' y='\(F.num(cvgTop, 0))' width='\(F.num(cvgSide, 0))' height='\(F.num(cvgSide, 0))'/></clipPath>"
            + "<radialGradient id='cvg-wash' gradientUnits='userSpaceOnUse' cx='\(F.num(centerX, 2))' cy='\(F.num(centerY, 2))' r='\(F.num(2.12 * cvgScale, 2))'>"
            + "<stop offset='0' stop-color='\(wash)' stop-opacity='1'/><stop offset='0.1' stop-color='\(wash)' stop-opacity='0.95'/>"
            + "<stop offset='0.5' stop-color='\(wash)' stop-opacity='0.62'/><stop offset='1' stop-color='\(wash)' stop-opacity='0.5'/></radialGradient></defs>"
        svg += "<g clip-path='url(#cvg-clip)'>"
        for i in 0..<wedgeCount {
            let a0 = step * Double(i), a1 = step * Double(i + 1)
            let position = (a0 + step / 2 - 11.25) / 22.5
            let lower = Int(position.rounded(.down))
            let fraction = position - Double(lower)
            let first = report.hues[((lower % binCount) + binCount) % binCount].vectorColor
            let second = report.hues[(((lower + 1) % binCount) + binCount) % binCount].vectorColor
            func mix(_ u: UInt8, _ v: UInt8) -> UInt8 { UInt8((Double(u) + (Double(v) - Double(u)) * fraction).rounded()) }
            let color = RGB(red: mix(first.red, second.red), green: mix(first.green, second.green), blue: mix(first.blue, second.blue))
            let r0 = a0 * Double.pi / 180, r1 = a1 * Double.pi / 180
            let p0 = cvgPoint(reach * cos(r0), reach * sin(r0))
            let p1 = cvgPoint(reach * cos(r1), reach * sin(r1))
            svg +=
                "<path d='M\(F.num(centerX, 2)),\(F.num(centerY, 2))L\(F.num(p0.x, 1)),\(F.num(p0.y, 1))L\(F.num(p1.x, 1)),\(F.num(p1.y, 1))Z' fill='\(F.hex(color))' stroke='\(F.hex(color))' stroke-width='0.5'/>"
        }
        svg += "<rect x='\(F.num(cvgLeft, 0))' y='\(F.num(cvgTop, 0))' width='\(F.num(cvgSide, 0))' height='\(F.num(cvgSide, 0))' fill='url(#cvg-wash)'/>"
        for radius in [0.8, 0.9, 1.1, 1.2] {
            svg += "<circle cx='\(F.num(centerX, 2))' cy='\(F.num(centerY, 2))' r='\(F.num(cvgScale * radius, 2))' fill='none' stroke='#ffffff' stroke-width='0.5'/>"
        }
        for j in 0..<binCount {
            let angle = Double.pi / 180.0 * 22.5 * Double(j)
            let extent = 1.5 / max(abs(cos(angle)), abs(sin(angle)))
            let from = cvgPoint(0.02 * cos(angle), 0.02 * sin(angle))
            let to = cvgPoint(extent * cos(angle), extent * sin(angle))
            svg +=
                "<line x1='\(F.num(from.x, 2))' y1='\(F.num(from.y, 2))' x2='\(F.num(to.x, 2))' y2='\(F.num(to.y, 2))' stroke='#a6a6a6' stroke-width='0.75' stroke-dasharray='3 2'/>"
        }
        svg += "<circle cx='\(F.num(centerX, 2))' cy='\(F.num(centerY, 2))' r='\(F.num(cvgScale, 2))' fill='none' stroke='#000000' stroke-width='1.25'/>"
        let test = report.hues.map { cvgPoint($0.test.x, $0.test.y) }
        svg += "<path d='\(smoothClosedPath(test))' fill='none' stroke='#f05046' stroke-width='2' stroke-linejoin='round'/>"
        for hue in report.hues {
            let from = cvgPoint(hue.reference.x, hue.reference.y)
            let tip = cvgPoint(hue.test.x, hue.test.y)
            let length = hypot(tip.x - from.x, tip.y - from.y)
            let ux = length > 1e-9 ? (tip.x - from.x) / length : hue.reference.x
            let uy = length > 1e-9 ? (tip.y - from.y) / length : -hue.reference.y
            let head = max(1.5, min(7.0, 0.8 * length))
            let half = 0.4 * head
            let color = F.hex(hue.vectorColor)
            if length > head {
                svg +=
                    "<line x1='\(F.num(from.x, 3))' y1='\(F.num(from.y, 3))' x2='\(F.num(tip.x - ux * head, 3))' y2='\(F.num(tip.y - uy * head, 3))' stroke='\(color)' stroke-width='1.5'/>"
            }
            svg +=
                "<polygon class='head' points='\(point(tip.x, tip.y))\(point(tip.x - ux * head - uy * half, tip.y - uy * head + ux * half))\(point(tip.x - ux * head + uy * half, tip.y - uy * head - ux * half))' fill='\(color)'/>"
        }
        svg += "</g>"
        for j in 0..<binCount {
            let angle = Double.pi / 180.0 * (22.5 * Double(j) + 11.25)
            let at = cvgPoint(1.38 * cos(angle), 1.38 * sin(angle))
            svg +=
                "<text x='\(F.num(at.x, 2))' y='\(F.num(at.y, 2))' text-anchor='middle' dominant-baseline='central' font-size='9' fill='#666666'>\(j + 1)</text>"
        }
        func corner(_ symbol: String, _ value: String, left: Bool, top: Bool) -> String {
            let x = left ? cvgLeft + 6 : cvgLeft + cvgSide - 6
            let labelY = top ? cvgTop + 12 : cvgTop + cvgSide - 24
            let valueY = labelY + 15
            let anchor = left ? "start" : "end"
            return
                "<text x='\(F.num(x, 0))' y='\(F.num(labelY, 0))' font-size='9' text-anchor='\(anchor)' fill='#555555'>\(symbol)</text>"
                + "<text x='\(F.num(x, 0))' y='\(F.num(valueY, 0))' font-size='16' font-weight='bold' text-anchor='\(anchor)' fill='#111111'>\(value)</text>"
        }
        svg += corner("Rf", F.rounded(report.rf, 0), left: true, top: true)
        svg += corner("Rg", F.rounded(report.rg, 0), left: false, top: true)
        svg += corner("Rf,h1", F.rounded(report.hues[0].rf, 0), left: true, top: false)
        svg += corner("Rcs,h1", F.rounded(report.hues[0].rcs, 0) + "%", left: false, top: false)
        let belowY = cvgTop + cvgSide + 22
        svg +=
            "<text x='\(F.num(cvgLeft, 0))' y='\(F.num(belowY, 0))' font-size='12' fill='currentColor'>CCT \(F.rounded(report.cct, 0)) K</text>"
            + "<text x='\(F.num(cvgLeft + cvgSide, 0))' y='\(F.num(belowY, 0))' font-size='12' text-anchor='end' fill='currentColor'>Duv \(F.num(report.duv, 4))</text>"
            + "<text x='\(F.num(cvgLeft + cvgSide, 0))' y='24' font-size='18' font-weight='bold' text-anchor='end' fill='currentColor'>\(report.designIntent.code)</text></svg>"
        return svg
    }

    private static func svgSpd(_ report: Tm30Result) -> String {
        let left = 56.0, right = 590.0, top = 12.0, bottom = 180.0
        let peak = max(report.spectrum.map(\.test).max()!, report.spectrum.map(\.reference).max()!)
        let topValue = peak > 0 ? peak : 1
        func sx(_ nm: Double) -> Double { left + (right - left) * (nm - 380) / 400.0 }
        func sy(_ v: Double) -> Double { bottom - (bottom - top) * v / topValue }
        var svg = "<svg viewBox='0 0 600 220' width='600'><path d='M\(F.num(left, 0)),\(F.num(top, 0))V\(F.num(bottom, 0))H\(F.num(right, 0))' class='axis' fill='none'/>"
        for nm in [400, 500, 600, 700] {
            let x = F.num(sx(Double(nm)), 1)
            svg +=
                "<line x1='\(x)' y1='\(F.num(top, 0))' x2='\(x)' y2='\(F.num(bottom, 0))' class='thin'/><text x='\(x)' y='\(F.num(bottom + 14, 0))' font-size='12' text-anchor='middle'>\(nm)</text>"
        }
        svg +=
            "<text x='\(F.num(left - 4, 0))' y='\(F.num(bottom, 0))' font-size='12' text-anchor='end'>0</text><text x='\(F.num(left - 4, 0))' y='\(F.num(top + 8, 0))' font-size='12' text-anchor='end'>\(F.num(topValue, 2))</text>"
        svg +=
            "<text x='\(F.num((left + right) / 2, 0))' y='212' font-size='12' text-anchor='middle'>Wavelength (nm)</text>"
            + "<text transform='translate(12 \(F.num((top + bottom) / 2, 0))) rotate(-90)' font-size='12' text-anchor='middle'>Relative power (equal luminance)</text>"
        var reference = "", test = ""
        for entry in report.spectrum {
            reference += point(sx(entry.wavelength), sy(entry.reference))
            test += point(sx(entry.wavelength), sy(entry.test))
        }
        svg +=
            "<polyline points='\(reference)' fill='none' stroke='#8a8a8a' stroke-width='1.5' stroke-dasharray='5 3'/>"
            + "<polyline points='\(test)' fill='none' stroke='#f05046' stroke-width='1.5'/>"
            + "<text x='\(F.num(right - 70, 0))' y='26' font-size='12' fill='#f05046'>Test</text><text x='\(F.num(right - 70, 0))' y='42' font-size='12' fill='#8a8a8a'>Reference</text></svg>"
        return svg
    }

    struct BarChart {
        var values: [Double]
        var low: Double
        var high: Double
        var tickStep: Double
        var tickDecimals: Int
        var tickSuffix = ""
        var colors: [RGB]
        var xLabels: [String]
        var rotatedXLabels = false
        var xTitle: String
        var yTitle: String
        var valueLabels: [String]?
        var counts: [Int]?
    }

    static func svgBars(_ chart: BarChart) -> String {
        let left = 64.0, right = 632.0, top = 32.0, bottom = 200.0
        let titleY = chart.rotatedXLabels ? bottom + 50 : bottom + 42
        let range = chart.high - chart.low
        func sy(_ v: Double) -> Double { bottom - (bottom - top) * (v - chart.low) / range }
        let zero = sy(min(max(0, chart.low), chart.high))
        let slot = (right - left) / Double(chart.values.count)
        var svg =
            "<svg viewBox='0 0 640 \(F.num(titleY + 10, 0))' width='640' font-family='system-ui, sans-serif'>"
        for (i, value) in chart.values.enumerated() {
            let outside = value < chart.low || value > chart.high
            let end = sy(min(max(value, chart.low), chart.high))
            let center = left + slot * (Double(i) + 0.5)
            svg +=
                "<rect x='\(F.num(left + slot * (Double(i) + 0.1), 2))' y='\(F.num(min(end, zero), 2))' width='\(F.num(slot * 0.8, 2))' height='\(F.num(max(abs(end - zero), 0.5), 2))' fill='\(F.hex(chart.colors[i]))'/>"
            if outside {
                let direction = value > chart.high ? 1.0 : -1.0
                let tipY = end - direction * 8
                svg +=
                    "<path class='overflow' d='M\(F.num(center - 4, 2)),\(F.num(tipY + direction * 5, 2))L\(F.num(center, 2)),\(F.num(tipY, 2))L\(F.num(center + 4, 2)),\(F.num(tipY + direction * 5, 2))' fill='none' stroke='currentColor' stroke-width='1.5'/>"
            }
            if let labels = chart.valueLabels {
                let y = outside ? (value > chart.high ? end + 16 : end - 8) : (value >= 0 ? end - 4 : end + 11)
                svg +=
                    "<text x='\(F.num(center, 2))' y='\(F.num(y, 2))' font-size='9' text-anchor='middle'>\(labels[i])</text>"
            }
            if !chart.xLabels[i].isEmpty {
                if chart.rotatedXLabels {
                    svg +=
                        "<text transform='translate(\(F.num(center + 3, 2)) \(F.num(bottom + 6, 0))) rotate(-90)' font-size='9' text-anchor='end'>\(chart.xLabels[i])</text>"
                } else {
                    svg +=
                        "<text x='\(F.num(center, 2))' y='\(F.num(bottom + 22, 0))' font-size='10' text-anchor='middle'>\(chart.xLabels[i])</text>"
                }
            }
        }
        if let counts = chart.counts {
            svg += "<text x='\(F.num(left - 6, 0))' y='\(F.num(top - 14, 0))' font-size='10' text-anchor='end'>m =</text>"
            for (i, count) in counts.enumerated() {
                svg +=
                    "<text x='\(F.num(left + slot * (Double(i) + 0.5), 2))' y='\(F.num(top - 14, 0))' font-size='10' text-anchor='middle'>\(count)</text>"
            }
        }
        svg +=
            "<path d='M\(F.num(left, 0)),\(F.num(top, 0))V\(F.num(bottom, 0))' class='axis' fill='none'/>"
            + "<line x1='\(F.num(left, 0))' y1='\(F.num(zero, 2))' x2='\(F.num(right, 0))' y2='\(F.num(zero, 2))' class='axis'/>"
        var tick = chart.low
        while tick <= chart.high + chart.tickStep / 1000 {
            let y = sy(tick)
            svg +=
                "<line x1='\(F.num(left - 4, 0))' y1='\(F.num(y, 2))' x2='\(F.num(left, 0))' y2='\(F.num(y, 2))' class='axis'/>"
                + "<text x='\(F.num(left - 7, 0))' y='\(F.num(y + 3.5, 2))' font-size='10' text-anchor='end'>\(F.num(tick, chart.tickDecimals))\(chart.tickSuffix)</text>"
            tick += chart.tickStep
        }
        svg +=
            "<text x='\(F.num((left + right) / 2, 0))' y='\(F.num(titleY, 0))' font-size='12' text-anchor='middle'>\(chart.xTitle)</text>"
            + "<text transform='translate(14 \(F.num((top + bottom) / 2, 0))) rotate(-90)' font-size='12' text-anchor='middle'>\(chart.yTitle)</text></svg>"
        return svg
    }

    static let style =
        ":root{color-scheme:light dark;--fg:#1b1b1b;--bg:#fff;--muted:#555;--grid:#ccc}"
        + "@media (prefers-color-scheme:dark){:root{--fg:#ececec;--bg:#161616;--muted:#aaa;--grid:#444}}"
        + "body{font:16px system-ui;max-width:64rem;margin:2rem auto;padding:0 1rem;color:var(--fg);background:var(--bg)}"
        + "svg{max-width:100%;height:auto;color:var(--fg)}svg:not(.cvg) text{fill:currentColor}"
        + ".frame{fill:none;stroke:var(--grid)}.thin{stroke:var(--grid);stroke-width:1;fill:none}.ring,.axis{stroke:currentColor;stroke-width:1.5}"
        + ".axis{stroke-width:1}"
        + "dl{display:grid;grid-template-columns:repeat(auto-fill,minmax(9rem,1fr));gap:.5rem 1rem}dl div{margin:0}dt{color:var(--muted);font-size:.85rem}dd{margin:0;font-size:1.2rem;font-variant-numeric:tabular-nums}"
        + "dd.sub{font-size:1rem}dd.note{font-size:.8rem;color:var(--muted)}"
        + ".intent{display:flex;flex-wrap:wrap;align-items:baseline;gap:.5rem 2rem;margin:1rem 0}.intent strong{font-size:2rem;font-variant-numeric:tabular-nums}.intent span{font-size:1.1rem}.intent p{flex-basis:100%;margin:0}"
        + ".caption{font-size:.9rem;color:var(--muted)}"
        + ".figures{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,22rem),1fr));gap:1rem}figure{margin:0}figcaption{font-size:.9rem;color:var(--muted)}"
        + ".unavailable{padding:1rem;border:2px solid #c0392b;border-radius:.5rem}"
        + "th,td{padding:.15em 1em;text-align:right}footer{color:var(--muted);font-size:.9rem}"
        + "@media print{:root{--fg:#000;--bg:#fff;--muted:#333;--grid:#bbb}figure,details{break-inside:avoid}body{margin:0;max-width:none}}"

    static func html(_ reading: Reading, spectrumPoints: String, peak: Double) -> String {
        let samples = reading.samples
        var page =
            "<!doctype html><html lang='en'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
            + "<title>Spectrum, color rendition and light metrics</title><style>" + style
            + "</style></head><body><h1>Spectrum measurement</h1>"
        page += "<p>\(F.htmlEscaped(reading.device))<br>\(F.iso(reading.capturedAt))</p>"
        page +=
            "<p>Exposure \(F.htmlEscaped(reading.exposure.timeText)) &nbsp; \(F.htmlEscaped(exposureModeName(reading.exposure.mode))) &nbsp; \(F.htmlEscaped(exposureStatusName(reading.exposure.status)))</p>"
        if case .available(let report) = reading.tm30 {
            page += "<p>Color rendition: ANSI/IES TM-30-24 &nbsp; design intent \(report.designIntent.code)</p>"
        }

        page += "<h2>Color rendition</h2>"
        switch reading.tm30 {
        case .unavailable(let reason):
            page += "<p class='unavailable'>\(F.htmlEscaped(reason))</p>"
        case .available(let report):
            var illuminance: Double?
            if case .available(let metrics) = reading.metrics {
                illuminance = metrics.illuminance
            }
            page += tm30Section(report, illuminance: illuminance)
        }

        page += "<h2>Light metrics</h2>"
        switch reading.metrics {
        case .unavailable(let reason):
            page += "<p class='unavailable'>\(F.htmlEscaped(reason))</p>"
        case .available(let metrics):
            page += metricsSection(metrics)
        }

        page +=
            "<h3>Spectral irradiance</h3><svg viewBox='0 0 600 150' width='600' role='img' aria-label='Full measured spectrum'>"
            + "<polyline points='\(spectrumPoints)' fill='none' stroke='#17669d' stroke-width='1.5'/></svg>"
            + "<p>\(F.general(samples.first!.wavelength))–\(F.general(samples.last!.wavelength)) nm · \(samples.count) samples · peak \(F.general(peak)) W m⁻² nm⁻¹</p>"

        page +=
            "<footer>Color rendition is calculated with the ANSI/IES TM-30-24 method and CIE 13.3-1995. Colors are for orientation only.</footer></body></html>"
        return page
    }

    private static func designIntentRow(_ intent: DesignIntent, illuminance: Double?) -> String {
        func level(_ letter: String, _ value: Int?) -> String { value.map { "\(letter)\($0)" } ?? "not met" }
        var row =
            "<div class='intent'><strong>\(intent.code)</strong>"
            + "<span>Preference \(level("P", intent.preference))</span><span>Vividness \(level("V", intent.vividness))</span>"
            + "<span>Fidelity \(level("F", intent.fidelity))</span>"
            + "<p class='caption'>ANSI/IES TM-30-24 Table E-1. Assumes a space with objects of many hues at about 200–700 lx average illuminance."
        if let illuminance, !(200...700).contains(illuminance) {
            row += " This reading is \(significant(illuminance)) lx: treat the levels as informative."
        }
        return row + "</p></div>"
    }

    private static func tm30Section(_ report: Tm30Result, illuminance: Double?) -> String {
        let rfHj = report.hues.map(\.rf)
        let rcsHj = report.hues.map(\.rcs)
        let rhsHj = report.hues.map(\.rhs)
        let hueColors = report.hues.map(\.barColor)
        let counts = report.hues.map(\.count)
        let binLabels = report.hues.map { String($0.number) }
        let criR = report.cri.map(\.r)
        let criLow = min(0.0, (criR.min()! / 20.0).rounded(.down) * 20.0)
        var page =
            "<dl>"
            + item("Rf", F.rounded(report.rf, 0)) + item("Rg", F.rounded(report.rg, 0))
            + item("CCT (K)", F.rounded(report.cct, 0)) + item("Duv", F.num(report.duv, 4))
            + item("Rf,h1 (red bin 1)", F.rounded(rfHj[0], 0)) + item("Rcs,h1 (red bin 1)", F.rounded(rcsHj[0], 0) + "%")
            + item("CRI Ra (CIE 13.3-1995)", F.rounded(report.ra, 0)) + item("R9 (CIE 13.3-1995)", F.rounded(report.r9, 0))
            + "</dl>"
        page += designIntentRow(report.designIntent, illuminance: illuminance)
        page += "<div class='figures'>"
        page += figure(
            "Color vector graphic (hue bins 1-16; arrows run from reference to test)", "Color vector graphic", svgCvg(report))
        page += figure(
            "Test and reference, 380–780 nm, equal luminance", "Test and reference spectral power distributions",
            svgSpd(report))
        page += figure(
            "Local color fidelity Rf,hj by hue bin (0-100)", "Local color fidelity by hue bin",
            svgBars(
                BarChart(
                    values: rfHj, low: 0, high: 100, tickStep: 20, tickDecimals: 0, colors: hueColors, xLabels: binLabels,
                    xTitle: "Hue-Angle Bin (j)", yTitle: "Local Color Fidelity (Rf,hj)",
                    valueLabels: rfHj.map { F.rounded($0, 0) })))
        page += figure(
            "Local chroma shift Rcs,hj by hue bin (%)", "Local chroma shift by hue bin",
            svgBars(
                BarChart(
                    values: rcsHj, low: -40, high: 40, tickStep: 10, tickDecimals: 0, tickSuffix: "%", colors: hueColors,
                    xLabels: binLabels, xTitle: "Hue-Angle Bin (j)", yTitle: "Local Chroma Shift (Rcs,hj)",
                    valueLabels: rcsHj.map { F.rounded($0, 0) + "%" }, counts: counts)))
        page += figure(
            "Local hue shift Rhs,hj by hue bin", "Local hue shift by hue bin",
            svgBars(
                BarChart(
                    values: rhsHj, low: -0.5, high: 0.5, tickStep: 0.1, tickDecimals: 2, colors: hueColors,
                    xLabels: binLabels, xTitle: "Hue-Angle Bin (j)", yTitle: "Local Hue Shift (Rhs,hj)",
                    valueLabels: rhsHj.map { F.rounded($0, 2) }, counts: counts)))
        page += figure(
            "Color sample fidelity Rf,CES for the 99 color evaluation samples",
            "Color sample fidelity for the 99 color evaluation samples",
            svgBars(
                BarChart(
                    values: report.samples.map(\.rf), low: 0, high: 100, tickStep: 20, tickDecimals: 0,
                    colors: report.samples.map(\.color),
                    xLabels: report.samples.indices.map { $0 % 3 == 0 ? String(format: "CES%02d", $0 + 1) : "" },
                    rotatedXLabels: true, xTitle: "Color Evaluation Sample (i)",
                    yTitle: "Color Sample Fidelity (Rf,CESi)")))
        page += figure(
            "CIE 13.3-1995 (CRI) special color rendering indices R1-R14", "CIE 13.3-1995 special color rendering indices R1 to R14",
            svgBars(
                BarChart(
                    values: criR, low: criLow, high: 100, tickStep: 20, tickDecimals: 0, colors: report.cri.map(\.color),
                    xLabels: report.cri.map { "R\($0.number)" }, xTitle: "Test Color Sample (i)",
                    yTitle: "Special Color Rendering Index (Ri)", valueLabels: criR.map { F.rounded($0, 0) })))
        page += "</div>"
        page +=
            "<details open><summary>Values by hue bin</summary><table><tr><th>Bin</th><th>m</th><th>Rf,hj</th><th>Rcs,hj (%)</th><th>Rhs,hj</th></tr>"
        for j in 0..<report.hues.count {
            page +=
                "<tr><td>\(j + 1)</td><td>\(counts[j])</td><td>\(F.rounded(rfHj[j], 0))</td><td>\(F.rounded(rcsHj[j], 0))</td><td>\(F.rounded(rhsHj[j], 2))</td></tr>"
        }
        page += "</table></details><details><summary>CIE 13.3-1995 color rendering indices</summary><table><tr><th>Ra</th>"
        for i in 0..<criR.count {
            page += "<th>R\(i + 1)</th>"
        }
        page += "</tr><tr><td>\(F.rounded(report.ra, 0))</td>"
        for value in criR {
            page += "<td>\(F.rounded(value, 0))</td>"
        }
        page += "</tr></table></details>"
        return page
    }

    private static func tile(_ name: String, main: [String], sub: [String] = [], note: String? = nil) -> String {
        "<div><dt>\(name)</dt>" + main.map { "<dd>\($0)</dd>" }.joined() + sub.map { "<dd class='sub'>\($0)</dd>" }.joined()
            + (note.map { "<dd class='note'>\($0)</dd>" } ?? "") + "</div>"
    }

    private static func group(_ title: String, _ tiles: String...) -> String {
        "<h3>\(title)</h3><dl>" + tiles.joined() + "</dl>"
    }

    private static func metricsSection(_ metrics: MetricsResult) -> String {
        let none = "—"
        let nominal = abs(metrics.duv ?? 0) > 0.05
        let visible = metrics.coversVisible
        let needsVisible = "Needs a spectrum from 380 to 780 nm"
        func value(_ number: Double?) -> String { number.map { significant($0) } ?? none }
        func chromaticity(_ first: Double?, _ second: Double?) -> String {
            guard let first, let second else { return none }
            return F.num(first, 4) + ", " + F.num(second, 4)
        }
        let dominant = metrics.dominantWavelength.map { F.num($0, 0) + " nm" }
            ?? (visible ? "none: the color is a purple" : none)
        var page =
            "<p>Calculated from the measured spectrum between \(F.general(metrics.minNm)) and \(F.general(metrics.maxNm)) nm. Melanopic EDI and DER follow CIE S 026, relative to CIE D65; WELL v2 equivalent melanopic lux and M/P ratios are about 1.104 times these values.</p>"
        page += group(
            "Light level",
            tile("Illuminance (lx)", main: [value(metrics.illuminance)], note: visible ? nil : needsVisible),
            tile(
                "Irradiance (W/m²)", main: [significant(metrics.irradiance)],
                note: "Power from \(F.num(metrics.minNm, 0)) to \(F.num(metrics.maxNm, 0)) nm"))
        page += group(
            "Color",
            tile(
                "CCT (K)", main: [metrics.cct.map { F.rounded($0, 0) } ?? none],
                sub: metrics.duv.map { ["Duv " + F.num($0, 4)] } ?? [],
                note: !visible ? needsVisible
                    : metrics.cct == nil ? "Defined from 1000 to 25000 K"
                    : nominal ? "Nominal only: too far from the blackbody colors" : nil),
            tile("x, y", main: [chromaticity(metrics.x, metrics.y)], note: visible ? nil : needsVisible),
            tile("u&prime;, v&prime;", main: [chromaticity(metrics.u, metrics.v)], note: visible ? nil : needsVisible),
            tile(
                "Peak wavelength (nm)", main: [F.num(metrics.peakWavelength, 0)],
                sub: ["Dominant " + dominant], note: visible ? nil : "Dominant needs a spectrum from 380 to 780 nm"))
        page += group(
            "Non-visual (CIE S 026)",
            tile(
                "Melanopic EDI (lx)", main: [value(metrics.melanopicEdi)],
                sub: ["DER " + value(metrics.melanopicDer)],
                note: visible ? "Daylight-equivalent lux for melanopsin, at the sensor" : needsVisible),
            tile(
                "Cone EDIs (lx)",
                main: [
                    "S " + value(metrics.sConeEdi), "M " + value(metrics.mConeEdi), "L " + value(metrics.lConeEdi),
                ],
                note: visible ? nil : needsVisible),
            tile(
                "Rhodopic EDI (lx)", main: [value(metrics.rhodopicEdi)],
                sub: ["S/P ratio " + value(metrics.spRatio)], note: visible ? nil : needsVisible))
        page += group(
            "Plants",
            tile(
                "PPFD (µmol/m²/s)", main: [metrics.ppfd.map { significant($0) } ?? none],
                sub: ["PAR " + (metrics.par.map { significant($0) + " W/m²" } ?? none)],
                note: "400–700 nm (ANSI/ASABE S640)"),
            tile(
                "Photon bands (µmol/m²/s)",
                main: [
                    "Blue " + (metrics.blueFlux.map { significant($0) } ?? none),
                    "Green " + (metrics.greenFlux.map { significant($0) } ?? none),
                    "Red " + (metrics.redFlux.map { significant($0) } ?? none),
                    "Far-red " + (metrics.farRedFlux.map { significant($0) } ?? none),
                ],
                note: "400–500, 500–600, 600–700 and 700–800 nm (ANSI/ASABE S640)"))
        return page
    }
}
