// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

extension SerializedTests {
struct CaptureTests {
    @Test(arguments: [Exposure.Mode.automatic, .manual])
    func savesACompleteCapture(mode: Exposure.Mode) throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let reading = CaptureSupport.reading(mode: mode)
        let capture = try Capture.save(reading, to: directory)

        #expect(capture.deletingLastPathComponent().lastPathComponent == "Captures")
        #expect(capture.deletingLastPathComponent().deletingLastPathComponent().path == directory.path)
        let permissions = try #require(
            FileManager.default.attributesOfItem(atPath: capture.path)[.posixPermissions] as? Int)
        #expect(permissions & 0o005 == 0o005, "world-readable and searchable")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: capture.deletingLastPathComponent().path)
        #expect(leftovers == [capture.lastPathComponent], "no staging folder remains")

        #expect(try Data(contentsOf: capture.appending(path: "device-frame.bin")) == Data(CaptureSupport.frame(first: 1000)))

        let document = try SpectralDocument(capture.appending(path: "spectrum.spdx"))
        #expect(document.root == "IESTM2714")
        #expect(document.namespace == "http://www.ies.org/iestm2714")
        #expect(document.version == "1.0")
        #expect(
            document.elements == [
                "IESTM2714", "Header", "Description", "DocumentCreator", "MeasurementEquipment", "DocumentCreationDate",
                "Comments", "SpectralDistribution", "SpectralQuantity", "SpectralData",
            ], "the TM-27 schema fixes the order of the elements")
        #expect(document.text["Description"] == "Spectral irradiance measured with a Torch Bearer Y2 spectrometer")
        #expect(document.text["DocumentCreator"] == "Crumpets")
        #expect(document.text["MeasurementEquipment"] == "Torch Bearer Y2 spectrometer, device ID \(CaptureSupport.device)")
        #expect(document.text["DocumentCreationDate"] == "2026-01-02T03:04:05Z")
        #expect(document.text["Comments"] == "Exposure: 30 ms, \(mode == .automatic ? "automatic" : "manual"), status NORMAL.")
        #expect(document.text["SpectralQuantity"] == "irradiance")
        #expect(document.data.count == 661)
        for (index, point) in document.data.enumerated() {
            #expect(point.wavelength == "\(340 + index)")
            #expect(Double(point.value) == CaptureSupport.irradiance(1000 + index))
            #expect(!point.value.contains("e"), "xsd:decimal has no exponent: \(point.value)")
        }

        let meta = try CaptureSupport.json(capture)
        #expect(meta["samples"] as? Int == 661)
        #expect(meta["exposure_ms"] as? Double == 30)
        #expect(meta["exposure_mode"] as? String == (mode == .automatic ? "automatic" : "manual"))
        #expect(meta["exposure_status"] as? String == "NORMAL")
        #expect(meta["device"] as? String == CaptureSupport.device)
        #expect(meta["measured_at_utc"] as? String == "2026-01-02T03:04:05.678Z")
        let tm30 = try #require(meta["tm30"] as? [String: Any])
        #expect(tm30["status"] as? String == "ok")
        for key in ["rf", "rg", "cct", "duv", "cri_ra"] {
            #expect((tm30[key] as? Double)?.isFinite == true, "\(key)")
        }
        #expect((tm30["cri_r"] as? [Double])?.count == 14)
        #expect(tm30["edition"] as? String == "ANSI/IES TM-30-24")
        for key in ["rf_h", "rcs_h", "rhs_h"] {
            #expect((tm30[key] as? [Double])?.count == 16, "\(key)")
        }
        #expect((tm30["bin_sample_count"] as? [Int])?.count == 16)
        #expect((tm30["bin_sample_count"] as? [Int])?.reduce(0, +) == 99)
        #expect((tm30["rf_ces"] as? [Double])?.count == 99)
        for key in ["cvg_reference", "cvg_test"] {
            let points = try #require(tm30[key] as? [[Double]], "\(key)")
            #expect(points.count == 16 && points.allSatisfy { $0.count == 2 }, "\(key)")
        }
        let reference = try #require(tm30["cvg_reference"] as? [[Double]])
        #expect(reference[0][0] == cos(11.25 * Double.pi / 180))
        guard case .available(let result) = reading.tm30 else {
            Issue.record("TM-30 unavailable")
            return
        }
        func close(_ key: String, _ expected: [Double]) throws {
            let actual = try #require(
                (tm30[key] as? [Double]) ?? (tm30[key] as? [[Double]])?.flatMap { $0 }, "\(key)")
            #expect(actual.count == expected.count, "\(key)")
            for (value, want) in zip(actual, expected) {
                #expect(abs(value - want) <= 1e-12 * max(1, abs(want)), "\(key): \(value) vs \(want)")
            }
        }
        try close("rf_h", result.hues.map(\.rf))
        try close("rcs_h", result.hues.map(\.rcs))
        try close("rhs_h", result.hues.map(\.rhs))
        try close("cvg_test", result.hues.flatMap { [$0.test.x, $0.test.y] })
        try close("cvg_reference", result.hues.flatMap { [$0.reference.x, $0.reference.y] })
        #expect(tm30["bin_sample_count"] as? [Int] == result.hues.map(\.count))
        let intent = try #require(tm30["design_intent"] as? [String: Any])
        #expect(intent["code"] as? String == result.designIntent.code)
        for (key, level) in [
            ("preference", result.designIntent.preference), ("vividness", result.designIntent.vividness),
            ("fidelity", result.designIntent.fidelity),
        ] {
            if let level {
                #expect(intent[key] as? Int == level, "\(key)")
            } else {
                #expect(intent[key] is NSNull, "\(key)")
            }
        }
        #expect(intent.count == 4)
        let metrics = try #require(meta["metrics"] as? [String: Any])
        #expect(metrics["status"] as? String == "ok")
        #expect(metrics["first_nm"] as? Double == 340)
        #expect(metrics["last_nm"] as? Double == 1000)
        for key in [
            "illuminance_lx", "irradiance_W_m-2", "s_cone_edi_lx", "m_cone_edi_lx", "l_cone_edi_lx", "rhodopic_edi_lx",
            "melanopic_edi_lx", "par_W_m-2", "ppfd_umol_m-2_s-1", "blue_photon_flux_umol_m-2_s-1",
            "green_photon_flux_umol_m-2_s-1", "red_photon_flux_umol_m-2_s-1", "far_red_photon_flux_umol_m-2_s-1",
        ] {
            #expect((metrics[key] as? Double ?? 0) > 0, "\(key)")
        }

        let html = try CaptureSupport.read("report.html", in: capture)
        for needle in [
            "661 samples", "Exposure 30 ms", "Rf", "Rg", "Color vector graphic", "Local chroma shift", "Local hue shift",
            "Local color fidelity", "Rf,CES", "Relative power (equal luminance)", "NORMAL", "R1-R14", "Light metrics",
            "Illuminance (lx)", "Melanopic EDI (lx)", "PPFD",
            "between 340 and 1000 nm",
            mode == .automatic ? "automatic" : "manual",
            "ANSI/IES TM-30-24", "design intent \(result.designIntent.code)", "<strong>\(result.designIntent.code)</strong>",
            "Hue-Angle Bin (j)", "Local Chroma Shift (Rcs,hj)", "Local Hue Shift (Rhs,hj)", "Local Color Fidelity (Rf,hj)",
            "Color Sample Fidelity (Rf,CESi)", "CES01", "CES04", "CES97", "CIE 13.3-1995 (CRI)", "m =",
            "Test and reference, 380–780 nm, equal luminance", "Rf,h1 (red bin 1)", "Rcs,h1 (red bin 1)",
            "CRI Ra (CIE 13.3-1995)", "R9 (CIE 13.3-1995)", "ANSI/IES TM-30-24 Table E-1. Assumes a space with objects of many hues",
            "Light level", "Non-visual (CIE S 026)", "Plants", "Cone EDIs (lx)", "Rhodopic EDI (lx)", "S/P ratio",
            "Daylight-equivalent lux for melanopsin, at the sensor", "400–700 nm (ANSI/ASABE S640)",
            "Photon bands (µmol/m²/s)", "Blue ", "Green ", "Red ", "Far-red ", "400–500, 500–600, 600–700 and 700–800 nm",
            "width='340pt'",
        ] {
            #expect(html.contains(needle), "\(needle)")
        }
        for absent in ["TM-30-18", "TM-30-20", "<dt>x</dt>", "<dt>y</dt>", "<dt>u&prime;</dt>"] {
            #expect(!html.contains(absent), "\(absent)")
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
                exposure: Exposure(milliseconds: 30, mode: .unknown, status: .normal), samples: zeros, frame: []))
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
                samples: [], frame: []))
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

    @Test func spectralDocumentEscapesTheDeviceIDAndKeepsItWellFormed() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(
            CaptureSupport.reading(mode: .unknown, device: "Y2<&>\u{01}\u{1F}\rx", milliseconds: 0.4), to: directory)
        let document = try SpectralDocument(capture.appending(path: "spectrum.spdx"))
        #expect(document.text["MeasurementEquipment"] == "Torch Bearer Y2 spectrometer, device ID Y2<&>\u{FFFD}\u{FFFD}\rx")
        #expect(document.text["Comments"] == "Exposure: <1 ms, status NORMAL.")
        #expect(document.data.count == 661)
    }

    @Test func xmlTextEscapesMarkupAndReplacesTheCharactersXMLForbids() {
        #expect(CaptureFormat.xmlEscaped("a<b>&\"c'") == "a&lt;b&gt;&amp;\"c'")
        #expect(CaptureFormat.xmlEscaped("\t\n\r") == "\t\n&#13;")
        #expect(CaptureFormat.xmlEscaped("\u{00}\u{0B}\u{1F}\u{FFFE}\u{FFFF}") == String(repeating: "\u{FFFD}", count: 5))
        #expect(CaptureFormat.xmlEscaped("\u{7F}\u{85}\u{FF}\u{FFFD}\u{1F600}") == "\u{7F}\u{85}\u{FF}\u{FFFD}\u{1F600}")
    }

    @Test func spectralDocumentWritesValuesBelowOneTenThousandthWithoutAnExponent() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(CaptureSupport.reading(first: 0), to: directory)
        let document = try SpectralDocument(capture.appending(path: "spectrum.spdx"))
        #expect(document.data.count == 661)
        for (index, point) in document.data.enumerated() {
            #expect(Double(point.value) == CaptureSupport.irradiance(index))
            #expect(point.value.allSatisfy { ("0"..."9").contains($0) || $0 == "." }, "xsd:decimal has no exponent: \(point.value)")
        }
    }

    @Test func captureRejectsASampleThatIsNotFinite() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var samples = CaptureSupport.samples(first: 1000)
        samples[5] = Sample(wavelength: samples[5].wavelength, irradiance: .nan)
        #expect(throws: Y2Error("The reading has a sample that is not a finite number")) {
            try Capture.save(CaptureSupport.reading(samples: samples), to: directory)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "Captures").path))
    }

    @Test(arguments: [
        (0.0, "0"), (30.0, "30"), (340.0, "340"), (1e-5, "0.00001"), (1.5e-7, "0.00000015"), (1e21, "1000000000000000000000"),
        (0.1 + 0.2, "0.30000000000000004"), (-2.5, "-2.5"),
    ])
    func decimalTextHasNoExponent(value: Double, text: String) {
        #expect(CaptureFormat.decimal(value) == text)
        #expect(Double(text) == value)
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

    @Test func farRedFluxIsNullWhenTheSpectrumEndsBefore800Nanometers() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let samples = CaptureSupport.samples(first: 1000).filter { $0.wavelength >= 380 && $0.wavelength <= 780 }
        let capture = try Capture.save(CaptureSupport.reading(samples: samples), to: directory)
        let metrics = try #require(try CaptureSupport.json(capture)["metrics"] as? [String: Any])
        #expect(metrics["far_red_photon_flux_umol_m-2_s-1"] is NSNull)
        for key in ["blue_photon_flux_umol_m-2_s-1", "green_photon_flux_umol_m-2_s-1", "red_photon_flux_umol_m-2_s-1"] {
            #expect((metrics[key] as? Double ?? 0) > 0, "\(key)")
        }
    }

    @Test(arguments: [
        (420.0...1000.0, ["PAR", "Blue"]),
        (340.0...650.0, ["PAR", "Red", "Far-red"]),
    ])
    func plantValuesAreNullForTheBandsTheSpectrumDoesNotSpan(range: ClosedRange<Double>, missing: [String]) throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let samples = CaptureSupport.samples(first: 1000).filter { range.contains($0.wavelength) }
        let capture = try Capture.save(CaptureSupport.reading(samples: samples), to: directory)
        let metrics = try #require(try CaptureSupport.json(capture)["metrics"] as? [String: Any])
        let html = try CaptureSupport.read("report.html", in: capture)
        for (label, keys) in [
            ("PAR", ["par_W_m-2", "ppfd_umol_m-2_s-1"]), ("Blue", ["blue_photon_flux_umol_m-2_s-1"]),
            ("Green", ["green_photon_flux_umol_m-2_s-1"]), ("Red", ["red_photon_flux_umol_m-2_s-1"]),
            ("Far-red", ["far_red_photon_flux_umol_m-2_s-1"]),
        ] {
            for key in keys {
                if missing.contains(label) {
                    #expect(metrics[key] is NSNull, "\(key)")
                } else {
                    #expect((metrics[key] as? Double ?? 0) > 0, "\(key)")
                }
            }
            #expect(html.contains("\(label) —") == missing.contains(label), "\(label)")
        }
        #expect(html.contains("<dt>PPFD (µmol/m²/s)</dt><dd>—</dd>"))
    }

    @Test(arguments: [(381.0...1000.0, false), (340.0...779.0, false), (380.0...780.0, true)])
    func visibleValuesAreNullWhenTheSpectrumDoesNotSpan380To780nm(range: ClosedRange<Double>, covers: Bool) throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let samples = CaptureSupport.samples(first: 1000).filter { range.contains($0.wavelength) }
        let capture = try Capture.save(CaptureSupport.reading(samples: samples), to: directory)
        let metrics = try #require(try CaptureSupport.json(capture)["metrics"] as? [String: Any])
        #expect(metrics["covers_380_780_nm"] as? Bool == covers)
        for key in [
            "illuminance_lx", "x", "y", "u_prime", "v_prime", "cct_K", "duv", "sp_ratio", "s_cone_edi_lx",
            "m_cone_edi_lx", "l_cone_edi_lx", "rhodopic_edi_lx", "melanopic_edi_lx", "melanopic_der",
            "dominant_nm",
        ] {
            if covers {
                #expect(metrics[key] as? Double != nil, "\(key)")
            } else {
                #expect(metrics[key] is NSNull, "\(key)")
            }
        }
        #expect((metrics["irradiance_W_m-2"] as? Double ?? 0) > 0)
        #expect((metrics["peak_nm"] as? Double ?? 0) > 0)
        let html = try CaptureSupport.read("report.html", in: capture)
        #expect(html.contains("Needs a spectrum from 380 to 780 nm") == !covers)
        for withheld in [
            "<dt>Illuminance (lx)</dt><dd>—</dd>", "<dt>CCT (K)</dt><dd>—</dd>", "<dt>x, y</dt><dd>—</dd>",
            "<dt>u&prime;, v&prime;</dt><dd>—</dd>", "Dominant —", "Dominant needs a spectrum from 380 to 780 nm",
            "<dt>Melanopic EDI (lx)</dt><dd>—</dd>", "DER —", "<dd>S —</dd><dd>M —</dd><dd>L —</dd>",
            "<dt>Rhodopic EDI (lx)</dt><dd>—</dd>", "S/P ratio —",
        ] {
            #expect(html.contains(withheld) == !covers, "\(withheld)")
        }
    }

    @Test func textOutsideTheColorVectorGraphicFollowsThePageColor() throws {
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(CaptureSupport.reading(), to: directory)
        let html = try CaptureSupport.read("report.html", in: capture)
        let svg = try #require(html.components(separatedBy: "<svg class='cvg'").dropFirst().first)
        guard case .available(let result) = CaptureSupport.reading().tm30 else {
            Issue.record("TM-30 unavailable")
            return
        }
        for marker in [">CCT ", ">Duv ", ">\(result.designIntent.code)</text>"] {
            let text = try #require(svg.components(separatedBy: marker).first?.components(separatedBy: "<text").last)
            #expect(text.contains("fill='currentColor'"), "\(marker)")
        }
    }

    @Test func vectorArrowheadsEndExactlyAtTheTestPoints() throws {
        guard case .available(let result) = CaptureSupport.reading().tm30 else {
            Issue.record("TM-30 unavailable")
            return
        }
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let capture = try Capture.save(CaptureSupport.reading(), to: directory)
        let html = try CaptureSupport.read("report.html", in: capture)
        let heads = html.components(separatedBy: "<polygon class='head' points='").dropFirst().map {
            String($0.prefix { $0 != "'" })
        }
        #expect(heads.count == 16)
        for (head, hue) in zip(heads, result.hues) {
            let tip = CaptureReport.cvgPoint(hue.test.x, hue.test.y)
            #expect(head.hasPrefix(CaptureFormat.fixed(tip.x, 3) + "," + CaptureFormat.fixed(tip.y, 3) + " "), "bin \(hue.number)")
        }
        let side = CaptureReport.cvgPoint(1.5, -1.5)
        let origin = CaptureReport.cvgPoint(-1.5, 1.5)
        #expect(side.x - origin.x == 320 && side.y - origin.y == 320)
        #expect(html.contains("viewBox='0 0 340 394'"))
        #expect(html.contains("stroke='#000000' stroke-width='1.25'"))
        #expect(html.contains("stroke='#f05046' stroke-width='2'"))
        #expect(html.contains("stroke='#a6a6a6' stroke-width='0.75'"))
        #expect(CaptureSupport.count("fill='none' stroke='#ffffff' stroke-width='0.5'/>", in: html) == 4)
        for radius in ["85.33", "96.00", "117.33", "128.00"] {
            #expect(html.contains("r='\(radius)' fill='none' stroke='#ffffff'"), "r=\(radius)")
        }
    }

    @Test func barsBeyondTheAxisAreDrawnToTheLimitWithAMarkerAndTheTrueLabel() {
        let chart = CaptureReport.BarChart(
            values: [-55.2, 10, 60.4], low: -40, high: 40, tickStep: 10, tickDecimals: 0, tickSuffix: "%",
            colors: Array(repeating: RGB(red: 1, green: 2, blue: 3), count: 3), xLabels: ["1", "2", "3"],
            xTitle: "Hue-Angle Bin (j)", yTitle: "Local Chroma Shift (Rcs,hj)", valueLabels: ["-55%", "10%", "60%"],
            counts: [4, 5, 6])
        let svg = CaptureReport.svgBars(chart)
        #expect(CaptureSupport.count("class='overflow'", in: svg) == 2)
        #expect(CaptureSupport.count("fill='none' stroke='currentColor' stroke-width='1.5'", in: svg) == 2)
        #expect(svg.contains(">-55%<") && svg.contains(">60%<"))
        #expect(svg.contains(">-40%<") && svg.contains(">40%<") && !svg.contains(">50%<"))
        #expect(svg.contains(">m =<"))
        #expect(!svg.contains("class='thin'"))
    }

    @Test(arguments: [0.0005, 1.0, 100.0])
    func designIntentCaptionNotesAReadingOutsideTheAssumedIlluminance(factor: Double) throws {
        let base = CaptureSupport.samples(first: 1000)
        let samples = base.map { Sample(wavelength: $0.wavelength, irradiance: $0.irradiance * factor) }
        let reading = CaptureSupport.reading(samples: samples)
        guard case .available(let metrics) = reading.metrics else {
            Issue.record("metrics unavailable")
            return
        }
        let directory = try CaptureSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let html = try CaptureSupport.read("report.html", in: try Capture.save(reading, to: directory))
        let illuminance = try #require(metrics.illuminance)
        let note = "This reading is \(significant(illuminance)) lx: treat the levels as informative."
        #expect(html.contains(note) == !(200...700).contains(illuminance), "\(illuminance) lx")
    }

    @Test func reportedValuesRoundHalfAwayFromZero() {
        #expect(CaptureFormat.rounded(77.5, 0) == "78")
        #expect(CaptureFormat.rounded(-0.5, 0) == "-1")
        #expect(CaptureFormat.rounded(2.5, 0) == "3")
        #expect(CaptureFormat.rounded(-0.4, 0) == "0")
        #expect(CaptureFormat.rounded(0.125, 2) == "0.13")
    }

    @Test func numbersLoseTheSignOfNegativeZero() {
        #expect(CaptureFormat.num(-0.0004, 3) == "0.000")
        #expect(CaptureFormat.num(-0.5, 0) == "0")
        #expect(CaptureFormat.num(-1.25, 1) == "-1.2")
    }
}
}
