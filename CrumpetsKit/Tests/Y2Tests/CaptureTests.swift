// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

extension SerializedTests {
struct CaptureTests {
    @Test(arguments: [true, false])
    func savesACompleteCapture(native: Bool) throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reading = CaptureSupport.reading(
            mode: native ? .automatic : .manual, displayMinNm: native ? 340 : 470, displayMaxNm: native ? 1000 : 630)
        let capture = try Capture.save(reading, to: directory)

        #expect(capture.deletingLastPathComponent().lastPathComponent == "Captures")
        #expect(capture.deletingLastPathComponent().deletingLastPathComponent().path == directory.path)
        let permissions = try #require(
            FileManager.default.attributesOfItem(atPath: capture.path)[.posixPermissions] as? Int)
        #expect(permissions & 0o005 == 0o005, "world-readable and searchable")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: capture.deletingLastPathComponent().path)
        #expect(leftovers == [capture.lastPathComponent], "no staging folder remains")

        #expect(try Data(contentsOf: capture.appending(path: "device-frame.bin")) == Data(CaptureSupport.frame(first: 1000)))

        let lines = try CaptureSupport.read("spectrum.csv", in: capture).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 663, "header, 661 rows and the empty piece after the final newline")
        #expect(lines.first == "wavelength_nm,spectral_irradiance_W_m-2_nm-1")
        for index in 0..<661 {
            let fields = lines[index + 1].split(separator: ",")
            #expect(Double(fields[0]) == Double(340 + index))
            #expect(Double(fields[1]) == CaptureSupport.irradiance(1000 + index))
        }

        let meta = try CaptureSupport.json(capture)
        #expect(meta["samples"] as? Int == 661)
        #expect(meta["exposure_ms"] as? Double == 30)
        #expect(meta["exposure_mode"] as? String == (native ? "automatic" : "manual"))
        #expect(meta["exposure_status"] as? String == "NORMAL")
        #expect(meta["device"] as? String == CaptureSupport.device)
        #expect(meta["measured_at_utc"] as? String == "2026-01-02T03:04:05.678Z")
        let tm30 = try #require(meta["tm30"] as? [String: Any])
        #expect(tm30["status"] as? String == "ok")
        for key in ["rf", "rg", "cct", "duv", "cri_ra"] {
            #expect((tm30[key] as? Double)?.isFinite == true, "\(key)")
        }
        #expect((tm30["cri_r"] as? [Double])?.count == 14)
        let metrics = try #require(meta["metrics"] as? [String: Any])
        #expect(metrics["status"] as? String == "ok")
        #expect(metrics["first_nm"] as? Double == (native ? 340 : 470))
        #expect(metrics["last_nm"] as? Double == (native ? 1000 : 630))
        for key in ["illuminance_lx", "irradiance_W_m-2", "melanopic_edi_lx", "ppfd_umol_m-2_s-1"] {
            #expect((metrics[key] as? Double ?? 0) > 0, "\(key)")
        }

        let html = try CaptureSupport.read("report.html", in: capture)
        for needle in [
            "661 samples", "Exposure 30 ms", "Rf", "Rg", "Color vector graphic", "Local chroma shift", "Local hue shift",
            "Local color fidelity", "Rf,CES", "Relative power (equal luminance)", "NORMAL", "R1-R14", "Light metrics",
            "Illuminance (lx)", "Melanopic EDI (lx)", "PPFD",
            native ? "between 340 and 1000 nm" : "between 470 and 630 nm",
            native ? "automatic" : "manual",
        ] {
            #expect(html.contains(needle), "\(needle)")
        }
        #expect(CaptureSupport.count("<figure", in: html) == 7)
        #expect(!html.contains("<script"))
        #expect(!html.contains("http"))
    }

    @Test func unavailableAnalysesAreReportedInEveryFile() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let zeros = (0..<661).map { Sample(wavelength: Double(340 + $0), irradiance: 0) }
        let reading = Analyzer.analyze(
            RawReading(
                device: "Y2 <test>", capturedAt: Date(timeIntervalSince1970: 1_767_323_045),
                exposure: Exposure(milliseconds: 30, mode: .unknown, status: .normal), samples: zeros, frame: [],
                displayMinNm: 340, displayMaxNm: 1000))
        let capture = try Capture.save(reading, to: directory)

        guard case .unavailable(let reason) = reading.tm30 else {
            Issue.record("a zero spectrum must make TM-30 unavailable")
            return
        }
        let html = try CaptureSupport.read("report.html", in: capture)
        #expect(html.contains(CaptureFormat.htmlEscaped(reason)))
        #expect(html.contains("Y2 &lt;test&gt;"))
        #expect(!html.contains("<figure"))
        #expect(!html.contains("<script"))
        #expect(!FileManager.default.fileExists(atPath: capture.appending(path: "device-frame.bin").path))

        let meta = try CaptureSupport.json(capture)
        #expect((meta["tm30"] as? [String: Any])?["status"] as? String == "no_signal")
        #expect((meta["metrics"] as? [String: Any])?["status"] as? String == "no_signal")
        #expect((meta["tm30"] as? [String: Any])?.count == 1)
    }

    @Test func reportShowsADashForAnUnreportedExposure() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(CaptureSupport.reading(milliseconds: 0), to: directory)
        let html = try CaptureSupport.read("report.html", in: capture)
        #expect(html.contains("<p>Exposure — &nbsp;"))
    }

    @Test func reportEscapesASubMillisecondExposure() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(CaptureSupport.reading(milliseconds: 0.4), to: directory)
        let html = try CaptureSupport.read("report.html", in: capture)
        #expect(html.contains("<p>Exposure &lt;1 ms &nbsp;"))
    }

    @Test func rejectsAReadingWithoutSamples() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reading = Analyzer.analyze(
            RawReading(
                device: "x", capturedAt: .now, exposure: Exposure(milliseconds: 0, mode: .unknown, status: .unknown),
                samples: [], frame: [], displayMinNm: 0, displayMaxNm: 0))
        #expect(throws: Y2Error("Only a live reading from a Y2 spectrometer can be saved as a capture")) {
            try Capture.save(reading, to: directory)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "Captures").path))
    }

    @Test func reportsAnUnwritableDirectory() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocker = directory.appending(path: "Captures")
        try Data().write(to: blocker)
        #expect(throws: Y2Error("Unable to create the Captures folder")) {
            try Capture.save(CaptureSupport.reading(), to: directory)
        }
    }

    @Test func eachSaveGetsItsOwnFolder() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reading = CaptureSupport.reading()
        let first = try Capture.save(reading, to: directory)
        let second = try Capture.save(reading, to: directory)
        #expect(first != second)
        #expect(first.lastPathComponent.hasPrefix("20260102-030405-678-"))
        #expect(first.lastPathComponent.count == "20260102-030405-678-".count + 8)
    }

    @Test func jsonIsIndentedWithSortedKeys() {
        let value = CaptureJSON.object([
            "b": .array([.number(1), .number(0.5)]),
            "a": .object(["z": .null, "y": .string("q\"\n")]),
            "c": .integer(3),
        ])
        #expect(
            value.serialized() == """
                {
                    "a": {
                        "y": "q\\"\\n",
                        "z": null
                    },
                    "b": [
                        1,
                        0.5
                    ],
                    "c": 3
                }

                """)
    }

    @Test(arguments: [
        (0.0, "0"), (30.0, "30"), (340.0, "340"), (0.1, "0.1"), (-2.5, "-2.5"), (1e-5, "1e-05"),
        (0.0001, "0.0001"), (1.5e-7, "1.5e-07"), (123456789012.0, "123456789012"), (1e21, "1e+21"),
        (1e20, "100000000000000000000"), (0.1 + 0.2, "0.30000000000000004"), (1000.0 / 1e6, "0.001"),
        (6.02e23, "6.02e+23"),
    ])
    func shortestRoundTripText(value: Double, text: String) {
        #expect(CaptureFormat.shortest(value) == text)
    }

    @Test func numbersLoseTheSignOfNegativeZero() {
        #expect(CaptureFormat.num(-0.0004, 3) == "0.000")
        #expect(CaptureFormat.num(-0.5, 0) == "0")
        #expect(CaptureFormat.num(-1.25, 1) == "-1.2")
    }
}
}
