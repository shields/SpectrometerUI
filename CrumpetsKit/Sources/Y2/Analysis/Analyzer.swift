// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

internal import ColorCore

private let pointCount = 401

public enum Analyzer {
    /// Runs the TM-30, CRI and light-metrics analyses on a frame and builds the Swift result types.
    /// Called on the session's thread; it keeps no state.
    public static func analyze(_ raw: RawReading) -> Reading {
        let measurement = measurement(of: raw)
        let analysis = ColorCore.analyze(measurement)
        let tm30 = Tm30.report(measurement)
        let metrics = Metrics.report(measurement, analysis)

        let tm30Outcome: Tm30Outcome =
            tm30.status == .Ok
            ? .available(tm30Result(tm30))
            : .unavailable(text(Tm30.reason(tm30.status, measurement)))
        let metricsOutcome: MetricsOutcome =
            metrics.status == .Ok
            ? .available(metricsResult(metrics))
            : .unavailable(text(Metrics.reason(metrics.status, measurement)))
        return Reading(raw: raw, tm30: tm30Outcome, metrics: metricsOutcome)
    }

    /// The sRGB color of a TM-30 hue bin (0-based) for bar charts (ANSI/IES TM-30-24 Table B-1) and for the
    /// vectors of the color vector graphic (Table B-2), and of a CES sample (0-based).
    public static func barColor(_ bin: Int) -> RGB {
        precondition((0..<Int(Tm30.BIN_COUNT)).contains(bin), "TM-30 hue bin out of range")
        return rgb(Tm30.barColor(Int32(bin)))
    }

    public static func vectorColor(_ bin: Int) -> RGB {
        precondition((0..<Int(Tm30.BIN_COUNT)).contains(bin), "TM-30 hue bin out of range")
        return rgb(Tm30.vectorColor(Int32(bin)))
    }

    public static func sampleColor(_ sample: Int) -> RGB {
        precondition((0..<Int(Tm30.SAMPLE_COUNT)).contains(sample), "CES sample out of range")
        return rgb(Tm30.sampleColors().pointee[sample])
    }

    public static func criColor(_ sample: Int) -> RGB {
        precondition((0..<Int(Tm30.CRI_SAMPLE_COUNT)).contains(sample), "CRI sample out of range")
        return rgb(Tm30.criSampleColors().pointee[sample])
    }

    /// The status names that measurement.json records for an analysis that is unavailable, such as
    /// "no_signal"; "ok" for one that is available.
    static func statusNames(of raw: RawReading) -> (tm30: String, metrics: String) {
        let measurement = measurement(of: raw)
        let analysis = ColorCore.analyze(measurement)
        return (
            tm30Name(Tm30.report(measurement).status),
            metricsName(Metrics.report(measurement, analysis).status)
        )
    }

    private static func measurement(of raw: RawReading) -> ColorCore.Measurement {
        var spd = ColorCore.Data()
        spd.reserve(raw.samples.count)
        for sample in raw.samples {
            spd.push_back(Entry(first: sample.wavelength, second: sample.irradiance))
        }

        var result = ColorCore.Measurement()
        result.spd = spd
        result.exposure.fromDevice = !raw.frame.isEmpty
        result.exposure.mode =
            switch raw.exposure.mode {
            case .unknown: .Unknown
            case .manual: .Manual
            case .automatic: .Automatic
            }
        result.exposure.status =
            switch raw.exposure.status {
            case .normal: .Normal
            case .under: .Under
            case .over: .Over
            case .unknown: .Unknown
            }
        return result
    }

    private static func text(_ reason: UnsafePointer<CChar>?) -> String {
        guard let reason else {
            preconditionFailure("an unavailable analysis has no reason text")
        }
        return String(cString: reason)
    }

    private static func rgb(_ color: Tm30.Rgb) -> RGB {
        RGB(red: color[0], green: color[1], blue: color[2])
    }

    private static func point(_ entry: Entry) -> CIEPoint {
        CIEPoint(x: entry.first, y: entry.second)
    }

    private static func tm30Result(_ report: Tm30.Report) -> Tm30Result {
        let details = report.details
        let hues = (0..<Int(Tm30.BIN_COUNT)).map { bin in
            Hue(
                number: bin + 1, rf: details.rfHj[bin], rcs: details.rcsHj[bin], rhs: details.rhsHj[bin],
                reference: point(details.cvgReference[bin]), test: point(details.cvgTest[bin]),
                count: Int(details.binCount[bin]), barColor: barColor(bin), vectorColor: vectorColor(bin))
        }
        let samples = (0..<Int(Tm30.SAMPLE_COUNT)).map { sample in
            CesSample(number: sample + 1, rf: details.rfCes[sample], color: sampleColor(sample))
        }
        let cri = (0..<Int(Tm30.CRI_SAMPLE_COUNT)).map { sample in
            CriSample(number: sample + 1, r: report.criR[sample], color: criColor(sample))
        }
        precondition(
            Int(details.test.size()) == pointCount && Int(details.reference.size()) == pointCount,
            "TM-30 spectra must have 401 points")
        let spectrum = (0..<pointCount).map { index in
            SpectrumPoint(wavelength: 380 + Double(index), test: details.test[index], reference: details.reference[index])
        }
        return Tm30Result(
            cct: report.cct, duv: report.duv, x: report.x, y: report.y, u: report.u, v: report.v,
            ra: report.ra, r9: report.r9, rf: details.rf, rg: details.rg,
            designIntent: DesignIntent(
                preference: level(details.designIntent.preference), vividness: level(details.designIntent.vividness),
                fidelity: level(details.designIntent.fidelity)),
            hues: hues, samples: samples,
            cri: cri, spectrum: spectrum)
    }

    private static func level(_ value: Int32) -> Int? {
        value > 0 ? Int(value) : nil
    }

    private static func metricsResult(_ report: Metrics.Report) -> MetricsResult {
        let visible = report.visibleAvailable
        func ifVisible(_ value: Double) -> Double? { visible ? value : nil }
        return MetricsResult(
            irradiance: report.irradiance, minNm: report.minNm, maxNm: report.maxNm,
            peakWavelength: report.peakWavelength, coversVisible: visible,
            illuminance: ifVisible(report.illuminance), x: ifVisible(report.x), y: ifVisible(report.y),
            u: ifVisible(report.u), v: ifVisible(report.v),
            cct: visible && report.cct > 0 ? report.cct : nil, duv: visible && report.cct > 0 ? report.duv : nil,
            dominantWavelength: visible && report.dominantWavelength > 0 ? report.dominantWavelength : nil,
            spRatio: ifVisible(report.spRatio), sConeEdi: ifVisible(report.sConeEdi),
            mConeEdi: ifVisible(report.mConeEdi), lConeEdi: ifVisible(report.lConeEdi),
            rhodopicEdi: ifVisible(report.rhodopicEdi), melanopicEdi: ifVisible(report.melanopicEdi),
            melanopicDer: ifVisible(report.melanopicDer),
            par: report.parAvailable ? report.par : nil, ppfd: report.parAvailable ? report.ppfd : nil,
            blueFlux: report.blueAvailable ? report.blueFlux : nil,
            greenFlux: report.greenAvailable ? report.greenFlux : nil,
            redFlux: report.redAvailable ? report.redFlux : nil,
            farRedFlux: report.farRedAvailable ? report.farRedFlux : nil)
    }

    private static func tm30Name(_ status: Tm30.Status) -> String {
        switch status {
        case .Ok: "ok"
        case .NoCoverage: "no_coverage"
        case .NoSignal: "no_signal"
        case .Underexposed: "underexposed"
        case .Saturated: "saturated"
        case .ExposureUnknown: "exposure_unknown"
        case .CctOutOfRange: "cct_out_of_range"
        case .NotFinite: "not_finite"
        @unknown default: preconditionFailure("unknown TM-30 status")
        }
    }

    private static func metricsName(_ status: Metrics.Status) -> String {
        switch status {
        case .Ok: "ok"
        case .NoSignal: "no_signal"
        case .Underexposed: "underexposed"
        case .Saturated: "saturated"
        case .ExposureUnknown: "exposure_unknown"
        case .NotFinite: "not_finite"
        @unknown default: preconditionFailure("unknown metrics status")
        }
    }
}
