// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Dispatch
import Foundation
import Synchronization
import Testing

@testable import Y2

extension SerializedTests {
struct Device {
    @Test func noiseIsRejectedAsNotAMessage() async throws {
        let port = try FakePort()
        let failures = Failures()
        let garbage = [UInt8](repeating: UInt8(ascii: "U"), count: 4096)
        let queue = DispatchQueue(label: "flood")
        let flood = Mutex<Ticker?>(nil)
        let reader = PortReader(
            port: port, queue: queue,
            onBytes: { _ in
                flood.withLock {
                    guard $0 == nil else { return }
                    let ticker = Ticker(queue: queue) {
                        _ = garbage.withUnsafeBytes { write(port.master, $0.baseAddress, $0.count) }
                    }
                    ticker.start(milliseconds: 5)
                    $0 = ticker
                }
            }, failures: failures)
        defer {
            queue.sync { flood.withLock { $0?.stop() } }
            reader.stop()
        }

        let session = startSession(path: port.path)
        defer { session.stop() }
        let probe = SessionProbe(session)
        #expect(await waitUntil(.seconds(12)) { probe.finished })
        let failure = try #require(probe.error)
        #expect(failure.contains("not a valid message"), "\(failure)")
        #expect(failures.all == [])
    }

    @Test func lineThatNeverPausesGetsNoCommand() async throws {
        let port = try FakePort()
        let frame = measurement(first: 0, count: 661)
        let done = Mutex(false)
        let commanded = Mutex(false)
        let deviceExited = Mutex(false)
        let device = Thread {
            // The thread holds the port, so its descriptors stay open until the thread exits.
            let master = port.master
            var offset = 0
            while !done.withLock({ $0 }) {
                var ready = pollfd(fd: master, events: Int16(POLLIN | POLLOUT), revents: 0)
                if poll(&ready, 1, 5) <= 0 { continue }
                var bytes = [UInt8](repeating: 0, count: 256)
                if ready.revents & Int16(POLLIN) != 0, read(master, &bytes, bytes.count) > 0 {
                    commanded.withLock { $0 = true }
                }
                if ready.revents & Int16(POLLOUT) != 0 {
                    let count = frame[offset...].withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
                    if count > 0 { offset = (offset + count) % frame.count }
                }
            }
            deviceExited.withLock { $0 = true }
        }
        device.start()
        defer { done.withLock { $0 = true } }

        let session = startSession(path: port.path)
        defer { session.stop() }
        let probe = SessionProbe(session)
        #expect(await waitUntil(.seconds(12)) { probe.finished })
        let failure = try #require(probe.error)
        #expect(failure.contains("without pausing"), "\(failure)")
        #expect(!commanded.withLock { $0 }, "A command reached a line that never pauses")
        #expect(await session.waitUntilFinished(timeout: .seconds(5)))
        done.withLock { $0 = true }
        #expect(await waitUntil(.seconds(5)) { deviceExited.withLock { $0 } })
    }

    @Test func unresponsiveIdleDeviceTimesOut() async throws {
        let port = try FakePort()
        let failures = Failures()
        let modeQueries = Mutex(0)
        let server = CommandServer(port: port, failures: failures) { type, _ in
            switch type {
            case 8: return Array(deviceID.utf8)
            case 15: return rangePayload
            case 13: return exposurePayload
            case 10: return []
            case 11:
                // The first query finds manual mode, the one after the session switches to automatic
                // exposure confirms it, and none of the keep-alive queries after that is answered.
                let count = modeQueries.withLock {
                    $0 += 1
                    return $0
                }
                return count > 2 ? nil : [count == 1 ? 0 : 1]
            default: return nil
            }
        }
        defer { server.stop() }

        let session = startSession(path: port.path, paused: true)
        let probe = SessionProbe(session)
        #expect(await waitUntil(.seconds(10)) { modeQueries.withLock { $0 } > 2 })
        session.stop()
        #expect(await session.waitUntilFinished(timeout: .seconds(12)))
        #expect(await waitUntil(.seconds(5)) { probe.finished })
        let failure = try #require(probe.error)
        #expect(failure.contains("Timeout"), "\(failure)")
        #expect(failures.all == [])
    }

    struct AutomaticExposureRow: Sendable, CustomTestStringConvertible {
        let name: String
        let startMode: UInt8
        let startExposureUs: UInt32
        let refused: UInt8
        let expectedSettings: [UInt8]
        let expectedExposureUs: UInt32
        let error: String

        var testDescription: String { name }

        static let all = [
            AutomaticExposureRow(
                name: "manual", startMode: 0, startExposureUs: 30000, refused: 0, expectedSettings: [0x0A],
                expectedExposureUs: 30000, error: ""),
            AutomaticExposureRow(
                name: "manual-too-long", startMode: 0, startExposureUs: 3_000_000, refused: 0,
                expectedSettings: [0x0C, 0x0A], expectedExposureUs: 2_000_000, error: ""),
            AutomaticExposureRow(
                name: "manual-too-short", startMode: 0, startExposureUs: 500, refused: 0,
                expectedSettings: [0x0C, 0x0A], expectedExposureUs: 1000, error: ""),
            AutomaticExposureRow(
                name: "automatic", startMode: 1, startExposureUs: 30000, refused: 0, expectedSettings: [],
                expectedExposureUs: 30000, error: ""),
            AutomaticExposureRow(
                name: "automatic-too-short", startMode: 1, startExposureUs: 500, refused: 0,
                expectedSettings: [0x0C, 0x0A], expectedExposureUs: 1000, error: ""),
            AutomaticExposureRow(
                name: "refuses-mode", startMode: 0, startExposureUs: 30000, refused: 10, expectedSettings: [0x0A],
                expectedExposureUs: 30000, error: "did not switch to automatic exposure"),
            AutomaticExposureRow(
                name: "refuses-exposure", startMode: 0, startExposureUs: 500, refused: 12, expectedSettings: [0x0C],
                expectedExposureUs: 500, error: "did not accept an exposure time"),
        ]
    }

    @Test(arguments: AutomaticExposureRow.all)
    func automaticExposure(row: AutomaticExposureRow) async throws {
        struct Device {
            var mode: UInt8
            var exposureUs: UInt32
            var settings: [UInt8] = []
            var started = false
        }
        let port = try FakePort()
        let failures = Failures()
        let device = Mutex(Device(mode: row.startMode, exposureUs: row.startExposureUs))
        let server = CommandServer(port: port, failures: failures) { type, command in
            device.withLock { device in
                var payload: [UInt8] = []
                switch type {
                case 4: return nil
                case 8: payload = Array(deviceID.utf8)
                case 15: payload = rangePayload
                case 10: if row.refused != 10 { device.mode = command[6] }
                case 11: payload = [device.mode]
                case 12: if row.refused != 12 { device.exposureUs = Wire.uint32LE(command, 6) }
                case 13: payload = Wire.littleEndian(device.exposureUs)
                default:
                    failures.record("Unexpected device command \(type)")
                    return nil
                }
                if device.started {
                    if type != 11 { failures.record("Command \(type) after the session started") }
                } else if type == 10 || type == 12 {
                    device.settings.append(type)
                }
                return payload
            }
        }
        defer { server.stop() }

        let session = startSession(path: port.path, paused: true)
        let probe = SessionProbe(session)
        defer { session.stop() }
        #expect(await waitUntil(.seconds(12)) { probe.connected || probe.finished })
        device.withLock { $0.started = probe.connected }
        #expect(probe.connected || !row.error.isEmpty, "\(probe.error ?? "")")
        let state = device.withLock { $0 }
        #expect(state.settings == row.expectedSettings)
        #expect(state.exposureUs == row.expectedExposureUs)
        if row.error.isEmpty {
            #expect(probe.error == nil)
            #expect(state.mode == 1)
            session.stop()
        } else {
            #expect(await waitUntil(.seconds(5)) { probe.finished })
            let failure = try #require(probe.error)
            #expect(failure.contains(row.error), "\(failure)")
            #expect(!probe.connected)
        }
        #expect(await session.waitUntilFinished(timeout: .seconds(12)))
        #expect(await waitUntil(.seconds(5)) { probe.finished })
        if row.error.isEmpty {
            #expect(probe.error == nil)
        }
        #expect(failures.all == [])
    }

    @Test func emptyPortFails() async throws {
        #expect(throws: Y2Error.self) {
            try Discovery.openTransport(DeviceCandidate(id: "", kind: .serialPort))
        }
        let session = Session.start(DeviceCandidate(id: "", kind: .serialPort))
        let probe = SessionProbe(session)
        #expect(await waitUntil(.seconds(5)) { probe.finished })
        let failure = try #require(probe.error)
        #expect(failure.contains("Unable to open device"), "\(failure)")
        #expect(!probe.connected)
    }
}

}

/// A device that frames commands by their length byte, answers each with the payload `reply` returns (or
/// nothing) and checks that every reply write completes.
final class CommandServer: @unchecked Sendable {
    private var reader: PortReader!
    private var buffer: [UInt8] = []

    init(port: FakePort, failures: Failures, reply: @escaping @Sendable (UInt8, [UInt8]) -> [UInt8]?) {
        reader = PortReader(
            port: port,
            onBytes: { [unowned self] bytes in
                buffer += bytes
                while buffer.count >= 6 && buffer.count >= Int(buffer[2]) {
                    let command = Array(buffer[0..<Int(buffer[2])])
                    buffer.removeFirst(command.count)
                    guard let payload = reply(command[5], command) else { continue }
                    let packet = response(command[5], payload)
                    if write(port.master, packet, packet.count) != packet.count {
                        failures.record("A reply was not written whole")
                    }
                }
            }, failures: failures)
    }

    func stop() {
        reader.stop()
    }
}
