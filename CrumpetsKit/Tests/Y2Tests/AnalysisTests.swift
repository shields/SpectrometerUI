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
        measurement.nativeSpd = native
        measurement.exposure.fromDevice = false
        measurement.exposure.status = .Normal
        return measurement
    }

    @Test(arguments: [true, false])
    func readingMatchesDirectColorCoreComputation(native: Bool) throws {
        let reading = CaptureSupport.reading(
            mode: native ? .automatic : .manual, displayMinNm: native ? 340 : 470, displayMaxNm: native ? 1000 : 630)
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
        for bin in 0..<16 {
            #expect(tm30.hues[bin].rf == report.details.rfHj[bin])
            #expect(tm30.hues[bin].rcs == report.details.rcsHj[bin])
            #expect(tm30.hues[bin].rhs == report.details.rhsHj[bin])
            #expect(tm30.hues[bin].reference.x == report.details.cvgReference[bin].first)
            #expect(tm30.hues[bin].test.y == report.details.cvgTest[bin].second)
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
        #expect(metrics.minNm == (native ? 340 : 470))
        #expect(metrics.maxNm == (native ? 1000 : 630))
        for value in [
            metrics.illuminance, metrics.melanopicEdi, metrics.melanopicDer, metrics.spRatio,
            metrics.blueLightHazard, metrics.blueLightEfficacy, metrics.par, metrics.ppfd,
        ] {
            #expect(value.isFinite && value > 0)
        }
        let cct = try #require(metrics.cct)
        if native {
            #expect(abs(cct - tm30.cct) < 1)
        }
        #expect(metrics.duv != nil)
        if native {
            let spectrum = reading.samples
            var integral = 0.0
            for index in 1..<spectrum.count {
                integral +=
                    (spectrum[index].irradiance + spectrum[index - 1].irradiance) / 2
                    * (spectrum[index].wavelength - spectrum[index - 1].wavelength)
            }
            #expect(metrics.irradiance == integral)
        }
    }

    @Test func coloursMatchColorCoreTables() {
        let cri = Tm30.criSampleColors().pointee[13]
        #expect(Analyzer.criColor(13) == RGB(red: cri[0], green: cri[1], blue: cri[2]))
        let bin = Tm30.binColor(0)
        #expect(Analyzer.binColor(0) == RGB(red: bin[0], green: bin[1], blue: bin[2]))
        let sample = Tm30.sampleColors().pointee[98]
        #expect(Analyzer.sampleColor(98) == RGB(red: sample[0], green: sample[1], blue: sample[2]))
        let reading = CaptureSupport.reading()
        guard case .available(let tm30) = reading.tm30 else {
            Issue.record("TM-30 unavailable")
            return
        }
        #expect(tm30.cri[13].color == Analyzer.criColor(13))
        #expect(tm30.hues[0].color == Analyzer.binColor(0))
        #expect(tm30.samples[98].color == Analyzer.sampleColor(98))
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
        let reading = CaptureSupport.reading(displayMinNm: 400, displayMaxNm: 700, samples: narrow)
        guard case .unavailable(let tm30) = reading.tm30 else {
            Issue.record("TM-30 needs coverage of 380 to 780 nm")
            return
        }
        #expect(tm30 == "TM-30 needs a spectrum that covers 380 to 780 nm.")
        #expect(Analyzer.statusNames(of: reading.raw).tm30 == "no_coverage")
        if case .unavailable = reading.metrics {
            Issue.record("metrics need no coverage of the visible range")
        }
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

    @Test func displayRangeNarrowsTheMetricsButNotTheNativeSamples() throws {
        let reading = CaptureSupport.reading(displayMinNm: 470, displayMaxNm: 630)
        #expect(reading.samples.count == 661)
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics unavailable")
            return
        }
        #expect(metrics.minNm == 470)
        #expect(metrics.maxNm == 630)
    }
}
}
