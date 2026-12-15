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

    private static func svgCvg(_ report: Tm30Result) -> String {
        let scale = 200.0 / 1.5
        func sx(_ x: Double) -> Double { 200.0 + scale * x }
        func sy(_ y: Double) -> Double { 200.0 - scale * y }
        let binCount = report.hues.count
        var svg = "<svg viewBox='0 0 400 400' width='400'><rect x='0' y='0' width='400' height='400' class='frame'/>"
        for j in 0..<binCount {
            let a0 = Double.pi / 180.0 * 22.5 * Double(j)
            let a1 = Double.pi / 180.0 * 22.5 * Double(j + 1)
            svg +=
                "<path d='M200,200 L\(F.num(sx(1.5 * cos(a0)), 2)),\(F.num(sy(1.5 * sin(a0)), 2)) A200,200 0 0 0 \(F.num(sx(1.5 * cos(a1)), 2)),\(F.num(sy(1.5 * sin(a1)), 2)) Z' fill='\(F.hex(report.hues[j].color))' fill-opacity='0.18'/>"
        }
        for j in 0..<binCount {
            let a = Double.pi / 180.0 * 22.5 * Double(j)
            svg += "<line x1='200' y1='200' x2='\(F.num(sx(1.5 * cos(a)), 2))' y2='\(F.num(sy(1.5 * sin(a)), 2))' class='thin'/>"
        }
        for radius in [0.8, 0.9, 1.1, 1.2] {
            svg += "<circle cx='200' cy='200' r='\(F.num(scale * radius, 2))' class='thin' stroke-dasharray='4 3' fill='none'/>"
        }
        svg += "<circle cx='200' cy='200' r='\(F.num(scale, 2))' class='ring' fill='none'/>"
        for j in 0..<binCount {
            let a = Double.pi / 180.0 * (22.5 * Double(j) + 11.25)
            svg +=
                "<text x='\(F.num(sx(1.38 * cos(a)), 2))' y='\(F.num(sy(1.38 * sin(a)), 2))' text-anchor='middle' dominant-baseline='central' font-size='13'>\(j + 1)</text>"
        }
        var polygon = ""
        for hue in report.hues {
            let x0 = sx(hue.reference.x), y0 = sy(hue.reference.y)
            let x1 = sx(hue.test.x), y1 = sy(hue.test.y)
            let color = F.hex(hue.color)
            svg += "<line x1='\(F.num(x0, 2))' y1='\(F.num(y0, 2))' x2='\(F.num(x1, 2))' y2='\(F.num(y1, 2))' stroke='\(color)' stroke-width='2.5'/>"
            let length = hypot(x1 - x0, y1 - y0)
            if length > 3 {
                let ux = (x1 - x0) / length, uy = (y1 - y0) / length
                svg +=
                    "<polygon points='\(point(x1 + ux * 3, y1 + uy * 3))\(point(x1 - ux * 7 - uy * 4, y1 - uy * 7 + ux * 4))\(point(x1 - ux * 7 + uy * 4, y1 - uy * 7 - ux * 4))' fill='\(color)'/>"
            }
            polygon += point(x1, y1)
        }
        svg += "<polygon points='\(polygon)' fill='none' stroke='#f05046' stroke-width='2' stroke-linejoin='round'/>"
        svg +=
            "<text x='8' y='20' font-size='15'>Rf \(F.num(report.rf, 0))</text><text x='392' y='20' font-size='15' text-anchor='end'>Rg \(F.num(report.rg, 0))</text>"
            + "<text x='8' y='388' font-size='15'>CCT \(F.num(report.cct, 0)) K</text><text x='392' y='388' font-size='15' text-anchor='end'>Duv \(F.num(report.duv, 4))</text></svg>"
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

    private static func svgBars(
        _ values: [Double], low: Double, high: Double, colors: [RGB], numbered: Bool, xLabel: String, decimals: Int
    ) -> String {
        let left = 56.0, right = 590.0, top = 12.0, bottom = 170.0
        func sy(_ v: Double) -> Double { bottom - (bottom - top) * (min(max(v, low), high) - low) / (high - low) }
        let zero = sy(0)
        let slot = (right - left) / Double(values.count)
        var svg = "<svg viewBox='0 0 600 220' width='600'>"
        for (i, value) in values.enumerated() {
            let y = sy(value)
            svg +=
                "<rect x='\(F.num(left + slot * Double(i) + slot * 0.1, 2))' y='\(F.num(min(y, zero), 2))' width='\(F.num(slot * 0.8, 2))' height='\(F.num(max(abs(y - zero), 0.5), 2))' fill='\(F.hex(colors[i]))'/>"
            if numbered {
                svg +=
                    "<text x='\(F.num(left + slot * (Double(i) + 0.5), 2))' y='\(F.num(bottom + 14, 0))' font-size='11' text-anchor='middle'>\(i + 1)</text>"
            }
        }
        svg +=
            "<path d='M\(F.num(left, 0)),\(F.num(top, 0))V\(F.num(bottom, 0))H\(F.num(right, 0))' class='axis' fill='none'/><line x1='\(F.num(left, 0))' y1='\(F.num(zero, 2))' x2='\(F.num(right, 0))' y2='\(F.num(zero, 2))' class='axis'/>"
        for tick in [low, high] {
            svg +=
                "<text x='\(F.num(left - 4, 0))' y='\(F.num(sy(tick) + 4, 0))' font-size='12' text-anchor='end'>\(F.num(tick, decimals))</text>"
        }
        if low < 0 && high > 0 {
            svg += "<text x='\(F.num(left - 4, 0))' y='\(F.num(zero + 4, 0))' font-size='12' text-anchor='end'>0</text>"
        }
        svg += "<text x='\(F.num((left + right) / 2, 0))' y='212' font-size='12' text-anchor='middle'>\(xLabel)</text></svg>"
        return svg
    }

    private static let style =
        ":root{color-scheme:light dark;--fg:#1b1b1b;--bg:#fff;--muted:#555;--grid:#ccc}"
        + "@media (prefers-color-scheme:dark){:root{--fg:#ececec;--bg:#161616;--muted:#aaa;--grid:#444}}"
        + "body{font:16px system-ui;max-width:64rem;margin:2rem auto;padding:0 1rem;color:var(--fg);background:var(--bg)}"
        + "svg{max-width:100%;height:auto;color:var(--fg)}svg text{fill:currentColor}"
        + ".frame{fill:none;stroke:var(--grid)}.thin{stroke:var(--grid);stroke-width:1;fill:none}.ring,.axis{stroke:currentColor;stroke-width:1.5}"
        + "dl{display:grid;grid-template-columns:repeat(auto-fill,minmax(9rem,1fr));gap:.5rem 1rem}dl div{margin:0}dt{color:var(--muted);font-size:.85rem}dd{margin:0;font-size:1.2rem;font-variant-numeric:tabular-nums}"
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

        page += "<h2>Color rendition</h2>"
        switch reading.tm30 {
        case .unavailable(let reason):
            page += "<p class='unavailable'>\(F.htmlEscaped(reason))</p>"
        case .available(let report):
            page += tm30Section(report)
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
            "<footer>Color rendition is calculated with the ANSI/IES TM-30-18 method and CIE 13.3. Colors are for orientation only.</footer></body></html>"
        return page
    }

    private static func tm30Section(_ report: Tm30Result) -> String {
        let rfHj = report.hues.map(\.rf)
        let rcsHj = report.hues.map(\.rcs)
        let rhsHj = report.hues.map(\.rhs)
        let hueColors = report.hues.map(\.color)
        let criR = report.cri.map(\.r)
        let criLow = min(0.0, (criR.min()! / 20.0).rounded(.down) * 20.0)
        var page =
            "<dl>"
            + item("Rf", F.num(report.rf, 1)) + item("Rg", F.num(report.rg, 1))
            + item("CCT (K)", F.num(report.cct, 0)) + item("Duv", F.num(report.duv, 4))
            + item("Rf,h1", F.num(rfHj[0], 1)) + item("Rcs,h1 (%)", F.num(rcsHj[0], 1))
            + item("Ra", F.num(report.ra, 1)) + item("R9", F.num(report.r9, 1))
            + item("x", F.num(report.x, 4)) + item("y", F.num(report.y, 4))
            + item("u&prime;", F.num(report.u, 4)) + item("v&prime;", F.num(report.v, 4)) + "</dl><div class='figures'>"
        page += figure(
            "Color vector graphic (hue bins 1-16; arrows run from reference to test)", "Color vector graphic", svgCvg(report))
        page += figure(
            "Test and reference spectra at equal luminance, 380-780 nm", "Test and reference spectral power distributions",
            svgSpd(report))
        page += figure(
            "Local color fidelity Rf,hj by hue bin (0-100)", "Local color fidelity by hue bin",
            svgBars(rfHj, low: 0, high: 100, colors: hueColors, numbered: true, xLabel: "Hue bin", decimals: 0))
        page += figure(
            "Local chroma shift Rcs,hj by hue bin (%)", "Local chroma shift by hue bin",
            svgBars(rcsHj, low: -40, high: 40, colors: hueColors, numbered: true, xLabel: "Hue bin", decimals: 0))
        page += figure(
            "Local hue shift Rhs,hj by hue bin", "Local hue shift by hue bin",
            svgBars(rhsHj, low: -0.5, high: 0.5, colors: hueColors, numbered: true, xLabel: "Hue bin", decimals: 1))
        page += figure(
            "Color sample fidelity Rf,CES for the 99 color evaluation samples",
            "Color sample fidelity for the 99 color evaluation samples",
            svgBars(
                report.samples.map(\.rf), low: 0, high: 100, colors: report.samples.map(\.color), numbered: false,
                xLabel: "CES 1-99", decimals: 0))
        page += figure(
            "CIE 13.3 special color rendering indices R1-R14", "CIE special color rendering indices R1 to R14",
            svgBars(
                criR, low: criLow, high: 100, colors: report.cri.map(\.color), numbered: true,
                xLabel: "Test color sample", decimals: 0))
        page += "</div>"
        page +=
            "<details open><summary>Values by hue bin</summary><table><tr><th>Bin</th><th>Rf,hj</th><th>Rcs,hj (%)</th><th>Rhs,hj</th></tr>"
        for j in 0..<report.hues.count {
            page +=
                "<tr><td>\(j + 1)</td><td>\(F.num(rfHj[j], 1))</td><td>\(F.num(rcsHj[j], 1))</td><td>\(F.num(rhsHj[j], 3))</td></tr>"
        }
        page += "</table></details><details><summary>CIE 13.3 color rendering indices</summary><table><tr><th>Ra</th>"
        for i in 0..<criR.count {
            page += "<th>R\(i + 1)</th>"
        }
        page += "</tr><tr><td>\(F.num(report.ra, 1))</td>"
        for value in criR {
            page += "<td>\(F.num(value, 1))</td>"
        }
        page += "</tr></table></details>"
        return page
    }

    private static func metricsSection(_ metrics: MetricsResult) -> String {
        let none = "—"
        let cct = metrics.cct.map { F.num($0, 0) + (abs(metrics.duv ?? 0) > 0.05 ? " (nominal)" : "") } ?? none
        let duv = metrics.cct != nil ? F.num(metrics.duv ?? 0, 4) : none
        let dominant = metrics.dominantWavelength.map { F.num($0, 0) } ?? none
        return
            "<p>Calculated from the measured spectrum between \(F.general(metrics.minNm)) and \(F.general(metrics.maxNm)) nm.</p><dl>"
            + item("Illuminance (lx)", F.num(metrics.illuminance, 1))
            + item("Melanopic EDI (lx)", F.num(metrics.melanopicEdi, 1))
            + item("Irradiance (W/m²)", F.num(metrics.irradiance, 3))
            + item("PPFD (µmol/(m²·s))", F.num(metrics.ppfd, 2))
            + item("PAR, 400-700 nm (W/m²)", F.num(metrics.par, 3))
            + item("CCT (K)", cct)
            + item("Duv", duv)
            + item("x", F.num(metrics.x, 4)) + item("y", F.num(metrics.y, 4))
            + item("u&prime;", F.num(metrics.u, 4)) + item("v&prime;", F.num(metrics.v, 4))
            + item("Dominant wavelength (nm)", dominant)
            + item("Peak wavelength (nm)", F.num(metrics.peakWavelength, 0))
            + item("S/P ratio", F.num(metrics.spRatio, 2))
            + item("Melanopic DER", F.num(metrics.melanopicDer, 3))
            + item("Blue-light hazard E<sub>B</sub> (W/m²)", F.num(metrics.blueLightHazard, 4))
            + item("Blue-light hazard efficacy K<sub>B,v</sub> (mW/lm)", F.num(metrics.blueLightEfficacy * 1000.0, 3))
            + "</dl>"
    }
}
