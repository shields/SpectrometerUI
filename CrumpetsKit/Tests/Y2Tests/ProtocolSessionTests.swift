// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Synchronization
import Testing

@testable import Y2

extension SerializedTests {
    struct SessionBehavior {
        @Test func pauseStopsTheDeviceAndKeepsTheConnectionUntilResume() async throws {
            let port = try FakePort()
            let fake = FakeY2(port: port, behavior: FakeBehavior())
            defer { fake.shutdown() }
            let first = Double(Float(1000) / 1e6)
            let session = startSession(path: port.path)
            defer { session.stop() }
            let probe = SessionProbe(session)
            #expect(await waitUntil(.seconds(12)) { probe.readings.contains { $0.samples.first?.irradiance == first } })

            session.pause()
            fake.send(measurement(first: 0, count: 661))
            #expect(await waitUntil(.seconds(12)) { fake.stoppedWhileLive })
            try await Task.sleep(for: .milliseconds(300))
            let delivered = probe.readings.count
            // Long enough for the idle keep-alive query to go out and be answered.
            try await Task.sleep(for: .milliseconds(2200))
            #expect(probe.readings.count == delivered)
            #expect(!probe.finished)

            session.resume()
            #expect(
                await waitUntil(.seconds(12)) {
                    probe.readings.dropFirst(delivered).contains { $0.samples.first?.irradiance == first }
                })

            session.stop()
            fake.send(measurement(first: 0, count: 661))
            #expect(await session.waitUntilFinished(timeout: .seconds(12)))
            #expect(await waitUntil(.seconds(5)) { probe.finished })
            #expect(probe.error == nil)
            #expect(fake.failures.all == [])
        }

        @Test(arguments: [661, 1])
        func pausedSessionIgnoresStraySpectra(samples: Int) async throws {
            let port = try FakePort()
            let fake = FakeY2(port: port, behavior: FakeBehavior(strayDataBeforeMode: samples))
            defer { fake.shutdown() }
            let session = startSession(path: port.path, paused: true)
            defer { session.stop() }
            let probe = SessionProbe(session)
            #expect(await waitUntil(.seconds(12)) { probe.connected || probe.finished })
            // Long enough for the idle keep-alive query to go out and be answered.
            try await Task.sleep(for: .milliseconds(2200))
            #expect(probe.readings.isEmpty)
            #expect(!probe.finished)

            session.stop()
            #expect(await session.waitUntilFinished(timeout: .seconds(12)))
            #expect(await waitUntil(.seconds(5)) { probe.finished })
            #expect(probe.error == nil)
            #expect(fake.failures.all == [])
        }

        @Test func stopAllStopsLiveSessionsAndEndsTheirStreams() async throws {
            let port = try FakePort()
            let fake = FakeY2(port: port, behavior: FakeBehavior())
            defer { fake.shutdown() }
            let first = Double(Float(1000) / 1e6)
            let session = startSession(path: port.path)
            let probe = SessionProbe(session)
            #expect(await waitUntil(.seconds(12)) { probe.readings.contains { $0.samples.first?.irradiance == first } })

            let stopping = Task { await Session.stopAll(timeout: .seconds(12)) }
            #expect(await waitUntil(.seconds(5)) { session.control.stopRequested })
            fake.send(measurement(first: 0, count: 661))
            await stopping.value
            #expect(session.isFinished)
            #expect(await waitUntil(.seconds(5)) { probe.finished })
            #expect(probe.error == nil)
            #expect(fake.stoppedWhileLive)
            #expect(fake.failures.all == [])
        }

        @Test func cancellingTheConsumerStopsTheSession() async throws {
            let port = try FakePort()
            let fake = FakeY2(port: port, behavior: FakeBehavior())
            defer { fake.shutdown() }
            let session = startSession(path: port.path, paused: true)
            defer { session.stop() }
            let connected = Mutex(false)
            let consumer = Task {
                for await event in session.events {
                    if case .connected = event {
                        connected.withLock { $0 = true }
                    }
                }
            }
            #expect(await waitUntil(.seconds(12)) { connected.withLock { $0 } })

            consumer.cancel()
            #expect(await session.waitUntilFinished(timeout: .seconds(5)))
            #expect(fake.failures.all == [])
        }

        @Test func failureToOpenArrivesAsTheLastEvent() async throws {
            let session = Session.start(open: { throw Y2Error("no such port") }, analyze: testAnalyzer)
            var events: [SessionEvent] = []
            for await event in session.events {
                events.append(event)
            }
            #expect(events.count == 1)
            guard case .finished(let error) = try #require(events.first) else {
                Issue.record("The only event is not .finished")
                return
            }
            #expect(error == "Unable to open device: no such port")
            #expect(session.isFinished)
        }
    }
}
