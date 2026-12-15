// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

extension SerializedTests {
    struct EndToEnd {
        @Test func sessionReadingIsAnalysedAndSaved() async throws {
            let port = try FakePort()
            let fake = FakeY2(port: port, behavior: FakeBehavior())
            defer { fake.shutdown() }
            let actual = measurement(first: 1000, count: 661)
            let first = Double(Float(1000) / 1e6)

            let session = Session.start(open: { [path = port.path] in try SerialTransport(path: path) })
            defer { session.stop() }
            let probe = SessionProbe(session)
            _ = await waitUntil(.seconds(12)) {
                probe.readings.contains { $0.samples.first?.irradiance == first } || probe.finished
            }
            let reading = try #require(probe.readings.first { $0.samples.first?.irradiance == first })
            #expect(probe.connected)
            #expect(reading.device == deviceID)
            #expect(reading.exposure.milliseconds == 30)
            #expect(reading.exposure.mode == .automatic)
            #expect(reading.exposure.status == .normal)
            #expect(reading.raw.frame == actual)
            #expect(reading.samples.count == 661)

            guard case .available(let tm30) = reading.tm30 else {
                Issue.record("TM-30 unavailable: \(reading.tm30)")
                return
            }
            guard case .available(let metrics) = reading.metrics else {
                Issue.record("metrics unavailable: \(reading.metrics)")
                return
            }
            #expect(tm30.hues.count == 16)
            #expect(tm30.samples.count == 99)
            #expect((metrics.illuminance ?? 0) > 0)

            session.stop()
            fake.send(measurement(first: 0, count: 661))
            #expect(await session.waitUntilFinished(timeout: .seconds(12)))
            #expect(fake.stoppedWhileLive)
            #expect(await waitUntil(.seconds(5)) { probe.finished })
            #expect(probe.error == nil)
            #expect(fake.failures.all == [])

            let directory = try CaptureSupport.temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let capture = try Capture.save(reading, to: directory)
            #expect(try Data(contentsOf: capture.appending(path: "device-frame.bin")) == Data(actual))
            let meta = try CaptureSupport.json(capture)
            #expect(meta["samples"] as? Int == 661)
            #expect(meta["exposure_mode"] as? String == "automatic")
            #expect(meta["device"] as? String == deviceID)
            #expect((meta["tm30"] as? [String: Any])?["status"] as? String == "ok")
            let html = try CaptureSupport.read("report.html", in: capture)
            #expect(html.contains("between 340 and 1000 nm"))
            #expect(CaptureSupport.count("<figure", in: html) == 7)
            let document = try SpectralDocument(capture.appending(path: "spectrum.spdx"))
            #expect(document.data.count == 661)
            #expect(document.text["MeasurementEquipment"] == "Torch Bearer Y2 spectrometer, device ID \(deviceID)")
        }
    }
}
