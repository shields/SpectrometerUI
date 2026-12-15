// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Dispatch
import Foundation
import Synchronization

@testable import Y2

/// Which way a fake Y2 misbehaves.
struct FakeBehavior: Sendable {
    var streamingAtOpen = false
    var silentStop = false
    var lostStop = false
    var damagedFrames = 0
    var falseHeader = false
    var shortSpectrum = false
    /// The sample count of a GET_DATA frame sent ahead of the GET_DEVICE_ID reply, before the session knows the range.
    var strayDataBeforeID: Int?
    /// The sample count of a GET_DATA frame sent ahead of every GET_EXPOSURE_MODE reply. The session asks for the
    /// mode once it knows the range, before `.connected` and in a paused session's keep-alive queries.
    var strayDataBeforeMode: Int?
    /// The payload of a GET_RANGE frame sent ahead of every GET_EXPOSURE_MODE reply, after the session has checked the range.
    var rangeBeforeMode: [UInt8]?
    /// The ID in a GET_DEVICE_ID frame sent ahead of every GET_EXPOSURE_MODE reply, after the session has checked the ID.
    var deviceIDBeforeMode: String?
}

/// A Y2 on a pseudo-terminal that streams spectra at the serial line's pace and rejects commands that
/// would desynchronize a real one. All state is confined to `reader.queue`.
final class FakeY2: @unchecked Sendable {
    let port: FakePort
    let failures = Failures()
    private let behavior: FakeBehavior
    private let baseline = measurement(first: 0, count: 661)
    private let actual: [UInt8]
    private let damaged: [UInt8]
    private var reader: PortReader!
    private var pacer: Ticker!
    private var staleStream: Ticker!

    private var commands: [UInt8] = []
    private var exposureMode: UInt8 = 0
    private var streaming: Bool
    private var stopping = false
    private var stopLost = false
    private var stoppedWhileLiveFlag = false
    private var sending = false
    private var sendingSteadily = false
    private var sendingFor = ContinuousClock.now
    private var sinceChunk = ContinuousClock.now
    private var heldReplies: [UInt8] = []
    private var outgoing: [UInt8] = []
    private var outgoingIsLast = false

    var queue: DispatchQueue { reader.queue }

    init(port: FakePort, behavior: FakeBehavior) {
        self.port = port
        self.behavior = behavior
        actual = measurement(first: 1000, count: behavior.shortSpectrum ? 660 : 661)
        var damaged = Array(actual[0..<600])
        if behavior.falseHeader {
            damaged += [0xCC, 0x81, 0x00, 0x40, 0x00]
        }
        damaged += actual[615...]
        self.damaged = damaged
        streaming = behavior.streamingAtOpen
        reader = PortReader(port: port, onBytes: { [unowned self] in handle($0) }, failures: failures)
        pacer = Ticker(queue: queue) { [unowned self] in pace() }
        staleStream = Ticker(queue: queue) { [unowned self] in staleTick() }
        if behavior.streamingAtOpen {
            queue.sync {
                transmit(baseline, last: false)
                staleStream.start(milliseconds: 300)
            }
        }
    }

    func shutdown() {
        queue.sync {
            pacer.stop()
            staleStream.stop()
        }
        reader.stop()
    }

    var stoppedWhileLive: Bool { queue.sync { stoppedWhileLiveFlag } }

    /// Writes unpaced, between the device's own callbacks.
    func send(_ bytes: [UInt8]) {
        queue.sync { rawSend(bytes) }
    }

    private func rawSend(_ bytes: [UInt8]) {
        port.send(bytes, failures: failures)
    }

    private func pace() {
        let chunk = 70
        if sinceChunk.duration(to: .now) >= .milliseconds(20) {
            sendingSteadily = false
        }
        sinceChunk = .now
        rawSend(Array(outgoing.prefix(chunk)))
        outgoing.removeFirst(min(chunk, outgoing.count))
        if !outgoing.isEmpty { return }
        pacer.stop()
        if outgoingIsLast {
            streaming = false
            stopping = false
        }
        sending = false
        let held = heldReplies
        heldReplies = []
        rawSend(held)
    }

    private func transmit(_ frame: [UInt8], last: Bool) {
        sending = true
        sendingSteadily = true
        sendingFor = .now
        sinceChunk = .now
        outgoing = frame
        outgoingIsLast = last
        pacer.start(milliseconds: 5)
    }

    private func staleTick() {
        if !stopping {
            transmit(baseline, last: false)
            return
        }
        staleStream.stop()
        transmit(behavior.silentStop ? baseline : response(0x04, Array(baseline[6..<(baseline.count - 3)])), last: true)
    }

    private func handle(_ bytes: [UInt8]) {
        commands += bytes
        while commands.count >= 6 {
            let size = Int(commands[2])
            guard size >= 9 && size <= 16 else {
                failures.record("Command size \(size) is out of range")
                return
            }
            if commands.count < size { break }
            let command = Array(commands[0..<size])
            commands.removeFirst(size)
            guard command[0] == 0xCC && command[1] == 0x01 else {
                failures.record("Command header is wrong")
                return
            }
            guard command[size - 2] == 0x0D && command[size - 1] == 0x0A else {
                failures.record("Command footer is wrong")
                return
            }
            guard Wire.checksum(command[0..<(size - 3)]) == command[size - 3] else {
                failures.record("Command checksum is wrong")
                return
            }
            if streaming && size != 9 {
                failures.record("A command with a payload desynchronizes a streaming Y2")
                return
            }
            let steady = sendingSteadily && sinceChunk.duration(to: .now) < .milliseconds(20)
            if sending && steady && sendingFor.duration(to: .now) >= .milliseconds(50) {
                failures.record("A command reached the Y2 while it was sending a spectrum")
                return
            }
            let type = command[5]
            if streaming && type != 0x04 && !(behavior.lostStop && staleStream.isActive && !stopping) {
                continue
            }
            var payload: [UInt8] = []
            switch type {
            case 8:
                payload = Array(deviceID.utf8)
                if let count = behavior.strayDataBeforeID {
                    rawSend(measurement(first: 0, count: count))
                }
            case 15: payload = rangePayload
            case 13: payload = exposurePayload
            case 11:
                payload = [exposureMode]
                if let count = behavior.strayDataBeforeMode {
                    rawSend(measurement(first: 0, count: count))
                }
                if let range = behavior.rangeBeforeMode {
                    rawSend(response(15, range))
                }
                if let id = behavior.deviceIDBeforeMode {
                    rawSend(response(8, Array(id.utf8)))
                }
            case 10:
                if command.count != 10 {
                    failures.record("SET_EXPOSURE_MODE has size \(command.count)")
                    return
                }
                exposureMode = command[6]
            case 4:
                if behavior.lostStop && staleStream.isActive && !stopLost {
                    stopLost = true
                    continue
                }
                if streaming && !stopping {
                    stopping = true
                    if !staleStream.isActive {
                        stoppedWhileLiveFlag = true
                        queue.asyncAfter(deadline: .now() + .milliseconds(20)) { [self] in
                            if !behavior.silentStop {
                                rawSend(response(0x04, Array(baseline[6..<(baseline.count - 3)])))
                            }
                            streaming = false
                            stopping = false
                        }
                    }
                }
                continue
            case 0x33:
                if exposureMode != 1 {
                    failures.record("GET_DATA arrived with exposure mode \(exposureMode), not automatic")
                    return
                }
                streaming = true
                rawSend(Array(baseline[0..<4]))
                queue.asyncAfter(deadline: .now() + .milliseconds(10)) { [self] in
                    var rest = Array(baseline[4...])
                    for _ in 0..<behavior.damagedFrames { rest += damaged }
                    rawSend(rest + actual)
                }
                continue
            default:
                failures.record("Unexpected device command \(type)")
                return
            }
            if sending {
                heldReplies += response(type, payload)
            } else {
                rawSend(response(type, payload))
            }
        }
    }
}
