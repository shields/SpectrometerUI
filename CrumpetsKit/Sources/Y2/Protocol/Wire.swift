// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

enum MessageType {
    static let stop: UInt8 = 0x04
    static let getDeviceID: UInt8 = 0x08
    static let setExposureMode: UInt8 = 0x0A
    static let getExposureMode: UInt8 = 0x0B
    static let setExposure: UInt8 = 0x0C
    static let getExposure: UInt8 = 0x0D
    static let getRange: UInt8 = 0x0F
    static let getData: UInt8 = 0x33
}

/// The three ways the engine fails, which differ in what recovery is still attempted.
enum ProtocolError: Error {
    /// The device did not answer within the interval.
    case timeout(String)
    /// The device sent something wrong; the closing STOP is still attempted.
    case read(String)
    /// The session cannot continue and no further command is sent.
    case fatal(String)

    static func read(reason: String) -> ProtocolError {
        .read("Unable to read from the device: " + reason)
    }

    var text: String {
        switch self {
        case .timeout(let text), .read(let text), .fatal(let text): text
        }
    }
}

enum Wire {
    static let spectrumInfoSize = 19
    /// The longest GET_DATA frame, with a sample for each of the 65,536 wavelengths a 16-bit range can span.
    static let maxFrameLength = 19 + 9 + 2 * 65536

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt8 {
        bytes.reduce(0) { $0 &+ $1 }
    }

    static func buildMessage(_ type: UInt8, _ data: [UInt8] = []) -> [UInt8] {
        let length = UInt32(truncatingIfNeeded: 9 + data.count)
        var frame: [UInt8] = [0xCC, 0x01, UInt8(truncatingIfNeeded: length), UInt8(truncatingIfNeeded: length >> 8),
                              UInt8(truncatingIfNeeded: length >> 16), type]
        frame += data
        frame.append(checksum(frame))
        frame += [0x0D, 0x0A]
        return frame
    }

    static func littleEndian(_ value: UInt32) -> [UInt8] {
        (0..<4).map { UInt8((value >> (8 * UInt32($0))) & 0xFF) }
    }

    static func uint16LE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func uint32LE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
    }

    static func uint64LE(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        (0..<8).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * UInt64($1)) }
    }

    struct Spectrum {
        var exposureStatus: UInt8
        var exposureTime: Float
        var samples: [Sample]
    }

    /// Decodes the payload of a GET_DATA frame: 19 bytes of header followed by one obfuscated 16-bit value per
    /// wavelength from `minNm` upward. Returns nil unless the payload is 19 bytes plus a positive even number of
    /// bytes; throws when the sample count differs from the device range.
    static func decodeSpectrum(_ data: [UInt8], minNm: Double, maxNm: Double) throws -> Spectrum? {
        let count = data.count
        guard count > spectrumInfoSize, (count - spectrumInfoSize).isMultiple(of: 2) else { return nil }
        let sampleCount = (count - spectrumInfoSize) / 2
        guard Double(sampleCount) == maxNm - minNm + 1 else {
            throw ProtocolError.read(reason: "Spectrum length differs from the reported wavelength range")
        }

        let exposureTime = Float(uint32LE(data, 1)) / 1000
        let timeBits = exposureTime.bitPattern
        let timeHigh = UInt16(truncatingIfNeeded: timeBits >> 16)
        let timeLow = UInt16(truncatingIfNeeded: timeBits)
        let serial = uint32LE(data, 7)
        let serialHigh = UInt16(truncatingIfNeeded: serial >> 16)
        let serialLow = UInt16(truncatingIfNeeded: serial)
        let info = uint64LE(data, 11)
        let info0 = UInt16(truncatingIfNeeded: info)
        let info1 = UInt16(truncatingIfNeeded: info >> 16)
        let info2 = UInt16(truncatingIfNeeded: info >> 32)
        let firstMask = (timeHigh ^ timeHigh.byteSwapped) ^ (serialHigh ^ serialLow) ^ (info0 ^ info1)
        let secondMask = (timeLow ^ timeLow.byteSwapped) ^ serialLow ^ info2

        let scaleExponent = (UInt16(data[5]) << 8 | UInt16(data[6])) ^ 0x2290
        let divisor = Float(pow(10.0, Double(scaleExponent)))

        let samples = (0..<sampleCount).map { index in
            let mask = index < sampleCount / 2 ? firstMask : secondMask
            let value = uint16LE(data, spectrumInfoSize + 2 * index) ^ mask
            return Sample(wavelength: minNm + Double(index), irradiance: Double(Float(value) / divisor))
        }
        return Spectrum(exposureStatus: data[0], exposureTime: exposureTime, samples: samples)
    }
}

extension Duration {
    var wholeMilliseconds: Int {
        let (seconds, attoseconds) = components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}

func string(fromCString buffer: [CChar]) -> String {
    String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}
