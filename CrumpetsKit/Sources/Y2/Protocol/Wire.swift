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
    /// The longest frame any length field can describe.
    static let maxFrameLength = 19 + 9 + 2 * 65536

    static func checksum(_ bytes: some Sequence<UInt8>) -> UInt8 {
        bytes.reduce(0) { $0 &+ $1 }
    }

    static func buildMessage(_ type: UInt8, _ data: [UInt8] = []) -> [UInt8] {
        let length = 9 + data.count
        var message: [UInt8] = [0xCC, 0x01, UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), UInt8((length >> 16) & 0xFF), type]
        message += data
        message.append(checksum(message))
        message += [0x0D, 0x0A]
        return message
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

    /// Decodes the payload of a GET_DATA frame: 19 bytes of header followed by one obfuscated 16-bit
    /// value per wavelength from `minNm` upward. Returns nil when the payload size is not
    /// 19 plus an even number of bytes; throws when the sample count differs from the device range.
    static func decodeSpectrum(_ data: [UInt8], minNm: Double, maxNm: Double) throws -> Spectrum? {
        guard data.count > spectrumInfoSize, (data.count - spectrumInfoSize) % 2 == 0 else { return nil }
        let count = (data.count - spectrumInfoSize) / 2
        if Double(count) != maxNm - minNm + 1 {
            throw ProtocolError.read(reason: "Spectrum length differs from the reported wavelength range")
        }
        let exposureTime = Float(uint32LE(data, 1)) / 1000.0
        let encodedExponent = UInt16(data[5]) << 8 | UInt16(data[6])
        let serial = uint32LE(data, 7)
        let info = uint64LE(data, 11)
        let exposureBits = exposureTime.bitPattern
        let common = exposureBits.byteSwapped ^ UInt32(truncatingIfNeeded: info >> 16)
        let keyA = UInt16(truncatingIfNeeded: UInt64(common ^ ((exposureBits ^ serial) >> 16) ^ serial) ^ info)
        let keyB = UInt16(truncatingIfNeeded: (common >> 16) ^ exposureBits ^ serial)
        let exponent = encodedExponent ^ 8848
        let scale = powf(10.0, Float(exponent))
        var samples: [Sample] = []
        samples.reserveCapacity(count)
        for i in 0..<count {
            let encoded = uint16LE(data, spectrumInfoSize + 2 * i)
            let value = encoded ^ (i < count / 2 ? keyA : keyB)
            samples.append(Sample(wavelength: minNm + Double(i), irradiance: Double(Float(value) / scale)))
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
