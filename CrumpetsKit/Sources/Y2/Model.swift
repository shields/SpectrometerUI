// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

public struct RGB: Sendable, Hashable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct CIEPoint: Sendable, Hashable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct Sample: Sendable, Hashable {
    public let wavelength: Double
    public let irradiance: Double

    public init(wavelength: Double, irradiance: Double) {
        self.wavelength = wavelength
        self.irradiance = irradiance
    }
}

public struct Exposure: Sendable, Hashable {
    public enum Mode: Sendable, Hashable {
        case unknown
        case manual
        case automatic
    }

    public enum Status: Sendable, Hashable {
        case normal
        case under
        case over
        case unknown

        public var text: String {
            switch self {
            case .normal: "Normal"
            case .under: "Under"
            case .over: "Over"
            case .unknown: "Unknown"
            }
        }
    }

    public let milliseconds: Double
    public let mode: Mode
    public let status: Status

    public init(milliseconds: Double, mode: Mode, status: Status) {
        self.milliseconds = milliseconds
        self.mode = mode
        self.status = status
    }

    /// The exposure time in whole milliseconds, such as "30 ms"; "<1 ms" for a positive time that rounds to zero;
    /// and "—" for a time that is zero, negative or not finite, which marks a bad data frame.
    public var timeText: String {
        guard milliseconds > 0, milliseconds.isFinite else { return "—" }
        let whole = milliseconds.rounded()
        return whole >= 1 ? "\(Int(whole)) ms" : "<1 ms"
    }
}

/// What the protocol engine delivers: one decoded device frame, before any color analysis.
public struct RawReading: Sendable {
    public let device: String
    public let capturedAt: Date
    public let exposure: Exposure
    /// The device's whole range, ascending in wavelength.
    public let samples: [Sample]
    /// The data frame exactly as received, including header and checksum.
    public let frame: [UInt8]

    public init(device: String, capturedAt: Date, exposure: Exposure, samples: [Sample], frame: [UInt8]) {
        self.device = device
        self.capturedAt = capturedAt
        self.exposure = exposure
        self.samples = samples
        self.frame = frame
    }
}

public struct Hue: Sendable, Identifiable {
    public let number: Int
    public let rf: Double
    public let rcs: Double
    public let rhs: Double
    public let reference: CIEPoint
    public let test: CIEPoint
    /// The number of color evaluation samples in the bin.
    public let count: Int
    /// ANSI/IES TM-30-24 Table B-1, for bar charts.
    public let barColor: RGB
    /// ANSI/IES TM-30-24 Table B-2, for the vectors of the color vector graphic.
    public let vectorColor: RGB
    public var id: Int { number }

    public init(
        number: Int, rf: Double, rcs: Double, rhs: Double, reference: CIEPoint, test: CIEPoint, count: Int,
        barColor: RGB, vectorColor: RGB
    ) {
        self.number = number
        self.rf = rf
        self.rcs = rcs
        self.rhs = rhs
        self.reference = reference
        self.test = test
        self.count = count
        self.barColor = barColor
        self.vectorColor = vectorColor
    }
}

public struct CesSample: Sendable, Identifiable {
    public let number: Int
    public let rf: Double
    public let color: RGB
    public var id: Int { number }

    public init(number: Int, rf: Double, color: RGB) {
        self.number = number
        self.rf = rf
        self.color = color
    }
}

/// One of the CIE 13.3 special indices R1 to R14.
public struct CriSample: Sendable, Identifiable {
    public let number: Int
    public let r: Double
    public let color: RGB
    public var id: Int { number }

    public static let names = [
        "light grayish red", "dark grayish yellow", "strong yellow green", "moderate yellowish green",
        "light bluish green", "light blue", "light violet", "light reddish purple", "strong red",
        "strong yellow", "strong green", "strong blue", "light yellowish pink (skin)", "moderate olive green (leaf)",
    ]
    public var name: String { Self.names[number - 1] }

    public init(number: Int, r: Double, color: RGB) {
        self.number = number
        self.r = r
        self.color = color
    }
}

/// Test and reference spectra at 1 nm from 380 nm, each scaled to a 10 degree Y of 100.
public struct SpectrumPoint: Sendable, Identifiable {
    public let wavelength: Double
    public let test: Double
    public let reference: Double
    public var id: Double { wavelength }

    public init(wavelength: Double, test: Double, reference: Double) {
        self.wavelength = wavelength
        self.test = test
        self.reference = reference
    }
}

/// The level (1 to 3) of each design intent of ANSI/IES TM-30-24 Table E-1 that a source meets, or nil for none.
public struct DesignIntent: Sendable, Equatable {
    public let preference, vividness, fidelity: Int?

    public init(preference: Int?, vividness: Int?, fidelity: Int?) {
        self.preference = preference
        self.vividness = vividness
        self.fidelity = fidelity
    }

    /// For example "P1 V2 F3"; "-" replaces the level of an intent that is not met, as in "P3 V- F-".
    public var code: String {
        func level(_ letter: String, _ value: Int?) -> String { letter + (value.map(String.init) ?? "-") }
        return [level("P", preference), level("V", vividness), level("F", fidelity)].joined(separator: " ")
    }
}

public struct Tm30Result: Sendable {
    public let cct, duv, x, y, u, v, ra, r9, rf, rg: Double
    public let designIntent: DesignIntent
    /// 16 hue bins.
    public let hues: [Hue]
    /// 99 color evaluation samples.
    public let samples: [CesSample]
    /// R1 to R14.
    public let cri: [CriSample]
    /// 401 points, 380 to 780 nm.
    public let spectrum: [SpectrumPoint]

    public init(
        cct: Double, duv: Double, x: Double, y: Double, u: Double, v: Double, ra: Double, r9: Double,
        rf: Double, rg: Double, designIntent: DesignIntent, hues: [Hue], samples: [CesSample], cri: [CriSample],
        spectrum: [SpectrumPoint]
    ) {
        self.designIntent = designIntent
        self.cct = cct
        self.duv = duv
        self.x = x
        self.y = y
        self.u = u
        self.v = v
        self.ra = ra
        self.r9 = r9
        self.rf = rf
        self.rg = rg
        self.hues = hues
        self.samples = samples
        self.cri = cri
        self.spectrum = spectrum
    }
}

/// The unavailable case carries the reason text for the user.
public enum Tm30Outcome: Sendable {
    case available(Tm30Result)
    case unavailable(String)
}

/// Illuminance and the α-opic EDIs (CIE S 026) are in lux, irradiance (over minNm to maxNm) and par in W/m2, and ppfd
/// and the photon fluxes of the ANSI/ASABE S640 bands in umol/(m2 s). A band's values are nil when the measurement
/// does not span the band: 400 to 700 nm for par and ppfd, 400 to 500, 500 to 600, 600 to 700 and 700 to 800 nm for
/// the blue, green, red and far-red fluxes. coversVisible is false when the measurement does not span 380 to 780 nm;
/// illuminance, the chromaticities, cct, duv, dominantWavelength, spRatio and the α-opic values are then nil. cct and duv
/// are also nil when the CCT is outside 1000 to 25000 K, and dominantWavelength when the color is a purple.
public struct MetricsResult: Sendable {
    public let irradiance, minNm, maxNm, peakWavelength: Double
    public let coversVisible: Bool
    public let illuminance, x, y, u, v, cct, duv, dominantWavelength: Double?
    public let spRatio, sConeEdi, mConeEdi, lConeEdi, rhodopicEdi, melanopicEdi, melanopicDer: Double?
    public let par, ppfd, blueFlux, greenFlux, redFlux, farRedFlux: Double?

    public init(
        irradiance: Double, minNm: Double, maxNm: Double, peakWavelength: Double, coversVisible: Bool,
        illuminance: Double?, x: Double?, y: Double?, u: Double?, v: Double?, cct: Double?, duv: Double?,
        dominantWavelength: Double?, spRatio: Double?, sConeEdi: Double?, mConeEdi: Double?, lConeEdi: Double?,
        rhodopicEdi: Double?, melanopicEdi: Double?, melanopicDer: Double?, par: Double?, ppfd: Double?, blueFlux: Double?,
        greenFlux: Double?, redFlux: Double?, farRedFlux: Double?
    ) {
        self.irradiance = irradiance
        self.minNm = minNm
        self.maxNm = maxNm
        self.coversVisible = coversVisible
        self.illuminance = illuminance
        self.x = x
        self.y = y
        self.u = u
        self.v = v
        self.peakWavelength = peakWavelength
        self.cct = cct
        self.duv = duv
        self.dominantWavelength = dominantWavelength
        self.spRatio = spRatio
        self.sConeEdi = sConeEdi
        self.mConeEdi = mConeEdi
        self.lConeEdi = lConeEdi
        self.rhodopicEdi = rhodopicEdi
        self.melanopicEdi = melanopicEdi
        self.melanopicDer = melanopicDer
        self.par = par
        self.ppfd = ppfd
        self.blueFlux = blueFlux
        self.greenFlux = greenFlux
        self.redFlux = redFlux
        self.farRedFlux = farRedFlux
    }
}

public enum MetricsOutcome: Sendable {
    case available(MetricsResult)
    case unavailable(String)
}

/// A device frame with its analysis.
public struct Reading: Sendable {
    public let raw: RawReading
    public let tm30: Tm30Outcome
    public let metrics: MetricsOutcome

    public var device: String { raw.device }
    public var capturedAt: Date { raw.capturedAt }
    public var exposure: Exposure { raw.exposure }
    public var samples: [Sample] { raw.samples }

    public init(raw: RawReading, tm30: Tm30Outcome, metrics: MetricsOutcome) {
        self.raw = raw
        self.tm30 = tm30
        self.metrics = metrics
    }
}

public struct Y2Error: Error, LocalizedError, Sendable, Equatable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) {
        self.message = message
    }
}

/// Rounds to `digits` significant digits and prints without an exponent, keeping the zeros that are significant, in
/// the POSIX locale: 1234 is "1230", 12.345 is "12.3", 3.2 is "3.20", 0.0012345 is "0.00123". A value that is not finite prints as
/// "nan", "inf" or "-inf".
public func significant(_ value: Double, _ digits: Int = 3) -> String {
    precondition(digits >= 1, "at least one significant digit")
    guard value.isFinite else { return value.isNaN ? "nan" : (value < 0 ? "-inf" : "inf") }
    if value == 0 { return "0" }
    // printf rounds a tie to even; every other displayed value rounds half away from zero.
    let scale = pow(10.0, Double(digits - 1) - floor(log10(abs(value))))
    let text = String(format: "%.\(digits - 1)e", (abs(value) * scale).rounded() / scale)
    let parts = text.split(separator: "e")
    let mantissa = parts[0].filter { $0 != "." }
    let exponent = Int(parts[1])!
    let sign = value < 0 ? "-" : ""
    let pointPosition = exponent + 1
    if pointPosition <= 0 {
        return "\(sign)0.\(String(repeating: "0", count: -pointPosition))\(mantissa)"
    }
    if mantissa.count <= pointPosition {
        return sign + mantissa + String(repeating: "0", count: pointPosition - mantissa.count)
    }
    return "\(sign)\(mantissa.prefix(pointPosition)).\(mantissa.dropFirst(pointPosition))"
}
