// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import ColorCore
import CxxStdlib
import Foundation
import Testing

let limitedVisSize = Int(g_limitedVisSize)

struct Point: Sendable {
    let wavelength: Double
    let value: Double
}

enum Sample: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case led1 = "LED1"
    case led9 = "LED9"
    case sun = "Sun"

    var testDescription: String { rawValue }
}

enum GeneratedKind: String, Sendable {
    case blackBody
    case daylight
}

struct GeneratedCase: Sendable, CustomTestStringConvertible {
    let kind: GeneratedKind
    let cct: Double

    var testDescription: String { "\(kind.rawValue) \(Int(cct))K" }
}

struct ReferenceError: Error, CustomStringConvertible {
    let description: String
}

func visData(_ values: [Double]) -> VisData {
    var result = VisData()
    result.reserve(values.count)
    for value in values {
        result.push_back(value)
    }
    return result
}

func values(_ data: VisData) -> [Double] {
    var result: [Double] = []
    result.reserveCapacity(Int(data.size()))
    for value in data {
        result.append(value)
    }
    return result
}

func entries(_ points: [Point]) -> ColorCore.Data {
    var result = ColorCore.Data()
    for point in points {
        result.push_back(Entry(first: point.wavelength, second: point.value))
    }
    return result
}

func fuzzyIsNull(_ value: Double) -> Bool {
    abs(value) <= 0.000000000001
}

func fuzzyCompare(_ a: Double, _ b: Double) -> Bool {
    abs(a - b) * 1_000_000_000_000.0 <= min(abs(a), abs(b))
}

// A zero expected value needs a near-zero actual value, an infinite or NaN one an identical
// value, and anything else a relative difference of at most 1e-12.
func compareExact(
    _ actual: Double,
    _ expected: Double,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let equal: Bool
    if expected.isInfinite {
        equal = actual.isInfinite && (expected < 0) == (actual < 0)
    } else if expected.isNaN {
        equal = actual.isNaN
    } else if !fuzzyIsNull(expected) {
        equal = fuzzyCompare(actual, expected)
    } else {
        equal = fuzzyIsNull(actual)
    }
    #expect(equal, "\(actual) is not equal to \(expected)", sourceLocation: sourceLocation)
}

func compareNear(
    _ actual: Double,
    _ expected: Double,
    _ tolerance: Double,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(
        abs(actual - expected) <= tolerance,
        "\(actual) differs from \(expected) by more than \(tolerance)",
        sourceLocation: sourceLocation
    )
}

func format17(_ value: Double) -> String {
    String(format: "%.17g", value)
}

func splitFields(_ text: String) -> [Substring] {
    text.split(whereSeparator: { $0 == "," || $0.isWhitespace })
}

func loadSpectrumCsv(named name: String, valueColumn: Int) throws -> [Double] {
    guard let url = Bundle.module.url(forResource: name, withExtension: "csv") else {
        throw ReferenceError(description: "missing resource \(name).csv")
    }
    let text = try String(contentsOf: url, encoding: .utf8)
    var samples: [Point] = []
    for rawLine in text.split(whereSeparator: \.isNewline) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty {
            continue
        }
        let parts = splitFields(line)
        guard parts.count > valueColumn,
            let wavelength = Double(parts[0]),
            let value = Double(parts[valueColumn])
        else {
            throw ReferenceError(description: "malformed line in \(name).csv: \(line)")
        }
        samples.append(Point(wavelength: wavelength, value: value))
    }
    guard samples.count >= 2 else {
        throw ReferenceError(description: "\(name).csv has fewer than two samples")
    }

    if samples[0].wavelength > 380.0 {
        let (p0, p1) = (samples[0], samples[1])
        let slope = (p1.value - p0.value) / (p1.wavelength - p0.wavelength)
        samples.insert(Point(wavelength: 380.0, value: p0.value + slope * (380.0 - p0.wavelength)), at: 0)
    }
    if samples[samples.count - 1].wavelength < 780.0 {
        let (p0, p1) = (samples[samples.count - 2], samples[samples.count - 1])
        let slope = (p1.value - p0.value) / (p1.wavelength - p0.wavelength)
        samples.append(Point(wavelength: 780.0, value: p1.value + slope * (780.0 - p1.wavelength)))
    }

    var data = entries(samples)
    var interpolator = DataInterpolator(&data)
    return (380..<(380 + limitedVisSize)).map { interpolator.get(Double($0)) }
}

func sampleSpectrum(_ sample: Sample) throws -> [Double] {
    switch sample {
    case .led1: try loadSpectrumCsv(named: "CIE_illum_LEDs_1nm", valueColumn: 1)
    case .led9: try loadSpectrumCsv(named: "CIE_illum_LEDs_1nm", valueColumn: 9)
    case .sun: try loadSpectrumCsv(named: "Sun", valueColumn: 1)
    }
}

func blackBodySpectrum(_ temperature: Double) -> [Double] {
    (380..<(380 + limitedVisSize)).map { BlackBody.get(Double($0), temperature) }
}

func generatedSpectrum(_ kind: GeneratedKind, _ cct: Double) -> [Double] {
    switch kind {
    case .blackBody: blackBodySpectrum(cct)
    case .daylight: values(CieDIlluminantData.getSpd(cct))
    }
}

func xyzFromSpdLimited(_ spd: [Double]) -> XYZ {
    var xyz = XYZ()
    let table = CieXyz1931TwoDegData.data
    for (i, irradiance) in spd.enumerated() {
        let cie = table[20 + i]
        xyz.X += irradiance * cie.X
        xyz.Y += irradiance * cie.Y
        xyz.Z += irradiance * cie.Z
    }
    return xyz
}

func computeCCT(_ spd: [Double]) -> (cct: Double, duv: Double) {
    let result = Ohno2013.computeCCT(visData(spd))
    return (result.first, result.second)
}

func nativeSpectrum(_ spd: [Double], from firstNm: Int = 380, to lastNm: Int = 780) -> [Point] {
    guard firstNm <= lastNm else { return [] }
    return (firstNm...lastNm).map { nm in
        let index = nm - 380
        let value = index >= 0 && index < spd.count ? spd[index] : (spd.last ?? 0.0)
        return Point(wavelength: Double(nm), value: value)
    }
}

func exposureInfo(frame: Bool, mode: String, status: String) -> ExposureInfo {
    var info = ExposureInfo()
    info.fromDevice = frame
    info.mode = mode == "automatic" ? .Automatic : mode == "manual" ? .Manual : .Unknown
    info.status = status.isEmpty ? .Absent
        : status == "NORMAL" ? .Normal
        : status == "UNDER" ? .Under
        : status == "OVER" ? .Over
        : .Unknown
    return info
}

func measurement(_ points: [Point], exposure: ExposureInfo = ExposureInfo()) -> ColorCore.Measurement {
    var result = ColorCore.Measurement()
    result.nativeSpd = entries(points)
    result.exposure = exposure
    return result
}

func seededAnalysis(_ spd: [Double]) -> Analysis {
    var analysis = Analysis()
    let (cct, duv) = computeCCT(spd)
    analysis.cct = cct
    analysis.duv = duv
    return analysis
}

func reasonText(_ pointer: UnsafePointer<CChar>?) -> String {
    pointer.map { String(cString: $0) } ?? ""
}

// A cold uv cache downloads colour-science and scipy on the first run.
let pythonTimeout: TimeInterval = 300

func runPython(script: String, arguments: [String] = [], stdin: String = "") throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments =
        ["uv", "run", "--no-project", "--with", "colour-science", "--with", "scipy", "python3", "-c", script]
        + arguments

    let input = Pipe()
    let output = Pipe()
    let errorURL = FileManager.default.temporaryDirectory.appending(path: "ColorCoreTests-\(UUID().uuidString).log")
    FileManager.default.createFile(atPath: errorURL.path, contents: nil)
    let errorFile = try FileHandle(forWritingTo: errorURL)
    defer {
        try? errorFile.close()
        try? FileManager.default.removeItem(at: errorURL)
    }
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errorFile

    try process.run()
    let deadline = DispatchWorkItem { [process] in process.terminate() }
    DispatchQueue.global().asyncAfter(deadline: .now() + pythonTimeout, execute: deadline)
    defer { deadline.cancel() }
    try input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
    try input.fileHandleForWriting.close()
    let outputData = try output.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()

    guard process.terminationReason == .exit, process.terminationStatus == 0 else {
        let log = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
        if process.terminationReason == .uncaughtSignal, process.terminationStatus == SIGTERM {
            throw ReferenceError(description: "python reference did not finish within \(Int(pythonTimeout)) s: \(log)")
        }
        throw ReferenceError(
            description: "python reference failed with status \(process.terminationStatus): \(log)")
    }
    return String(decoding: outputData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

func parseNumbers(_ text: String, count: Int) throws -> [Double] {
    let parts = text.split(whereSeparator: \.isWhitespace)
    guard parts.count == count else {
        throw ReferenceError(description: "expected \(count) numbers, got \(parts.count)")
    }
    return try parts.map {
        guard let value = Double($0) else {
            throw ReferenceError(description: "not a number: \($0)")
        }
        return value
    }
}

func spectrumCsv(_ spd: [Double]) -> String {
    var csv = ""
    for (i, value) in spd.enumerated() {
        csv += "\(380 + i),\(format17(value))\n"
    }
    return csv
}

func referenceCctDuv(_ spd: [Double]) throws -> (cct: Double, duv: Double) {
    let script = """
        import sys, io, numpy as np, colour
        csv = sys.stdin.read()
        data = np.loadtxt(io.StringIO(csv), delimiter=',')
        sd = colour.SpectralDistribution(data[:, 1], data[:, 0])
        cmfs = colour.MSDS_CMFS['CIE 1931 2 Degree Standard Observer'].copy().align(colour.SpectralShape(360, 830, 1))
        XYZ = colour.colorimetry.msds_to_XYZ_integration(sd, cmfs=cmfs, shape=colour.SpectralShape(380, 780, 1))
        res = colour.temperature.XYZ_to_CCT_Ohno2013(XYZ, start=1000, end=100000, spacing=1.001)
        print(f'{res[0]:.12f} {res[1]:.12f}')

        """
    let out = try parseNumbers(runPython(script: script, stdin: spectrumCsv(spd)), count: 2)
    return (out[0], out[1])
}

func referenceDominantWavelength(_ xyz: XYZ) throws -> Double {
    let sum = xyz.X + xyz.Y + xyz.Z
    let x = fuzzyIsNull(sum) ? 0.0 : xyz.X / sum
    let y = fuzzyIsNull(sum) ? 0.0 : xyz.Y / sum
    let script = """
        import sys
        import numpy as np
        import colour
        xy = np.array([float(sys.argv[1]), float(sys.argv[2])])
        xy_n = np.array([1/3, 1/3])
        wl, xy_wl, xy_cw = colour.dominant_wavelength(xy, xy_n)
        print(f'{wl:.12f}')

        """
    return try parseNumbers(
        runPython(script: script, arguments: [format17(x), format17(y)]), count: 1)[0]
}

func referenceCri(_ spd: [Double]) throws -> (ra: Double, r: [Double]) {
    let script = """
        import sys, numpy as np, colour, tempfile
        from colour import SpectralDistribution
        csv = sys.stdin.read()
        tmp = tempfile.NamedTemporaryFile(delete=False, suffix='.csv')
        tmp.write(csv.encode('utf-8'))
        tmp.close()
        data = np.loadtxt(tmp.name, delimiter=',')
        sd = SpectralDistribution(data[:, 1], data[:, 0])
        res = colour.quality.colour_rendering_index(sd, additional_data=True)
        vals = [res.Q_a] + [res.Q_as[i].Q_a for i in range(1, 15)]
        print(' '.join(f'{v:.12f}' for v in vals))

        """
    let out = try parseNumbers(runPython(script: script, stdin: spectrumCsv(spd)), count: 15)
    return (out[0], Array(out[1...]))
}

struct Tm30Reference {
    var rf = 0.0
    var rg = 0.0
    var cct = 0.0
    var duv = 0.0
    var rfHj: [Double] = []
    var rcsHj: [Double] = []
    var rhsHj: [Double] = []
    var rfCes: [Double] = []
    var referenceHue: [Double] = []
    var cvgReference: [Point] = []
    var cvgTest: [Point] = []
}

let binCount = Int(Tm30.BIN_COUNT)
let sampleCount = Int(Tm30.SAMPLE_COUNT)

func referenceTm30(_ spd: [Double]) throws -> Tm30Reference {
    let script = """
        import sys, numpy as np, colour
        data = np.loadtxt(sys.stdin, delimiter=',')
        sd = colour.SpectralDistribution(data[:, 1], data[:, 0])
        res = colour.quality.colour_fidelity_index(sd, additional_data=True, method='ANSI/IES TM-30-18')
        h = res.colorimetry_data[1].JMh[:, 2]
        hues = np.radians([np.mean(h[res.bins == j]) for j in range(16)])
        ref = np.column_stack([np.cos(hues), np.sin(hues)])
        test = ref + (res.averages_test - res.averages_reference) / res.average_norms[:, None]
        vals = [res.R_f, res.R_g, res.CCT, res.D_uv, *res.R_fs, *res.R_cs, *res.R_hs, *res.R_s, *h, *ref.ravel(), *test.ravel()]
        print(' '.join(f'{v:.12f}' for v in vals))

        """
    let total = 4 + 3 * binCount + 2 * sampleCount + 4 * binCount
    let numbers = try parseNumbers(runPython(script: script, stdin: spectrumCsv(spd)), count: total)
    var next = 0
    func take(_ count: Int) -> [Double] {
        defer { next += count }
        return Array(numbers[next..<(next + count)])
    }
    func points(_ count: Int) -> [Point] {
        let flat = take(2 * count)
        return (0..<count).map { Point(wavelength: flat[2 * $0], value: flat[2 * $0 + 1]) }
    }
    var reference = Tm30Reference()
    reference.rf = take(1)[0]
    reference.rg = take(1)[0]
    reference.cct = take(1)[0]
    reference.duv = take(1)[0]
    reference.rfHj = take(binCount)
    reference.rcsHj = take(binCount)
    reference.rhsHj = take(binCount)
    reference.rfCes = take(sampleCount)
    reference.referenceHue = take(sampleCount)
    reference.cvgReference = points(binCount)
    reference.cvgTest = points(binCount)
    return reference
}
