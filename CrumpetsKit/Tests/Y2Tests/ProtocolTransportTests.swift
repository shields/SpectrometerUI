// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation
import Testing

@testable import Y2

extension SerializedTests {
    struct Serial {
        @Test func readReturnsBytesOrEmptyOnTimeout() throws {
            let port = try FakePort()
            let failures = Failures()
            let transport = try SerialTransport(path: port.path)
            defer { transport.close() }
            #expect(try transport.read(maximum: 16, timeout: .milliseconds(30)).isEmpty)
            port.send([1, 2, 3], failures: failures)
            #expect(try transport.read(maximum: 16, timeout: .seconds(2)) == [1, 2, 3])
            port.send([4, 5, 6, 7], failures: failures)
            var received: [UInt8] = []
            while received.count < 4 {
                received += try transport.read(maximum: 2, timeout: .seconds(2))
            }
            #expect(received == [4, 5, 6, 7])
            #expect(failures.all == [])
        }

        @Test func writeReachesTheDevice() throws {
            let port = try FakePort()
            let transport = try SerialTransport(path: port.path)
            defer { transport.close() }
            try transport.write(Wire.buildMessage(0x04))
            var bytes = [UInt8](repeating: 0, count: 16)
            var polled = pollfd(fd: port.master, events: Int16(POLLIN), revents: 0)
            #expect(poll(&polled, 1, 2000) == 1)
            let count = read(port.master, &bytes, bytes.count)
            #expect(Array(bytes[0..<max(count, 0)]) == Wire.buildMessage(0x04))
        }

        @Test func closeUnblocksAReadAndIsIdempotent() async throws {
            let port = try FakePort()
            let transport = try SerialTransport(path: port.path)
            let outcome = Outcome()
            let reader = Thread {
                do {
                    _ = try transport.read(maximum: 16, timeout: .seconds(30))
                    outcome.set("returned")
                } catch {
                    outcome.set("threw")
                }
            }
            reader.start()
            try await Task.sleep(for: .milliseconds(100))
            let clock = ContinuousClock()
            let start = clock.now
            transport.close()
            transport.close()
            #expect(await waitUntil(.seconds(2)) { outcome.value == "threw" })
            #expect(start.duration(to: clock.now) < .seconds(2))
            #expect(throws: Y2Error.self) { try transport.read(maximum: 1, timeout: .milliseconds(10)) }
            #expect(throws: Y2Error.self) { try transport.write([0]) }
        }

        @Test func openingAMissingPortThrows() {
            #expect(throws: Y2Error.self) { try SerialTransport(path: "/dev/cu.does-not-exist") }
        }
    }
}

import Synchronization

final class Outcome: Sendable {
    private let text = Mutex("")
    var value: String { text.withLock { $0 } }
    func set(_ value: String) { text.withLock { $0 = value } }
}
