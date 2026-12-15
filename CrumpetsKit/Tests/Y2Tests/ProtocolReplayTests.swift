// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Testing

@testable import Y2

struct ReplayRow: Sendable, CustomTestStringConvertible {
    let name: String
    var error = ""
    var behavior = FakeBehavior()

    var testDescription: String { name }

    static let all: [ReplayRow] = [
        ReplayRow(name: "complete"),
        ReplayRow(name: "native"),
        ReplayRow(name: "native-damaged", behavior: FakeBehavior(damagedFrames: 1)),
        ReplayRow(name: "native-damaged-false-header", behavior: FakeBehavior(damagedFrames: 1, falseHeader: true)),
        ReplayRow(name: "native-damaged-repeatedly", error: "checksum", behavior: FakeBehavior(damagedFrames: 3)),
        ReplayRow(name: "short", error: "Spectrum length", behavior: FakeBehavior(shortSpectrum: true)),
        ReplayRow(name: "damaged", behavior: FakeBehavior(damagedFrames: 2)),
        ReplayRow(name: "silent-stop", behavior: FakeBehavior(silentStop: true)),
        ReplayRow(name: "native-silent-stop", behavior: FakeBehavior(silentStop: true)),
        ReplayRow(name: "stray-data-before-id", behavior: FakeBehavior(strayDataBeforeID: 661)),
        ReplayRow(name: "stray-sample-before-id", behavior: FakeBehavior(strayDataBeforeID: 1)),
        ReplayRow(name: "stray-data-before-mode", behavior: FakeBehavior(strayDataBeforeMode: 661)),
        ReplayRow(name: "stray-sample-before-mode", behavior: FakeBehavior(strayDataBeforeMode: 1)),
        ReplayRow(
            name: "malformed-stray-before-id", error: "payload length", behavior: FakeBehavior(strayDataBeforeID: 0)),
        ReplayRow(name: "same-range-before-mode", behavior: FakeBehavior(rangeBeforeMode: rangePayload)),
        ReplayRow(
            name: "zero-range-before-mode", error: "wavelength range changed",
            behavior: FakeBehavior(rangeBeforeMode: [0, 0, 0, 0])),
        ReplayRow(
            name: "shifted-range-before-mode", error: "wavelength range changed",
            behavior: FakeBehavior(rangeBeforeMode: [0x55, 0x01, 0xE9, 0x03])),
        ReplayRow(
            name: "shifted-min-before-mode", error: "wavelength range changed",
            behavior: FakeBehavior(rangeBeforeMode: [0x55, 0x01, 0xE8, 0x03])),
        ReplayRow(
            name: "shifted-max-before-mode", error: "wavelength range changed",
            behavior: FakeBehavior(rangeBeforeMode: [0x54, 0x01, 0xE9, 0x03])),
        ReplayRow(name: "same-id-before-mode", behavior: FakeBehavior(deviceIDBeforeMode: deviceID)),
        ReplayRow(
            name: "other-id-before-mode", error: "device ID changed",
            behavior: FakeBehavior(deviceIDBeforeMode: deviceID + "X")),
        ReplayRow(name: "streaming", behavior: FakeBehavior(streamingAtOpen: true)),
        ReplayRow(name: "native-streaming", behavior: FakeBehavior(streamingAtOpen: true)),
        ReplayRow(
            name: "native-streaming-silent-stop", behavior: FakeBehavior(streamingAtOpen: true, silentStop: true)),
        ReplayRow(
            name: "native-streaming-lost-stop", behavior: FakeBehavior(streamingAtOpen: true, lostStop: true)),
    ]
}

/// A session always switches the device to automatic exposure and covers its whole wavelength range,
/// so the fake requires automatic mode at GET_DATA and every reading spans 340 to 1000 nm.
extension SerializedTests {
struct Replay {
    @Test(arguments: ReplayRow.all)
    func replay(row: ReplayRow) async throws {
        let port = try FakePort()
        let fake = FakeY2(port: port, behavior: row.behavior)
        defer { fake.shutdown() }
        if row.behavior.streamingAtOpen {
            port.drainSlave(for: .milliseconds(360))
        }
        let actual = measurement(first: 1000, count: row.behavior.shortSpectrum ? 660 : 661)
        let first = Double(Float(1000) / 1e6)

        let session = startSession(path: port.path, analyze: Analyzer.analyze)
        defer { session.stop() }
        let probe = SessionProbe(session)
        _ = await waitUntil(.seconds(12)) {
            probe.readings.contains { $0.samples.first?.irradiance == first } || probe.finished
        }

        if row.error.isEmpty {
            let reading = try #require(probe.readings.first { $0.samples.first?.irradiance == first })
            #expect(probe.connected)
            #expect(probe.readingsBeforeConnected == 0)
            #expect(reading.device == deviceID)
            #expect(reading.exposure.milliseconds == 30)
            #expect(reading.exposure.mode == .automatic)
            #expect(reading.exposure.status == .normal)
            #expect(reading.raw.frame == actual)
            #expect(reading.samples.first?.wavelength == 340)
            #expect(reading.samples.count == 661)
            #expect(reading.samples.last?.wavelength == 1000)
            for (index, sample) in reading.samples.enumerated() {
                #expect(sample.wavelength == Double(340 + index))
                #expect(sample.irradiance == Double(Float(1000 + index) / 1e6))
            }
            #expect(probe.readings.allSatisfy { $0.samples.count == 661 })
            #expect(reading.tm30.isAvailable, "\(reading.tm30)")
            #expect(reading.metrics.isAvailable, "\(reading.metrics)")

            let before = probe.readings.count
            fake.send(measurement(first: 0, count: 661))
            let advanced = await waitUntil(.seconds(3)) {
                probe.readings.dropFirst(before).contains { $0.samples.first?.irradiance == 0 }
            }
            #expect(advanced)

            session.stop()
            fake.send(measurement(first: 0, count: 661))
            #expect(await session.waitUntilFinished(timeout: .seconds(12)))
            #expect(fake.stoppedWhileLive)
        }
        #expect(await session.waitUntilFinished(timeout: .seconds(12)))
        #expect(await waitUntil(.seconds(5)) { probe.finished })
        if row.error.isEmpty {
            #expect(probe.error == nil)
        } else {
            let failure = try #require(probe.error)
            #expect(failure.contains(row.error), "\(failure)")
            #expect(!probe.readings.contains { $0.samples.first?.irradiance == first })
        }
        #expect(fake.failures.all == [])
    }
}
}
