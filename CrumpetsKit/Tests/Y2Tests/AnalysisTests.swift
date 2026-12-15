// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import ColorCore
import CxxStdlib
import Testing

@testable import Y2

extension SerializedTests {
struct AnalysisTests {
    private static func direct(_ raw: RawReading) -> ColorCore.Measurement {
        var native = ColorCore.Data()
        for sample in raw.samples {
            native.push_back(Entry(first: sample.wavelength, second: sample.irradiance))
        }
        var measurement = ColorCore.Measurement()
        measurement.spd = native
        measurement.exposure.fromDevice = false
        measurement.exposure.status = .Normal
        return measurement
    }

    @Test(arguments: [Exposure.Mode.automatic, .manual])
    func readingMatchesDirectColorCoreComputation(mode: Exposure.Mode) throws {
        let reading = CaptureSupport.reading(mode: mode)
        let report = Tm30.report(Self.direct(reading.raw))
        try #require(report.status == .Ok)

        guard case .available(let tm30) = reading.tm30 else {
            Issue.record("TM-30 unavailable: \(reading.tm30)")
            return
        }
        #expect(tm30.rf == report.details.rf)
        #expect(tm30.rg == report.details.rg)
        #expect(tm30.cct == report.cct)
        #expect(tm30.duv == report.duv)
        #expect(tm30.ra == report.ra)
        #expect(tm30.cri.count == 14)
        #expect(tm30.hues.count == 16)
        #expect(tm30.samples.count == 99)
        #expect(tm30.spectrum.count == 401)
        for index in 0..<14 {
            #expect(tm30.cri[index].r == report.criR[index], "R\(index + 1)")
            #expect(tm30.cri[index].number == index + 1)
        }
        #expect(tm30.cri[8].r == tm30.r9)
        let intent = Tm30.designIntent(tm30.rf, tm30.rg, tm30.hues[0].rcs, tm30.hues[0].rf)
        #expect(tm30.designIntent.preference == (intent.preference > 0 ? Int(intent.preference) : nil))
        #expect(tm30.designIntent.vividness == (intent.vividness > 0 ? Int(intent.vividness) : nil))
        #expect(tm30.designIntent.fidelity == (intent.fidelity > 0 ? Int(intent.fidelity) : nil))
        for bin in 0..<16 {
            #expect(tm30.hues[bin].rf == report.details.rfHj[bin])
            #expect(tm30.hues[bin].rcs == report.details.rcsHj[bin])
            #expect(tm30.hues[bin].rhs == report.details.rhsHj[bin])
            #expect(tm30.hues[bin].reference.x == report.details.cvgReference[bin].first)
            #expect(tm30.hues[bin].test.y == report.details.cvgTest[bin].second)
            #expect(tm30.hues[bin].count == Int(report.details.binCount[bin]))
        }
        for sample in 0..<99 {
            #expect(tm30.samples[sample].rf == report.details.rfCes[sample])
        }
        for index in 0..<401 {
            #expect(tm30.spectrum[index].wavelength == 380 + Double(index))
            #expect(tm30.spectrum[index].test == report.details.test[index])
            #expect(tm30.spectrum[index].reference == report.details.reference[index])
        }

        guard case .available(let metrics) = reading.metrics else {
            Issue.record("Metrics unavailable: \(reading.metrics)")
            return
        }
        #expect(metrics.minNm == 340)
        #expect(metrics.maxNm == 1000)
        #expect(metrics.coversVisible)
        for value in [
            metrics.illuminance, metrics.x, metrics.y, metrics.u, metrics.v, metrics.sConeEdi, metrics.mConeEdi,
            metrics.lConeEdi, metrics.rhodopicEdi, metrics.melanopicEdi, metrics.melanopicDer, metrics.spRatio,
        ] {
            let value = try #require(value)
            #expect(value.isFinite && value > 0)
        }
        let par = try #require(metrics.par)
        let ppfd = try #require(metrics.ppfd)
        let blue = try #require(metrics.blueFlux)
        let green = try #require(metrics.greenFlux)
        let red = try #require(metrics.redFlux)
        let farRed = try #require(metrics.farRedFlux)
        for value in [par, ppfd, blue, green, red, farRed] {
            #expect(value.isFinite && value > 0)
        }
        #expect(abs(blue + green + red - ppfd) <= 1e-12 * ppfd)
        let cct = try #require(metrics.cct)
        #expect(abs(cct - tm30.cct) < 1)
        #expect(metrics.duv != nil)
        let spectrum = reading.samples
        var integral = 0.0
        for index in 1..<spectrum.count {
            integral +=
                (spectrum[index].irradiance + spectrum[index - 1].irradiance) / 2
                * (spectrum[index].wavelength - spectrum[index - 1].wavelength)
        }
        #expect(metrics.irradiance == integral)
    }

    @Test func colorsMatchColorCoreTables() {
        let cri = Tm30.criSampleColors().pointee[13]
        #expect(Analyzer.criColor(13) == RGB(red: cri[0], green: cri[1], blue: cri[2]))
        let bar = Tm30.barColor(0)
        #expect(Analyzer.barColor(0) == RGB(red: bar[0], green: bar[1], blue: bar[2]))
        #expect(Analyzer.barColor(0) == RGB(red: 163, green: 92, blue: 96))
        #expect(Analyzer.barColor(15) == RGB(red: 186, green: 122, blue: 142))
        let vector = Tm30.vectorColor(15)
        #expect(Analyzer.vectorColor(15) == RGB(red: vector[0], green: vector[1], blue: vector[2]))
        #expect(Analyzer.vectorColor(0) == RGB(red: 230, green: 40, blue: 40))
        #expect(Analyzer.vectorColor(15) == RGB(red: 167, green: 79, blue: 129))
        let sample = Tm30.sampleColors().pointee[98]
        #expect(Analyzer.sampleColor(98) == RGB(red: sample[0], green: sample[1], blue: sample[2]))
        let reading = CaptureSupport.reading()
        guard case .available(let tm30) = reading.tm30 else {
            Issue.record("TM-30 unavailable")
            return
        }
        #expect(tm30.cri[13].color == Analyzer.criColor(13))
        #expect(tm30.hues[0].barColor == Analyzer.barColor(0))
        #expect(tm30.hues[15].vectorColor == Analyzer.vectorColor(15))
        #expect(tm30.samples[98].color == Analyzer.sampleColor(98))
    }

    @Test func designIntentCodeNamesEachLevelOrADash() {
        #expect(DesignIntent(preference: 1, vividness: 2, fidelity: 3).code == "P1 V2 F3")
        #expect(DesignIntent(preference: 3, vividness: nil, fidelity: nil).code == "P3 V- F-")
        #expect(DesignIntent(preference: nil, vividness: nil, fidelity: nil).code == "P- V- F-")
    }

    @Test func farRedFluxIsNilForASpectrumThatEndsBefore800nm() {
        let samples = (380...780).map { Sample(wavelength: Double($0), irradiance: 0.1) }
        let reading = Analyzer.analyze(
            RawReading(
                device: "file", capturedAt: .now, exposure: Exposure(milliseconds: 0, mode: .unknown, status: .normal),
                samples: samples, frame: []))
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics unavailable: \(reading.metrics)")
            return
        }
        #expect(metrics.farRedFlux == nil)
        #expect((metrics.blueFlux ?? 0) > 0)
    }

    @Test(arguments: [381...1000, 340...779])
    func visibleValuesAreNilWhenTheSpectrumDoesNotSpan380To780nm(range: ClosedRange<Int>) {
        let samples = range.map { Sample(wavelength: Double($0), irradiance: 0.1) }
        let reading = Analyzer.analyze(
            RawReading(
                device: "file", capturedAt: .now, exposure: Exposure(milliseconds: 0, mode: .unknown, status: .normal),
                samples: samples, frame: []))
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics unavailable: \(reading.metrics)")
            return
        }
        #expect(!metrics.coversVisible)
        let visible = [
            metrics.illuminance, metrics.x, metrics.y, metrics.u, metrics.v, metrics.cct, metrics.duv,
            metrics.dominantWavelength, metrics.spRatio, metrics.sConeEdi, metrics.mConeEdi, metrics.lConeEdi,
            metrics.rhodopicEdi, metrics.melanopicEdi, metrics.melanopicDer,
        ]
        #expect(visible.allSatisfy { $0 == nil })
        #expect(metrics.irradiance > 0)
        #expect(metrics.ppfd != nil)
    }

    @Test(arguments: [
        (420...1000, ["green", "red", "far-red"]),
        (340...650, ["blue", "green"]),
        (550...780, ["red"]),
    ])
    func plantValuesAreNilForTheBandsTheSpectrumDoesNotSpan(range: ClosedRange<Int>, spanned: [String]) {
        let samples = range.map { Sample(wavelength: Double($0), irradiance: 0.1) }
        let reading = Analyzer.analyze(
            RawReading(
                device: "file", capturedAt: .now, exposure: Exposure(milliseconds: 0, mode: .unknown, status: .normal),
                samples: samples, frame: []))
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics unavailable: \(reading.metrics)")
            return
        }
        #expect(metrics.par == nil)
        #expect(metrics.ppfd == nil)
        for (band, flux) in [
            ("blue", metrics.blueFlux), ("green", metrics.greenFlux), ("red", metrics.redFlux),
            ("far-red", metrics.farRedFlux),
        ] {
            if spanned.contains(band) {
                #expect((flux ?? 0) > 0, "\(band)")
            } else {
                #expect(flux == nil, "\(band)")
            }
        }
    }

    @Test func zeroSpectrumHasNoSignal() {
        let zeros = (0..<661).map { Sample(wavelength: Double(340 + $0), irradiance: 0) }
        let reading = CaptureSupport.reading(samples: zeros)
        guard case .unavailable(let tm30) = reading.tm30, case .unavailable(let metrics) = reading.metrics else {
            Issue.record("a zero spectrum must be unavailable")
            return
        }
        #expect(tm30 == "No visible light was measured.")
        #expect(!metrics.isEmpty)
        #expect(Analyzer.statusNames(of: reading.raw) == (tm30: "no_signal", metrics: "no_signal"))
    }

    @Test func narrowSpectrumLacksCoverage() {
        let narrow = (0..<301).map { Sample(wavelength: Double(400 + $0), irradiance: 0.001) }
        let reading = CaptureSupport.reading(samples: narrow)
        guard case .unavailable(let tm30) = reading.tm30 else {
            Issue.record("TM-30 needs coverage of 380 to 780 nm")
            return
        }
        #expect(tm30 == "TM-30 needs a spectrum that covers 380 to 780 nm.")
        #expect(Analyzer.statusNames(of: reading.raw).tm30 == "no_coverage")
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics need no coverage of the visible range")
            return
        }
        #expect(metrics.minNm == 400)
        #expect(metrics.maxNm == 700)
    }

    @Test(arguments: [
        (Exposure.Status.under, "underexposed"), (.over, "saturated"), (.unknown, "exposure_unknown"),
    ])
    func exposureProblemsAreUnavailable(status: Exposure.Status, name: String) {
        for mode in [Exposure.Mode.automatic, .manual] {
            let reading = CaptureSupport.reading(mode: mode, status: status)
            guard case .unavailable(let tm30) = reading.tm30, case .unavailable(let metrics) = reading.metrics else {
                Issue.record("an exposure problem must make both analyses unavailable")
                return
            }
            #expect(!tm30.isEmpty && !metrics.isEmpty)
            #expect(Analyzer.statusNames(of: reading.raw) == (tm30: name, metrics: name))
        }
        let automatic = CaptureSupport.reading(mode: .automatic, status: status)
        let manual = CaptureSupport.reading(mode: .manual, status: status)
        if status != .unknown, case .unavailable(let a) = automatic.metrics, case .unavailable(let m) = manual.metrics {
            #expect(a.contains("while automatic exposure adjusts"))
            #expect(m.contains("manual exposure"))
        }
    }

}
}
