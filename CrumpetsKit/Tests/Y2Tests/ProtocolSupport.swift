// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Dispatch
import Foundation
import Synchronization
import Testing

@testable import Y2

let deviceID = "Y21B7W10034CCPD"

/// The parent of every Y2 test. Serial, because the protocol tests' timing checks assume an unloaded
/// machine and Session.stopAll stops every live session.
@Suite(.serialized)
enum SerializedTests {}

/// A device-to-host frame: CC 81, a 3-byte little-endian length, the command, the payload, a checksum and CRLF.
func response(_ command: UInt8, _ payload: [UInt8]) -> [UInt8] {
    var frame: [UInt8] = [0xCC, 0x81]
    let length = 9 + payload.count
    frame += [UInt8(length & 0xFF), UInt8((length >> 8) & 0xFF), UInt8((length >> 16) & 0xFF), command]
    frame += payload
    frame.append(Wire.checksum(frame))
    frame += [0x0D, 0x0A]
    return frame
}

let measurementExposureBits = Float(30).bitPattern
let measurementSerial: UInt32 = 0x9d67_2401
let measurementInfo: UInt64 = 0x1234_abcd_9876

func measurementKeys() -> (a: UInt16, b: UInt16) {
    let timeHigh = UInt16(truncatingIfNeeded: measurementExposureBits >> 16)
    let timeLow = UInt16(truncatingIfNeeded: measurementExposureBits)
    let serialHigh = UInt16(truncatingIfNeeded: measurementSerial >> 16)
    let serialLow = UInt16(truncatingIfNeeded: measurementSerial)
    let info0 = UInt16(truncatingIfNeeded: measurementInfo)
    let info1 = UInt16(truncatingIfNeeded: measurementInfo >> 16)
    let info2 = UInt16(truncatingIfNeeded: measurementInfo >> 32)
    return (
        a: (timeHigh ^ timeHigh.byteSwapped) ^ (serialHigh ^ serialLow) ^ (info0 ^ info1),
        b: (timeLow ^ timeLow.byteSwapped) ^ serialLow ^ info2
    )
}

/// A GET_DATA frame for a 30 ms exposure whose sample i decodes to (first + i) / 1e6.
func measurement(first: Int, count: Int) -> [UInt8] {
    let keys = measurementKeys()
    var payload: [UInt8] = [0x00]
    payload += Wire.littleEndian(30_000)
    payload += [0x22, 0x96]
    payload += Wire.littleEndian(measurementSerial)
    payload += (0..<8).map { UInt8(truncatingIfNeeded: measurementInfo >> (8 * UInt64($0))) }
    for index in 0..<count {
        let word = UInt16(first + index) ^ (index < count / 2 ? keys.a : keys.b)
        payload += [UInt8(word & 0xFF), UInt8(word >> 8)]
    }
    return response(MessageType.getData, payload)
}

let rangePayload: [UInt8] = [0x54, 0x01, 0xE8, 0x03]
let exposurePayload: [UInt8] = [0x30, 0x75, 0x00, 0x00]

/// Failures found inside a fake device's callbacks, which run outside the test's task.
final class Failures: Sendable {
    private let messages = Mutex<[String]>([])

    func record(_ message: String) {
        messages.withLock { $0.append(message) }
    }

    var all: [String] { messages.withLock { $0 } }
}

/// A pseudo-terminal: the device side is the master, the Y2 session opens the slave path.
final class FakePort: Sendable {
    let master: Int32
    let slave: Int32
    let path: String

    init() throws {
        let master = posix_openpt(O_RDWR | O_NOCTTY)
        try #require(master >= 0)
        try #require(fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK) == 0)
        try #require(grantpt(master) == 0)
        try #require(unlockpt(master) == 0)
        let name = try #require(ptsname(master))
        path = String(cString: name)
        let slave = open(path, O_RDWR | O_NOCTTY)
        try #require(slave >= 0)
        var settings = termios()
        try #require(tcgetattr(slave, &settings) == 0)
        cfmakeraw(&settings)
        try #require(tcsetattr(slave, TCSANOW, &settings) == 0)
        self.master = master
        self.slave = slave
    }

    deinit {
        close(slave)
        close(master)
    }

    /// Reads and discards what the device sends toward the slave for `duration`.
    func drainSlave(for duration: Duration) {
        let clock = ContinuousClock()
        let deadline = clock.now + duration
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let remaining = clock.now.duration(to: deadline).wholeMilliseconds
            if remaining <= 0 { return }
            var polled = pollfd(fd: slave, events: Int16(POLLIN), revents: 0)
            if poll(&polled, 1, Int32(remaining)) > 0 {
                #expect(read(slave, &buffer, buffer.count) > 0)
            }
        }
    }

    /// Writes all of `bytes` to the master, waiting up to 5 s whenever the pty buffer is full.
    func send(_ bytes: [UInt8], failures: Failures) {
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
            if count < 0 && errno == EINTR { continue }
            if count < 0 && errno == EAGAIN {
                var polled = pollfd(fd: master, events: Int16(POLLOUT), revents: 0)
                if poll(&polled, 1, 5000) != 1 {
                    failures.record("The session stopped reading")
                    return
                }
                continue
            }
            if count <= 0 {
                failures.record("write to the master failed: \(String(cString: strerror(errno)))")
                return
            }
            offset += count
        }
    }
}

/// A repeating or one-shot timer on a serial queue.
final class Ticker: @unchecked Sendable {
    private let queue: DispatchQueue
    private let handler: @Sendable () -> Void
    private var source: DispatchSourceTimer?

    init(queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
        self.queue = queue
        self.handler = handler
    }

    var isActive: Bool { source != nil }

    func start(milliseconds: Int) {
        stop()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(milliseconds), repeating: .milliseconds(milliseconds))
        timer.setEventHandler(handler: handler)
        source = timer
        timer.resume()
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}

/// Reads whatever the session writes to the master and hands it to `onBytes` on `queue`.
final class PortReader: @unchecked Sendable {
    let queue: DispatchQueue
    private var source: DispatchSourceRead?

    init(port: FakePort, queue: DispatchQueue = DispatchQueue(label: "fake y2"), onBytes: @escaping @Sendable ([UInt8]) -> Void, failures: Failures) {
        self.queue = queue
        let source = DispatchSource.makeReadSource(fileDescriptor: port.master, queue: queue)
        // The handler holds the port, so its descriptors stay open until the cancelled source lets go of them.
        source.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 256)
            let count = read(port.master, &bytes, bytes.count)
            if count < 0 && errno == EAGAIN { return }
            if count <= 0 {
                failures.record("read from the master failed")
                return
            }
            onBytes(Array(bytes[0..<count]))
        }
        self.source = source
        source.resume()
    }

    func stop() {
        queue.sync {
            source?.cancel()
            source = nil
        }
    }
}

/// What the tests see of a session's events.
final class SessionProbe: Sendable {
    struct State {
        var connected = false
        /// How many readings arrived before `.connected`; nil until it arrives.
        var readingsBeforeConnected: Int?
        var readings: [Reading] = []
        var finished = false
        var error: String?
    }

    let session: Session
    private let state = Mutex(State())

    init(_ session: Session) {
        self.session = session
        Task { [self] in
            for await event in session.events {
                state.withLock {
                    switch event {
                    case .connected:
                        $0.connected = true
                        $0.readingsBeforeConnected = $0.readings.count
                    case .reading(let reading): $0.readings.append(reading)
                    case .finished(let error):
                        $0.finished = true
                        $0.error = error
                    }
                }
            }
        }
    }

    var snapshot: State { state.withLock { $0 } }
    var connected: Bool { snapshot.connected }
    var readingsBeforeConnected: Int? { snapshot.readingsBeforeConnected }
    var readings: [Reading] { snapshot.readings }
    var finished: Bool { snapshot.finished }
    var error: String? { snapshot.error }
}

let testAnalyzer: @Sendable (RawReading) -> Reading = {
    Reading(raw: $0, tm30: .unavailable("not analysed"), metrics: .unavailable("not analysed"))
}

func startSession(
    path: String, paused: Bool = false, analyze: @escaping @Sendable (RawReading) -> Reading = testAnalyzer
) -> Session {
    Session.start(open: { try SerialTransport(path: path) }, analyze: analyze, paused: paused)
}

func waitUntil(_ timeout: Duration, _ condition: @Sendable () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline { return condition() }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

extension Tm30Outcome {
    var isAvailable: Bool {
        if case .available = self { true } else { false }
    }
}

extension MetricsOutcome {
    var isAvailable: Bool {
        if case .available = self { true } else { false }
    }
}
