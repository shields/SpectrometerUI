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
            #expect(Wire.buildMessage(0x0D, [0x01, 0x02, 0x03, 0x04]) == [
                0xCC, 0x01, 0x0D, 0x00, 0x00, 0x0D, 0x01, 0x02, 0x03, 0x04, 0xF1, 0x0D, 0x0A,
            ])
            #expect(Wire.buildMessage(0x0C, [0x80, 0x84, 0x1E, 0x00]) == [
                0xCC, 0x01, 0x0D, 0x00, 0x00, 0x0C, 0x80, 0x84, 0x1E, 0x00, 0x08, 0x0D, 0x0A,
            ])
            let frame = Wire.buildMessage(0x33, [UInt8](repeating: 0, count: 300))
            #expect(frame.count == 309)
            #expect(frame.prefix(6) == [0xCC, 0x01, 0x35, 0x01, 0x00, 0x33])
            #expect(frame.suffix(3) == [0x36, 0x0D, 0x0A])
            #expect(Wire.littleEndian(2_000_000) == [0x80, 0x84, 0x1E, 0x00])
        }

        @Test func measurementKeysMatchTheDeviceTraces() {
            let keys = measurementKeys()
            #expect(keys.a == 0x3B6C)
            #expect(keys.b == 0x3635)
            #expect(measurement(first: 0, count: 661).count == 1350)
            #expect(measurement(first: 0, count: 660).count == 1348)
        }

        @Test(arguments: [(1000, 661), (0, 0), (5, 1), (1000, 4), (1000, 5), (0, 32_754)])
        func captureFrameMatchesMeasurement(first: Int, count: Int) {
            #expect(CaptureSupport.frame(first: first, count: count) == measurement(first: first, count: count))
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

        @Test func spectrumDecodingUsesEveryHeaderField() throws {
            var payload: [UInt8] = [
                0x02,
                0x04, 0x03, 0x02, 0x01,
                0x22, 0x93,
                0x13, 0xC8, 0x2A, 0x4F,
                0x61, 0x2A, 0xF3, 0xB7, 0x0E, 0x5D, 0x00, 0x00,
                0x68, 0xD8, 0x81, 0xDB, 0xE7, 0x6F, 0x18, 0x10, 0x2C, 0x82,
            ]
            let spectrum = try #require(try Wire.decodeSpectrum(payload, minNm: 380, maxNm: 384))
            #expect(spectrum.exposureStatus == 2)
            #expect(spectrum.exposureTime == Float(0x0102_0304) / 1000)
            #expect(spectrum.samples.map(\.wavelength) == [380, 381, 382, 383, 384])
            let values: [UInt16] = [1, 1000, 65_535, 32_768, 4660]
            #expect(spectrum.samples.map(\.irradiance) == values.map { Double(Float($0) / 1000) })

            payload[5] = 0x23
            let overflowed = try #require(try Wire.decodeSpectrum(payload, minNm: 380, maxNm: 384))
            #expect(overflowed.samples.map(\.irradiance) == [0, 0, 0, 0, 0])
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
