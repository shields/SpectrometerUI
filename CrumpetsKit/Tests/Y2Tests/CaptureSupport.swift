// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

enum CaptureSupport {
    static let device = "Y21B7W10034CCPD"
    static let capturedAt = Date(timeIntervalSince1970: 1_767_323_045.678)

    /// A synthetic 0x33 data frame of 661 samples from 340 nm, each reading
    /// `first + index` micro-units of irradiance, scrambled with the keys derived from a 30 ms exposure,
    /// serial number 0x9d672401 and info word 0x1234abcd9876.
    static func frame(first: Int, count: Int = 661) -> [UInt8] {
        let keyA: UInt16 = 0x3B6C
        let keyB: UInt16 = 0x3635
        var payload: [UInt8] = [0x00, 0x30, 0x75, 0x00, 0x00, 0x22, 0x96, 0x01, 0x24, 0x67, 0x9D]
        payload += [0x76, 0x98, 0xCD, 0xAB, 0x34, 0x12, 0x00, 0x00]
        for index in 0..<count {
            let word = UInt16(first + index) ^ (index < count / 2 ? keyA : keyB)
            payload += [UInt8(word & 0xFF), UInt8(word >> 8)]
        }
        let length = payload.count + 9
        var frame: [UInt8] = [0xCC, 0x81, UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length >> 16), 0x33]
        frame += payload
        frame.append(frame.reduce(0) { $0 &+ $1 })
        frame += [0x0D, 0x0A]
        return frame
    }

    static func irradiance(_ value: Int) -> Double {
        Double(Float(value) / 1e6)
    }

    static func samples(first: Int, count: Int = 661) -> [Sample] {
        (0..<count).map { Sample(wavelength: Double(340 + $0), irradiance: irradiance(first + $0)) }
    }

    /// A reading as the protocol engine delivers it from `frame(first:)`, analysed over the display range.
    static func reading(
        first: Int = 1000, mode: Exposure.Mode = .automatic, displayMinNm: Double = 340, displayMaxNm: Double = 1000,
        status: Exposure.Status = .normal, samples customSamples: [Sample]? = nil, device: String = device,
        frame customFrame: [UInt8]? = nil, milliseconds: Double = 30
    ) -> Reading {
        Analyzer.analyze(
            RawReading(
                device: device, capturedAt: capturedAt,
                exposure: Exposure(milliseconds: milliseconds, mode: mode, status: status),
                samples: customSamples ?? samples(first: first), frame: customFrame ?? frame(first: first),
                displayMinNm: displayMinNm, displayMaxNm: displayMaxNm))
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Y2Tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func read(_ name: String, in capture: URL) throws -> String {
        try String(contentsOf: capture.appending(path: name), encoding: .utf8)
    }

    static func json(_ capture: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: capture.appending(path: "measurement.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }
}
