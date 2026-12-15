// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

enum CaptureSupport {
    static let device = "Y21B7W10034CCPD"
    static let capturedAt = Date(timeIntervalSince1970: 1_767_323_045.678)

    /// A synthetic 0x33 data frame of `count` samples from 340 nm, each reading `first + index` micro-units of
    /// irradiance, scrambled with the keys derived from a 30 ms exposure, serial number 0x9d672401 and info word
    /// 0x1234abcd9876.
    static func frame(first: Int, count: Int = 661) -> [UInt8] {
        var payload: [UInt8] = [
            0x00, 0x30, 0x75, 0x00, 0x00, 0x22, 0x96, 0x01, 0x24, 0x67, 0x9D,
            0x76, 0x98, 0xCD, 0xAB, 0x34, 0x12, 0x00, 0x00,
        ]
        for index in 0..<count {
            let word = UInt16(first + index) ^ (index < count / 2 ? 0x3B6C : 0x3635)
            payload += [UInt8(word & 0xFF), UInt8(word >> 8)]
        }
        let length = 9 + payload.count
        var bytes: [UInt8] = [
            0xCC, 0x81, UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), UInt8((length >> 16) & 0xFF), 0x33,
        ] + payload
        bytes.append(bytes.reduce(0) { $0 &+ $1 })
        return bytes + [0x0D, 0x0A]
    }

    static func irradiance(_ value: Int) -> Double {
        Double(Float(value) / 1e6)
    }

    static func samples(first: Int, count: Int = 661) -> [Sample] {
        (0..<count).map { Sample(wavelength: Double(340 + $0), irradiance: irradiance(first + $0)) }
    }

    /// A reading as the protocol engine delivers it from `frame(first:)`.
    static func reading(
        first: Int = 1000, mode: Exposure.Mode = .automatic, status: Exposure.Status = .normal, samples customSamples: [Sample]? = nil, device: String = device,
        frame customFrame: [UInt8]? = nil, milliseconds: Double = 30
    ) -> Reading {
        Analyzer.analyze(
            RawReading(
                device: device, capturedAt: capturedAt,
                exposure: Exposure(milliseconds: milliseconds, mode: mode, status: status),
                samples: customSamples ?? samples(first: first), frame: customFrame ?? frame(first: first)))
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

/// The parts of a TM-27 SPDX document that the capture tests check, read with XMLParser so that a document that is
/// not well-formed XML fails.
struct SpectralDocument {
    var root = ""
    var namespace = ""
    var version = ""
    /// The element names in document order, with a run of SpectralData elements as one.
    var elements: [String] = []
    var text: [String: String] = [:]
    var data: [(wavelength: String, value: String)] = []

    init(_ url: URL) throws {
        let parser = try #require(XMLParser(contentsOf: url))
        let delegate = Delegate()
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        guard parser.parse() else {
            throw parser.parserError ?? CocoaError(.fileReadCorruptFile)
        }
        root = delegate.root
        namespace = delegate.namespace
        version = delegate.version
        elements = delegate.elements
        text = delegate.text
        data = delegate.data
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var root = ""
        var namespace = ""
        var version = ""
        var elements: [String] = []
        var text: [String: String] = [:]
        var data: [(wavelength: String, value: String)] = []
        private var current = ""
        private var wavelength: String?

        func parser(
            _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
            attributes: [String: String] = [:]
        ) {
            if root.isEmpty {
                root = name
                namespace = namespaceURI ?? ""
                version = attributes["version"] ?? ""
            }
            if name != "SpectralData" || elements.last != name {
                elements.append(name)
            }
            current = ""
            wavelength = name == "SpectralData" ? attributes["wavelength"] : nil
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            current += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "SpectralData" {
                data.append((wavelength ?? "", current))
            } else if text[name] == nil {
                text[name] = current
            }
            current = ""
        }
    }
}
