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

/// What the protocol engine delivers: one decoded device frame, before any colour analysis.
public struct RawReading: Sendable {
    public let device: String
    public let capturedAt: Date
    public let exposure: Exposure
    /// The whole native range, ascending in wavelength.
    public let samples: [Sample]
    /// The data frame exactly as received, including header and checksum.
    public let frame: [UInt8]
    /// The wavelength range chosen for the display; the analysis covers only this range.
    public let displayMinNm: Double
    public let displayMaxNm: Double

    public init(
        device: String, capturedAt: Date, exposure: Exposure, samples: [Sample], frame: [UInt8],
        displayMinNm: Double, displayMaxNm: Double
    ) {
        self.device = device
        self.capturedAt = capturedAt
        self.exposure = exposure
        self.samples = samples
        self.frame = frame
        self.displayMinNm = displayMinNm
        self.displayMaxNm = displayMaxNm
    }
}

public struct Hue: Sendable, Identifiable {
    public let number: Int
    public let rf: Double
    public let rcs: Double
    public let rhs: Double
    public let reference: CIEPoint
    public let test: CIEPoint
    public let color: RGB
    public var id: Int { number }

    public init(number: Int, rf: Double, rcs: Double, rhs: Double, reference: CIEPoint, test: CIEPoint, color: RGB) {
        self.number = number
        self.rf = rf
        self.rcs = rcs
        self.rhs = rhs
        self.reference = reference
        self.test = test
        self.color = color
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
        "light greyish red", "dark greyish yellow", "strong yellow green", "moderate yellowish green",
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

public struct Tm30Result: Sendable {
    public let cct, duv, x, y, u, v, ra, r9, rf, rg: Double
    /// 16 hue bins.
    public let hues: [Hue]
    /// 99 colour evaluation samples.
    public let samples: [CesSample]
    /// R1 to R14.
    public let cri: [CriSample]
    /// 401 points, 380 to 780 nm.
    public let spectrum: [SpectrumPoint]

    public init(
        cct: Double, duv: Double, x: Double, y: Double, u: Double, v: Double, ra: Double, r9: Double,
        rf: Double, rg: Double, hues: [Hue], samples: [CesSample], cri: [CriSample], spectrum: [SpectrumPoint]
    ) {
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

/// Illuminance and melanopicEdi are in lux, irradiance (over minNm to maxNm), blueLightHazard and par in
/// W/m2, blueLightEfficacy in W/lm and ppfd in umol/(m2 s). cct, duv and dominantWavelength are nil when
/// the CCT is outside 1000 to 25000 K or the colour is a purple, respectively.
public struct MetricsResult: Sendable {
    public let illuminance, irradiance, minNm, maxNm, x, y, u, v, peakWavelength: Double
    public let cct, duv, dominantWavelength: Double?
    public let spRatio, melanopicEdi, melanopicDer, blueLightHazard, blueLightEfficacy, par, ppfd: Double

    public init(
        illuminance: Double, irradiance: Double, minNm: Double, maxNm: Double, x: Double, y: Double,
        u: Double, v: Double, peakWavelength: Double, cct: Double?, duv: Double?, dominantWavelength: Double?,
        spRatio: Double, melanopicEdi: Double, melanopicDer: Double, blueLightHazard: Double,
        blueLightEfficacy: Double, par: Double, ppfd: Double
    ) {
        self.illuminance = illuminance
        self.irradiance = irradiance
        self.minNm = minNm
        self.maxNm = maxNm
        self.x = x
        self.y = y
        self.u = u
        self.v = v
        self.peakWavelength = peakWavelength
        self.cct = cct
        self.duv = duv
        self.dominantWavelength = dominantWavelength
        self.spRatio = spRatio
        self.melanopicEdi = melanopicEdi
        self.melanopicDer = melanopicDer
        self.blueLightHazard = blueLightHazard
        self.blueLightEfficacy = blueLightEfficacy
        self.par = par
        self.ppfd = ppfd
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
