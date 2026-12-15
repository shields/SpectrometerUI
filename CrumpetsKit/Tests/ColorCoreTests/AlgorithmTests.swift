// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import ColorCore
import CxxStdlib
import Foundation
import Testing

private let tm30Cases: [GeneratedCase] = [2700.0, 3000.0, 4200.0, 4500.0, 4800.0, 6500.0].flatMap {
    [GeneratedCase(kind: .blackBody, cct: $0), GeneratedCase(kind: .daylight, cct: $0)]
}

private let criGeneratedCases: [GeneratedCase] = [GeneratedKind.blackBody, .daylight].flatMap { kind in
    [2700.0, 4500.0, 6500.0].map { GeneratedCase(kind: kind, cct: $0) }
}

struct Temperature: Sendable, CustomTestStringConvertible {
    let kelvin: Double

    var testDescription: String { "\(Int(kelvin))K" }
}

struct DesignIntentCase: Sendable, CustomTestStringConvertible {
    let rf, rg, rcs, rfH1: Double
    let code: [Int]

    var testDescription: String { "Rf \(rf), Rg \(rg), Rcs,h1 \(rcs)%, Rf,h1 \(rfH1)" }
}

@Suite struct AlgorithmTests {
    @Test(arguments: Sample.allCases)
    func cctDuv(sample: Sample) throws {
        let spd = try sampleSpectrum(sample)
        let (cct, duv) = computeCCT(spd)
        let back = try referenceCctDuv(spd)
        compareNear(cct, back.cct, 0.05)
        compareNear(duv, back.duv, 2e-5)
    }

    @Test(arguments: [2500.0, 3000.0, 4000.0, 20000.0, 50000.0].map(Temperature.init))
    func blackBodyCctDuv(temperature: Temperature) throws {
        let spd = blackBodySpectrum(temperature.kelvin)
        let (cct, duv) = computeCCT(spd)
        let back = try referenceCctDuv(spd)
        compareNear(cct, back.cct, 1.0)
        compareNear(duv, back.duv, 1e-5)
    }

    @Test(arguments: [4000.0, 5000.0, 6500.0, 20000.0, 50000.0].map(Temperature.init))
    func daylightCctDuv(temperature: Temperature) throws {
        let spd = values(CieDIlluminantData.getSpd(temperature.kelvin))
        let (cct, duv) = computeCCT(spd)
        let back = try referenceCctDuv(spd)
        compareNear(cct, back.cct, 1.0)
        compareNear(duv, back.duv, 1e-5)
        #expect(back.duv > 0.0, "daylight DUV reference should be positive")
    }

    @Test func zeroSpectrum() {
        let zero = [Double](repeating: 0.0, count: limitedVisSize)
        let (cct, duv) = computeCCT(zero)
        #expect(fuzzyIsNull(cct), "zero spectrum CCT should be disabled")
        compareExact(duv, 0.0)

        var analysis = seededAnalysis(zero)
        Cri.compute(&analysis, visData(zero))
        Tm30.compute(&analysis, visData(zero))
        #expect(analysis.R.empty())
        #expect(analysis.tm30Rfi.empty())
    }

    @Test func alphaOpicEdisOfD65EqualItsIlluminance() throws {
        let script = """
            import colour
            sd = colour.SDS_ILLUMINANTS['D65'].copy().align(colour.SpectralShape(380, 780, 1))
            print(' '.join(f'{value:.17g}' for value in sd.values))

            """
        let d65 = try parseNumbers(runPython(script: script), count: limitedVisSize)
        let analysis = ColorCore.analyze(measurement(nativeSpectrum(d65)))
        compareNear(analysis.mder, 1.0, 5e-5)
        for edi in [analysis.sConeLux, analysis.mConeLux, analysis.lConeLux, analysis.rhodopicLux, analysis.melanopicLux] {
            compareNear(edi, analysis.lux, 5e-5 * analysis.lux)
        }
    }

    @Test(arguments: Sample.allCases)
    func dominantWavelength(sample: Sample) throws {
        let xyz = xyzFromSpdLimited(try sampleSpectrum(sample))
        let expected = try referenceDominantWavelength(xyz)
        compareNear(Helpers.dominantWavelength(xyz), expected, 1e-6)
    }

    @Test(arguments: [4000.0, 5000.0, 6500.0].map(Temperature.init))
    func cieDSeries(temperature: Temperature) throws {
        let cct = temperature.kelvin
        let script = """
            import sys
            import colour
            cct = float(sys.argv[1])
            xy = colour.temperature.CCT_to_xy_CIE_D(cct)
            sd = colour.sd_CIE_illuminant_D_series(xy, M1_M2_rounding=False, shape=colour.SpectralShape(380, 780, 1))
            values = [sd[w] for w in range(380, 781)]
            print(' '.join(f'{v:.12f}' for v in values))

            """
        let expected = try parseNumbers(
            runPython(script: script, arguments: [format17(cct)]), count: limitedVisSize)

        let sd = CieDIlluminantData.getSpd(cct)
        try #require(Int(sd.size()) == limitedVisSize)
        for (actual, reference) in zip(values(sd), expected) {
            compareNear(actual, reference, 1e-6)
        }
    }

    private func checkCri(_ spd: [Double]) throws {
        let expected = try referenceCri(spd)

        var analysis = seededAnalysis(spd)
        Cri.compute(&analysis, visData(spd))

        compareNear(analysis.Ra, expected.ra, 0.5)
        try #require(analysis.R.size() == 14)
        for (i, reference) in expected.r.enumerated() {
            compareNear(analysis.R[i], reference, 0.1)
        }
    }

    @Test(arguments: Sample.allCases)
    func cri(sample: Sample) throws {
        try checkCri(sampleSpectrum(sample))
    }

    @Test(arguments: criGeneratedCases)
    func criGenerated(generated: GeneratedCase) throws {
        try checkCri(generatedSpectrum(generated.kind, generated.cct))
    }

    private func compareTm30(_ spd: [Double]) throws {
        let expected = try referenceTm30(spd)

        var analysis = seededAnalysis(spd)
        compareNear(analysis.cct, expected.cct, 5.0)
        compareNear(analysis.duv, expected.duv, 5e-5)

        Tm30.compute(&analysis, visData(spd))
        compareNear(analysis.tm30Rf, expected.rf, 0.05)
        compareNear(analysis.tm30Rg, expected.rg, 0.05)
        try #require(Int(analysis.tm30Rfi.size()) == binCount)

        let optionalDetails = Tm30.analyze(visData(spd), analysis.cct)
        let details = try #require(optionalDetails.value)
        compareNear(details.rf, expected.rf, 0.05)
        compareNear(details.rg, expected.rg, 0.05)
        var ambiguous = [Bool](repeating: false, count: binCount)
        for s in 0..<sampleCount {
            compareNear(details.rfCes[s], expected.rfCes[s], 0.05)
            let bin = Int((details.referenceHue[s] / 22.5).rounded(.down)) % binCount
            let expectedBin = Int((expected.referenceHue[s] / 22.5).rounded(.down)) % binCount
            if bin == expectedBin {
                continue
            }
            let hue = expected.referenceHue[s]
            #expect(
                abs(hue - 22.5 * (hue / 22.5).rounded(.toNearestOrAwayFromZero)) < 0.5,
                "CES \(s + 1) is in bin \(bin + 1) instead of \(expectedBin + 1)")
            ambiguous[bin] = true
            ambiguous[expectedBin] = true
        }

        for i in 0..<binCount where !ambiguous[i] {
            compareNear(details.rfHj[i], expected.rfHj[i], 0.05)
            compareNear(details.rcsHj[i], expected.rcsHj[i], 0.1)
            compareNear(details.rhsHj[i], expected.rhsHj[i], 1e-3)
            compareNear(details.cvgReference[i].first, expected.cvgReference[i].wavelength, 1e-3)
            compareNear(details.cvgReference[i].second, expected.cvgReference[i].value, 1e-3)
            compareNear(details.cvgTest[i].first, expected.cvgTest[i].wavelength, 1e-3)
            compareNear(details.cvgTest[i].second, expected.cvgTest[i].value, 1e-3)
        }
    }

    @Test(arguments: Sample.allCases)
    func tm30(sample: Sample) throws {
        try compareTm30(sampleSpectrum(sample))
    }

    @Test(arguments: tm30Cases)
    func tm30Generated(generated: GeneratedCase) throws {
        try compareTm30(generatedSpectrum(generated.kind, generated.cct))
    }

    @Test func tm30Identity() throws {
        let spd = blackBodySpectrum(3000.0)
        let optionalDetails = Tm30.analyze(visData(spd), 3000.0)
        let details = try #require(optionalDetails.value)
        compareNear(details.rf, 100.0, 1e-3)
        compareNear(details.rg, 100.0, 1e-9)
        #expect([details.designIntent.preference, details.designIntent.vividness, details.designIntent.fidelity] == [1, 3, 1])
        for i in 0..<binCount {
            compareNear(details.rcsHj[i], 0.0, 1e-9)
            compareNear(details.rhsHj[i], 0.0, 1e-9)
            compareNear(details.cvgTest[i].first, details.cvgReference[i].first, 1e-9)
            compareNear(details.cvgTest[i].second, details.cvgReference[i].second, 1e-9)
        }
    }

    @Test(arguments: Sample.allCases)
    func colorVectorGraphicStartsAtTheBinCenter(sample: Sample) throws {
        let spd = try sampleSpectrum(sample)
        let (cct, _) = computeCCT(spd)
        let optionalDetails = Tm30.analyze(visData(spd), cct)
        let details = try #require(optionalDetails.value)
        for bin in 0..<binCount {
            let theta = (22.5 * Double(bin) + 11.25) * Double.pi / 180.0
            #expect(details.cvgReference[bin].first == cos(theta))
            #expect(details.cvgReference[bin].second == sin(theta))
            let norm = hypot(details.referenceAverages[bin].first, details.referenceAverages[bin].second)
            let da = details.testAverages[bin].first - details.referenceAverages[bin].first
            let db = details.testAverages[bin].second - details.referenceAverages[bin].second
            compareNear(details.cvgTest[bin].first - details.cvgReference[bin].first, da / norm, 1e-12)
            compareNear(details.cvgTest[bin].second - details.cvgReference[bin].second, db / norm, 1e-12)
        }
    }

    @Test(arguments: [
        DesignIntentCase(rf: 86, rg: 111, rcs: 6, rfH1: 85, code: [1, 2, 3]),
        DesignIntentCase(rf: 77, rg: 89, rcs: -22, rfH1: 60, code: [0, 0, 0]),
        DesignIntentCase(rf: 82, rg: 98, rcs: -10, rfH1: 81, code: [3, 0, 0]),
        DesignIntentCase(rf: 82, rg: 100, rcs: -9, rfH1: 83, code: [3, 0, 0]),
        DesignIntentCase(rf: 93, rg: 98, rcs: 0, rfH1: 96, code: [1, 0, 2]),
        DesignIntentCase(rf: 91, rg: 97, rcs: -3, rfH1: 92, code: [2, 0, 2]),
        DesignIntentCase(rf: 77.5, rg: 95, rcs: 0, rfH1: 50, code: [1, 0, 0]),
        DesignIntentCase(rf: 77.49, rg: 95, rcs: 0, rfH1: 50, code: [2, 0, 0]),
        DesignIntentCase(rf: 80, rg: 100, rcs: 14.5, rfH1: 50, code: [2, 3, 0]),
        DesignIntentCase(rf: 80, rg: 118, rcs: 14.5, rfH1: 50, code: [2, 1, 0]),
        DesignIntentCase(rf: 80, rg: 100, rcs: 14.49, rfH1: 50, code: [1, 3, 0]),
        DesignIntentCase(rf: 80, rg: 100, rcs: -1, rfH1: 50, code: [1, 0, 0]),
        DesignIntentCase(rf: 80, rg: 100, rcs: -1.5, rfH1: 50, code: [2, 0, 0]),
        DesignIntentCase(rf: 80, rg: 100, rcs: 15, rfH1: 50, code: [2, 3, 0]),
        DesignIntentCase(rf: 95, rg: 100, rcs: 0, rfH1: 0, code: [1, 3, 1]),
        DesignIntentCase(rf: 90, rg: 100, rcs: 0, rfH1: 89.5, code: [1, 3, 2]),
        DesignIntentCase(rf: 90, rg: 100, rcs: 0, rfH1: 89.49, code: [1, 3, 3]),
    ])
    func designIntent(row: DesignIntentCase) {
        let intent = Tm30.designIntent(row.rf, row.rg, row.rcs, row.rfH1)
        #expect([Int(intent.preference), Int(intent.vividness), Int(intent.fidelity)] == row.code)
        #expect(!(intent.preference == 1 && intent.vividness == 1))
    }

    @Test func designIntentNeverMeetsPreferenceOneAndVividnessOne() {
        for rcs in stride(from: -30.0, through: 40.0, by: 0.25) {
            for rg in [90.0, 100.0, 118.0, 125.0] {
                let intent = Tm30.designIntent(90.0, rg, rcs, 90.0)
                #expect(!(intent.preference == 1 && intent.vividness == 1), "Rg \(rg), Rcs,h1 \(rcs)")
            }
        }
    }

    @Test func photonBands() throws {
        let hcNa = 119.626565582
        let irradiance = 0.25
        func band(_ from: Double, _ to: Double) -> Double { irradiance * (to * to - from * from) / 2 / hcNa }
        let blue = band(400, 500), green = band(500, 600), red = band(600, 700), farRed = band(700, 800)

        let full = measurement((340...1000).map { Point(wavelength: Double($0), value: irradiance) })
        let analysis = ColorCore.analyze(full)
        compareNear(analysis.blueFlux, blue, 1e-12 * blue)
        compareNear(analysis.greenFlux, green, 1e-12 * green)
        compareNear(analysis.redFlux, red, 1e-12 * red)
        compareNear(analysis.farRedFlux, farRed, 1e-12 * farRed)
        #expect(analysis.ppfd == analysis.blueFlux + analysis.greenFlux + analysis.redFlux)
        compareNear(analysis.ppfd, blue + green + red, 1e-12 * analysis.ppfd)
        compareNear(analysis.par, irradiance * 300.0, 1e-12)
        let report = Metrics.report(full, analysis)
        try #require(report.status == .Ok)
        #expect(report.parAvailable && report.blueAvailable && report.greenAvailable && report.redAvailable)
        #expect(report.farRedAvailable)
        compareExact(report.par, analysis.par)
        compareExact(report.ppfd, analysis.ppfd)
        compareExact(report.farRedFlux, analysis.farRedFlux)
        compareExact(report.blueFlux, analysis.blueFlux)
        compareExact(report.greenFlux, analysis.greenFlux)
        compareExact(report.redFlux, analysis.redFlux)

        let file = measurement((380...780).map { Point(wavelength: Double($0), value: irradiance) })
        let fileReport = Metrics.report(file, ColorCore.analyze(file))
        try #require(fileReport.status == .Ok)
        #expect(!fileReport.farRedAvailable)
        compareExact(fileReport.farRedFlux, 0.0)
        #expect(fileReport.parAvailable && fileReport.blueAvailable)
        #expect(fileReport.greenAvailable && fileReport.redAvailable)
        compareNear(fileReport.ppfd, blue + green + red, 1e-12 * fileReport.ppfd)

        let late = measurement((401...700).map { Point(wavelength: Double($0), value: irradiance) })
        let lateReport = Metrics.report(late, ColorCore.analyze(late))
        try #require(lateReport.status == .Ok)
        #expect(!lateReport.parAvailable && !lateReport.blueAvailable)
        compareExact(lateReport.par, 0.0)
        compareExact(lateReport.ppfd, 0.0)
        compareExact(lateReport.blueFlux, 0.0)
        #expect(lateReport.greenAvailable && lateReport.redAvailable && !lateReport.farRedAvailable)
        compareNear(lateReport.greenFlux, green, 1e-12 * green)
        compareNear(lateReport.redFlux, red, 1e-12 * red)

        let early = measurement((400...699).map { Point(wavelength: Double($0), value: irradiance) })
        let earlyReport = Metrics.report(early, ColorCore.analyze(early))
        try #require(earlyReport.status == .Ok)
        #expect(!earlyReport.parAvailable && !earlyReport.redAvailable)
        compareExact(earlyReport.par, 0.0)
        compareExact(earlyReport.ppfd, 0.0)
        compareExact(earlyReport.redFlux, 0.0)
        #expect(earlyReport.blueAvailable && earlyReport.greenAvailable && !earlyReport.farRedAvailable)
        compareNear(earlyReport.blueFlux, blue, 1e-12 * blue)
        compareNear(earlyReport.greenFlux, green, 1e-12 * green)

        for (range, blueAvailable, redAvailable) in [(501...800, false, true), (400...599, true, false)] {
            let narrow = measurement(range.map { Point(wavelength: Double($0), value: irradiance) })
            let narrowReport = Metrics.report(narrow, ColorCore.analyze(narrow))
            try #require(narrowReport.status == .Ok, "\(range)")
            #expect(!narrowReport.parAvailable && !narrowReport.greenAvailable, "\(range)")
            compareExact(narrowReport.greenFlux, 0.0)
            #expect(narrowReport.blueAvailable == blueAvailable, "\(range)")
            #expect(narrowReport.redAvailable == redAvailable, "\(range)")
        }

        for (edge, parWeight) in [(400, 0.5), (500, 1.0), (600, 1.0), (700, 0.5), (800, 0.0)] {
            let spike = measurement((340...1000).map { Point(wavelength: Double($0), value: $0 == edge ? 1.0 : 0.0) })
            let spikeAnalysis = ColorCore.analyze(spike)
            let half = Double(edge) / 2 / hcNa
            let fluxes = [
                spikeAnalysis.blueFlux, spikeAnalysis.greenFlux, spikeAnalysis.redFlux, spikeAnalysis.farRedFlux,
            ]
            for (band, flux) in fluxes.enumerated() {
                let from = 400 + 100 * band
                compareNear(flux, edge == from || edge == from + 100 ? half : 0.0, 1e-15)
            }
            compareNear(spikeAnalysis.ppfd, parWeight * 2 * half, 1e-15)
            compareNear(spikeAnalysis.par, parWeight, 1e-15)
        }
    }

    @Test func tm30Report() throws {
        let led1 = try sampleSpectrum(.led1)
        let reading = measurement(
            nativeSpectrum(led1, from: 340, to: 1000),
            exposure: exposureInfo(frame: false, mode: "", status: "NORMAL"))
        let report = Tm30.report(reading)
        try #require(report.status == .Ok)
        #expect(Tm30.reason(report.status, reading) == nil)

        let (cct, duv) = computeCCT(led1)
        compareNear(report.cct, cct, 1e-9)
        compareNear(report.duv, duv, 1e-9)
        let optionalDetails = Tm30.analyze(visData(led1), cct)
        let details = try #require(optionalDetails.value)
        compareNear(report.details.rf, details.rf, 1e-9)
        compareNear(report.details.rg, details.rg, 1e-9)

        var cri = Analysis()
        Cri.compute(&cri, visData(led1))
        compareNear(report.ra, cri.Ra, 1e-9)
        compareNear(report.r9, cri.R[8], 1e-9)
        for i in 0..<Int(Tm30.CRI_SAMPLE_COUNT) {
            compareNear(report.criR[i], cri.R[i], 1e-9)
        }

        let xyz = xyzFromSpdLimited(led1)
        compareNear(report.x, xyz.X / (xyz.X + xyz.Y + xyz.Z), 1e-12)
        compareNear(report.u, 4.0 * xyz.X / (xyz.X + 15.0 * xyz.Y + 3.0 * xyz.Z), 1e-12)
        compareNear(report.v, 9.0 * xyz.Y / (xyz.X + 15.0 * xyz.Y + 3.0 * xyz.Z), 1e-12)
        #expect(Int(report.details.test.size()) == limitedVisSize)
        #expect(Int(report.details.reference.size()) == limitedVisSize)

        let file = measurement(nativeSpectrum(led1))
        #expect(Tm30.report(file).status == .Ok)

        for kelvin in [1700.0, 24000.0] {
            let blackBody = measurement(nativeSpectrum(blackBodySpectrum(kelvin)))
            #expect(Tm30.report(blackBody).status == .Ok)
        }
    }

    @Test(arguments: Tm30StatusCase.all)
    func tm30ReportStatus(row: Tm30StatusCase) throws {
        let reading = measurement(
            try row.spectrum(),
            exposure: exposureInfo(frame: row.frame, mode: "", status: row.exposure))
        let report = Tm30.report(reading)
        #expect(report.status == row.status)
        #expect(Tm30.reason(report.status, reading) != nil)
        compareExact(report.details.rf, 0.0)
    }

    @Test(arguments: [1155.0, 1500.0])
    func tm30ReportCoversLowCct(kelvin: Double) throws {
        let reading = measurement(
            nativeSpectrum(blackBodySpectrum(kelvin)),
            exposure: exposureInfo(frame: false, mode: "", status: "NORMAL"))
        let report = Tm30.report(reading)
        try #require(report.status == .Ok)
        compareNear(report.cct, kelvin, 0.5)
        compareNear(report.details.rf, 100.0, 0.05)
        compareNear(report.ra, 100.0, 0.05)
        for i in 0..<Int(Tm30.CRI_SAMPLE_COUNT) {
            compareNear(report.criR[i], 100.0, 0.05)
        }
    }

    @Test func criSampleColors() {
        let colors = Tm30.criSampleColors().pointee
        func dominant(_ sample: Int) -> Int {
            let rgb = colors[sample - 1]
            let channels = [rgb[0], rgb[1], rgb[2]]
            var best = 0
            for i in 1..<3 where channels[i] > channels[best] {
                best = i
            }
            return best
        }
        #expect(dominant(9) == 0)
        #expect(dominant(11) == 1)
        #expect(dominant(12) == 2)
        #expect((0..<3).contains { colors[0][$0] != colors[1][$0] })
    }

    @Test func visibleValuesNeedTheSpectrumFrom380To780nm() throws {
        for (range, covers) in [(380...780, true), (340...1000, true), (381...1000, false), (340...779, false)] {
            let flat = measurement(range.map { Point(wavelength: Double($0), value: 0.01) })
            let report = Metrics.report(flat, ColorCore.analyze(flat))
            try #require(report.status == .Ok, "\(range)")
            #expect(report.visibleAvailable == covers, "\(range)")
            let visible = [
                report.illuminance, report.x, report.y, report.u, report.v, report.cct, report.duv,
                report.dominantWavelength, report.spRatio, report.sConeEdi, report.mConeEdi, report.lConeEdi,
                report.rhodopicEdi, report.melanopicEdi, report.melanopicDer,
            ]
            if covers {
                #expect(report.illuminance > 0 && report.x > 0 && report.cct > 0 && report.melanopicEdi > 0, "\(range)")
            } else {
                #expect(visible.allSatisfy { $0 == 0 }, "\(range)")
            }
            #expect(report.irradiance > 0 && report.peakWavelength > 0, "\(range)")
        }
    }

    @Test func metricsReport() throws {
        let led1 = try sampleSpectrum(.led1)
        var (reading, analysis) = metricsMeasurement(led1)
        reading.exposure = exposureInfo(frame: true, mode: "", status: "NORMAL")
        var report = Metrics.report(reading, analysis)
        try #require(report.status == .Ok)
        #expect(Metrics.reason(report.status, reading) == nil)
        compareExact(report.illuminance, analysis.lux)
        compareExact(report.cct, analysis.cct)
        compareExact(report.duv, analysis.duv)
        compareExact(report.dominantWavelength, analysis.dominantWavelength)
        #expect(report.dominantWavelength > 0.0)
        compareExact(report.sConeEdi, 250.0)
        compareExact(report.mConeEdi, 350.0)
        compareExact(report.lConeEdi, 450.0)
        compareExact(report.rhodopicEdi, 300.0)
        compareExact(report.melanopicEdi, 400.0)
        compareExact(report.melanopicDer, 400.0 / analysis.lux)
        compareExact(report.spRatio, 1.5)
        compareExact(report.par, 2.0)
        compareExact(report.ppfd, 9.0)
        compareExact(report.blueFlux, 2.0)
        compareExact(report.greenFlux, 3.0)
        compareExact(report.redFlux, 4.0)
        #expect(report.parAvailable && report.blueAvailable && report.greenAvailable && report.redAvailable)
        #expect(report.farRedAvailable == false)
        compareExact(report.farRedFlux, 0.0)
        compareExact(report.peakWavelength, analysis.peakWavelength)
        let denominator = analysis.X + 15.0 * analysis.Y + 3.0 * analysis.Z
        compareNear(report.u, 4.0 * analysis.X / denominator, 1e-12)
        compareNear(report.v, 9.0 * analysis.Y / denominator, 1e-12)

        let flat = [Double](repeating: 0.5, count: limitedVisSize)
        report = reportOf(flat)
        try #require(report.status == .Ok)
        compareNear(report.irradiance, 200.0, 1e-9)

        var purple = [Double](repeating: 0.0, count: limitedVisSize)
        purple[420 - 380] = 1.0
        purple[680 - 380] = 3.0
        report = reportOf(purple)
        try #require(report.status == .Ok)
        compareExact(report.dominantWavelength, 0.0)

        var tinted = blackBodySpectrum(3000.0)
        tinted[530 - 380] += 40.0 * tinted.max()!
        let far = metricsMeasurement(tinted)
        report = Metrics.report(far.measurement, far.analysis)
        #expect(
            far.analysis.duv > 0.05 && far.analysis.cct > 1000.0 && far.analysis.cct < 25000.0,
            "\(far.analysis.cct) K, Duv \(far.analysis.duv)")
        compareExact(report.cct, far.analysis.cct)
        compareExact(report.duv, far.analysis.duv)

        var green = [Double](repeating: 0.0, count: limitedVisSize)
        green[530 - 380] = 1.0
        report = reportOf(green)
        compareNear(report.dominantWavelength, 530.0, 1.0)

        report = reportOf(blackBodySpectrum(800.0))
        try #require(report.status == .Ok)
        compareExact(report.cct, 0.0)
    }

    @Test func exposureReasons() {
        var reading = ColorCore.Measurement()
        reading.exposure.mode = .Automatic
        for status in [Metrics.Status.Underexposed, .Saturated] {
            #expect(reasonText(Metrics.reason(status, reading)).contains("while automatic exposure adjusts"))
        }
        #expect(reasonText(Tm30.reason(.Saturated, reading)).contains("while automatic exposure adjusts"))
        reading.exposure.mode = .Manual
        for status in [Metrics.Status.Underexposed, .Saturated] {
            #expect(reasonText(Metrics.reason(status, reading)).contains("manual exposure"))
        }
    }

    @Test(arguments: MetricsStatusCase.all)
    func metricsStatus(row: MetricsStatusCase) throws {
        let spd = try sampleSpectrum(.led1).map { $0 * row.scale }
        var (reading, analysis) = metricsMeasurement(spd)
        reading.exposure = exposureInfo(frame: row.frame, mode: "", status: row.exposure)
        let report = Metrics.report(reading, analysis)
        #expect(report.status == row.status)
        #expect((Metrics.reason(report.status, reading) == nil) == (row.status == .Ok))
        if row.status != .Ok {
            compareExact(report.illuminance, 0.0)
        }
    }
}

struct Tm30StatusCase: Sendable, CustomTestStringConvertible {
    let name: String
    let spectrum: @Sendable () throws -> [Point]
    let exposure: String
    let frame: Bool
    let status: Tm30.Status

    var testDescription: String { name }

    static let all: [Tm30StatusCase] = [
        Tm30StatusCase(name: "empty", spectrum: { [] }, exposure: "NORMAL", frame: false, status: .NoCoverage),
        Tm30StatusCase(
            name: "starts at 400 nm", spectrum: { nativeSpectrum(try sampleSpectrum(.led1), from: 400, to: 780) },
            exposure: "NORMAL", frame: false, status: .NoCoverage),
        Tm30StatusCase(
            name: "ends at 770 nm", spectrum: { nativeSpectrum(try sampleSpectrum(.led1), from: 380, to: 770) },
            exposure: "NORMAL", frame: false, status: .NoCoverage),
        Tm30StatusCase(
            name: "zero", spectrum: { nativeSpectrum([Double](repeating: 0.0, count: limitedVisSize)) },
            exposure: "NORMAL", frame: false, status: .NoSignal),
        Tm30StatusCase(
            name: "too faint for a chromaticity",
            spectrum: { nativeSpectrum(try sampleSpectrum(.led1).map { $0 * 1e-30 }) },
            exposure: "NORMAL", frame: false, status: .NoSignal),
        Tm30StatusCase(
            name: "NaN", spectrum: { nativeSpectrum([Double](repeating: .nan, count: limitedVisSize)) },
            exposure: "NORMAL", frame: false, status: .NotFinite),
        Tm30StatusCase(
            name: "underexposed", spectrum: { nativeSpectrum(try sampleSpectrum(.led1)) },
            exposure: "UNDER", frame: false, status: .Underexposed),
        Tm30StatusCase(
            name: "saturated", spectrum: { nativeSpectrum(try sampleSpectrum(.led1)) },
            exposure: "OVER", frame: false, status: .Saturated),
        Tm30StatusCase(
            name: "800 K", spectrum: { nativeSpectrum(blackBodySpectrum(800.0)) },
            exposure: "NORMAL", frame: false, status: .CctOutOfRange),
        Tm30StatusCase(
            name: "40000 K", spectrum: { nativeSpectrum(blackBodySpectrum(40000.0)) },
            exposure: "NORMAL", frame: false, status: .CctOutOfRange),
        Tm30StatusCase(
            name: "1100 K", spectrum: { nativeSpectrum(blackBodySpectrum(1100.0)) },
            exposure: "NORMAL", frame: false, status: .CctOutOfRange),
        Tm30StatusCase(
            name: "unknown exposure", spectrum: { nativeSpectrum(try sampleSpectrum(.led1)) },
            exposure: "unknown", frame: false, status: .ExposureUnknown),
        Tm30StatusCase(
            name: "device frame without a status", spectrum: { nativeSpectrum(try sampleSpectrum(.led1)) },
            exposure: "", frame: true, status: .ExposureUnknown),
    ]
}

struct MetricsStatusCase: Sendable, CustomTestStringConvertible {
    let name: String
    let exposure: String
    let frame: Bool
    let scale: Double
    let status: Metrics.Status

    var testDescription: String { name }

    static let all: [MetricsStatusCase] = [
        MetricsStatusCase(name: "file", exposure: "", frame: false, scale: 1.0, status: .Ok),
        MetricsStatusCase(name: "zero", exposure: "NORMAL", frame: true, scale: 0.0, status: .NoSignal),
        MetricsStatusCase(name: "negative", exposure: "NORMAL", frame: true, scale: -1.0, status: .NoSignal),
        MetricsStatusCase(
            name: "too faint for a chromaticity", exposure: "NORMAL", frame: true, scale: 1e-30, status: .NoSignal),
        MetricsStatusCase(name: "NaN", exposure: "NORMAL", frame: true, scale: .nan, status: .NotFinite),
        MetricsStatusCase(name: "underexposed", exposure: "UNDER", frame: true, scale: 1.0, status: .Underexposed),
        MetricsStatusCase(name: "saturated", exposure: "OVER", frame: true, scale: 1.0, status: .Saturated),
        MetricsStatusCase(
            name: "unknown exposure", exposure: "unknown", frame: true, scale: 1.0, status: .ExposureUnknown),
        MetricsStatusCase(
            name: "device frame without a status", exposure: "", frame: true, scale: 1.0, status: .ExposureUnknown),
    ]
}

// Fills the fields of Analysis that Metrics.report reads.
func metricsMeasurement(_ spd: [Double]) -> (measurement: ColorCore.Measurement, analysis: Analysis) {
    let reading = measurement(nativeSpectrum(spd))
    var analysis = Analysis()
    let xyz = xyzFromSpdLimited(spd)
    analysis.X = xyz.X
    analysis.Y = xyz.Y
    analysis.Z = xyz.Z
    analysis.sumXYZ = xyz.X + xyz.Y + xyz.Z
    analysis.x = xyz.X / analysis.sumXYZ
    analysis.y = xyz.Y / analysis.sumXYZ
    analysis.lux = 683.002 * xyz.Y
    (analysis.cct, analysis.duv) = computeCCT(spd)
    var peak = 0
    for i in 1..<spd.count where spd[i] > spd[peak] {
        peak = i
    }
    analysis.peakWavelength = Double(380 + peak)
    analysis.dominantWavelength = Helpers.dominantWavelength(xyz)
    analysis.spRatio = 1.5
    analysis.sConeLux = 250.0
    analysis.mConeLux = 350.0
    analysis.lConeLux = 450.0
    analysis.rhodopicLux = 300.0
    analysis.melanopicLux = 400.0
    analysis.mder = 400.0 / analysis.lux
    analysis.par = 2.0
    analysis.ppfd = 9.0
    analysis.blueFlux = 2.0
    analysis.greenFlux = 3.0
    analysis.redFlux = 4.0
    analysis.farRedFlux = 1.5
    return (reading, analysis)
}

func reportOf(_ spd: [Double]) -> Metrics.Report {
    let (reading, analysis) = metricsMeasurement(spd)
    return Metrics.report(reading, analysis)
}
