// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

extension SerializedTests {
    struct Wire_ {
        @Test func commandFramingHasLengthChecksumAndCRLF() {
            #expect(Wire.buildMessage(0x08, [0x18]) == [0xCC, 0x01, 0x0A, 0x00, 0x00, 0x08, 0x18, 0xF7, 0x0D, 0x0A])
            #expect(Wire.buildMessage(0x04) == [0xCC, 0x01, 0x09, 0x00, 0x00, 0x04, 0xDA, 0x0D, 0x0A])
            #expect(Wire.littleEndian(2_000_000) == [0x80, 0x84, 0x1E, 0x00])
        }

        @Test func measurementKeysMatchTheDeviceTraces() {
            let keys = measurementKeys()
            #expect(keys.a == 0x3B6C)
            #expect(keys.b == 0x3635)
            #expect(measurement(first: 0, count: 661).count == 1350)
            #expect(measurement(first: 0, count: 660).count == 1348)
        }

        @Test func spectrumDecodesObfuscatedSamples() throws {
            let frame = measurement(first: 1000, count: 661)
            let spectrum = try #require(try Wire.decodeSpectrum(Array(frame[6..<(frame.count - 3)]), minNm: 340, maxNm: 1000))
            #expect(spectrum.exposureStatus == 0)
            #expect(spectrum.exposureTime == 30)
            #expect(spectrum.samples.count == 661)
            for (index, sample) in spectrum.samples.enumerated() {
                #expect(sample.wavelength == Double(340 + index))
                #expect(sample.irradiance == Double(Float(1000 + index) / 1e6))
            }
        }

        @Test func spectrumLengthMustMatchTheRange() {
            let frame = measurement(first: 0, count: 660)
            #expect(throws: ProtocolError.self) {
                try Wire.decodeSpectrum(Array(frame[6..<(frame.count - 3)]), minNm: 340, maxNm: 1000)
            }
        }

        @Test func spectrumPayloadSizeIsNineteenPlusAnEvenCount() throws {
            #expect(try Wire.decodeSpectrum([UInt8](repeating: 0, count: 19), minNm: 340, maxNm: 1000) == nil)
            #expect(try Wire.decodeSpectrum([UInt8](repeating: 0, count: 20), minNm: 340, maxNm: 1000) == nil)
        }
    }
}
