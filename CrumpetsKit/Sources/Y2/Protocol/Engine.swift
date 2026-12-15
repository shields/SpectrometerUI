// SPDX-FileCopyrightText: 2026 Błażej Szczygieł <mumei6102@gmail.com>
// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// The Y2 protocol, run on the session's thread. It owns the transport and is its only user.
final class Engine {
    enum StopReason {
        case startup
        case command
        case close
    }

    private let transport: any Transport
    private let control: SessionControl
    private let analyze: @Sendable (RawReading) -> Reading
    private let emit: @Sendable (SessionEvent) -> Void
    private let clock = ContinuousClock()

    private var received: [UInt8] = []
    private var damagedFrames = 0
    private var deviceID = ""
    private var deviceIDChecked = false
    private var minNm = 0.0
    private var maxNm = 0.0
    private var rangeChecked = false
    private var exposureMilliseconds = 0.0
    private var exposureMode: UInt8?
    private var working = false

    private static let minAutoExposure = 1.0
    private static let maxAutoExposure = 2000.0

    init(
        transport: any Transport, control: SessionControl, analyze: @escaping @Sendable (RawReading) -> Reading,
        emit: @escaping @Sendable (SessionEvent) -> Void
    ) {
        self.transport = transport
        self.control = control
        self.analyze = analyze
        self.emit = emit
    }

    /// Returns the terminal error text, or nil after a stop request.
    func run() -> String? {
        var failure: String?
        do {
            guard try synchronize() else { return nil }
            if deviceID.isEmpty {
                throw ProtocolError.fatal("Unable to get the device ID")
            }
            if !deviceID.hasPrefix("Y2") {
                throw ProtocolError.fatal("The connected serial device did not identify as a Y2 spectrometer")
            }
            deviceIDChecked = true
            try transfer(MessageType.getRange)
            if minNm <= 0.0 || maxNm < minNm {
                throw ProtocolError.fatal("Unable to get the device range")
            }
            rangeChecked = true
            try transfer(MessageType.getExposure)
            if exposureMilliseconds < 0.0 {
                throw ProtocolError.fatal("Unable to get exposure time")
            }
            try transfer(MessageType.getExposureMode)
            if exposureMode == nil {
                throw ProtocolError.fatal("Unable to get exposure mode")
            }
            try enableAutomaticExposure()
            emit(.connected)
            try streamUntilStopped()
        } catch let error as ProtocolError {
            switch error {
            case .fatal(let text):
                return text
            case .timeout(let text), .read(let text):
                failure = text
            }
        } catch {
            return String(describing: error)
        }
        if working {
            do {
                try stopStreaming(.close)
            } catch let error as ProtocolError {
                if failure == nil { failure = error.text }
            } catch {
                if failure == nil { failure = String(describing: error) }
            }
        }
        return failure
    }

    private func streamUntilStopped() throws {
        while true {
            let state = control.state
            if state.stop {
                return
            }
            if working && state.paused {
                working = false
                try stopStreaming(.command)
            } else if !working && !state.paused {
                try write(MessageType.getData)
                working = true
            } else if !working {
                if control.waitForChange(after: state.generation, timeout: .milliseconds(1500)) == .timedOut {
                    try transfer(MessageType.getExposureMode)
                }
            } else {
                _ = try readData()
            }
        }
    }

    private func synchronize() throws -> Bool {
        // A Y2 pauses for at least 200 ms between spectra, so a line that never pauses is not a Y2 that a STOP can settle.
        let lineGap = Duration.milliseconds(30)
        let maxLineBusy = Duration.milliseconds(2000)
        let busy = clock.now
        while !(try readBytes(timeout: lineGap).isEmpty) {
            if busy.duration(to: clock.now) >= maxLineBusy {
                throw ProtocolError.fatal("The device sends data without pausing, which a Y2 spectrometer does not do")
            }
        }
        received.removeAll()

        if !(try stopStreaming(.startup)) {
            return false
        }
        // Without the length byte the Y2 overruns a buffer and corrupts its wavelength range until it is power cycled.
        try transfer(MessageType.getDeviceID, [0x18])
        return true
    }

    private func enableAutomaticExposure() throws {
        // Automatic exposure that starts from an exposure time outside these bounds can hang the Y2.
        let start = min(max(exposureMilliseconds, Self.minAutoExposure), Self.maxAutoExposure)
        let moves = start != exposureMilliseconds
        if moves {
            try transfer(MessageType.setExposure, Wire.littleEndian(UInt32(bitPattern: Int32(start * 1e3))))
            try transfer(MessageType.getExposure)
            if exposureMilliseconds < Self.minAutoExposure || exposureMilliseconds > Self.maxAutoExposure {
                throw ProtocolError.fatal("The Y2 did not accept an exposure time that automatic exposure can start from")
            }
        }
        // The mode read before a SET_EXPOSURE says nothing about the mode after it.
        if moves || exposureMode != 1 {
            try transfer(MessageType.setExposureMode, [1])
            try transfer(MessageType.getExposureMode)
            if exposureMode != 1 {
                throw ProtocolError.fatal("The Y2 did not switch to automatic exposure")
            }
        }
    }

    @discardableResult
    private func stopStreaming(_ reason: StopReason) throws -> Bool {
        // A Y2 left streaming by a session that never sent STOP keeps sending spectra. It usually acknowledges STOP with
        // its next spectrum, labeled STOP, but sometimes stops silently, and it ignores queries while a STOP is pending.
        // An idle Y2 ignores STOP. A command that reaches the Y2 while it is sending a spectrum, or a command with a payload,
        // such as GET_DEVICE_ID, that reaches it while it is streaming, can desynchronize its command parser until it is
        // power cycled, so commands go out only on a quiet line or right after a complete frame.
        let longestFrameInterval = 6500
        let frameOverhead = 600
        let maxFramesAfterStop = 3
        let maxClosing = 10000
        let startup = reason == .startup
        let closing = reason == .close
        let firstWait = exposureMilliseconds > 0.0
            ? min(longestFrameInterval, Int(exposureMilliseconds) + frameOverhead) : longestFrameInterval
        // A first wait sized by the last exposure can end while auto exposure lengthens the pending one and the Y2 still
        // ignores queries, so it earns another query.
        let maxSilentIntervals = firstWait < longestFrameInterval ? 2 : 1
        let stopping = clock.now
        func elapsed(_ since: ContinuousClock.Instant) -> Int { since.duration(to: clock.now).wholeMilliseconds }

        func stop() throws {
            try write(MessageType.stop)
            if !closing {
                try write(MessageType.getRange)
            }
        }
        damagedFrames = 0
        try stop()

        var retried = false
        var framesAfterStop = 0
        func stopAgain() throws {
            if retried {
                throw ProtocolError.fatal(
                    "The device keeps sending spectra and does not respond to commands. Unplug it and connect it again.")
            }
            retried = true
            framesAfterStop = 0
            try stop()
        }
        func countFrame() throws -> Bool {
            framesAfterStop += 1
            if framesAfterStop > maxFramesAfterStop {
                try stopAgain()
                return false
            }
            return true
        }

        // A prompt reply does not prove the Y2 has stopped, so wait one frame interval for a spectrum before trusting it.
        func frameDuringInterval() throws -> UInt8? {
            try write(MessageType.getExposure)
            let waited = clock.now
            var interval = longestFrameInterval
            while true {
                let remaining = interval - elapsed(waited)
                if remaining <= 0 {
                    return nil
                }
                let frame: [UInt8]
                do {
                    frame = try readFrame(timeoutMs: remaining).frame
                } catch ProtocolError.timeout(_) {
                    received.removeAll()
                    return nil
                }
                let type = frame[5]
                if type != MessageType.getExposure || frame.count != 13 {
                    return type
                }
                let exposureMs = Int(Wire.uint32LE(frame, 6) / 1000)
                interval = min(longestFrameInterval, exposureMs + frameOverhead)
            }
        }

        var silentIntervals = 0
        while true {
            if startup && control.stopRequested {
                return false
            }
            var wait = silentIntervals == 0 ? firstWait : longestFrameInterval
            if closing {
                let remaining = maxClosing - elapsed(stopping)
                if remaining <= 0 {
                    throw ProtocolError.read(reason: "The device did not stop")
                }
                wait = min(wait, remaining)
            }
            let result: (frame: [UInt8], damaged: Int)
            do {
                result = try readFrame(timeoutMs: wait)
            } catch ProtocolError.timeout(_) {
                received.removeAll()
                if closing {
                    if elapsed(stopping) >= maxClosing {
                        throw ProtocolError.read(reason: "The device did not stop")
                    }
                    // No command follows a closing STOP, so a quiet frame interval is enough.
                    break
                }
                silentIntervals += 1
                if silentIntervals > maxSilentIntervals {
                    throw ProtocolError.read(reason: "The device does not respond")
                }
                try write(MessageType.getRange)
                continue
            }
            silentIntervals = 0
            let type = result.frame[5]
            if type == MessageType.getRange && result.frame.count == 13 && result.damaged == 0 {
                guard let interruption = try frameDuringInterval() else {
                    break
                }
                if interruption != MessageType.stop {
                    try stopAgain()
                } else if !startup {
                    break
                } else if try countFrame() {
                    try write(MessageType.getRange)
                }
            } else if type == MessageType.stop && !startup {
                // Only the session's own STOP is pending, so its acknowledgement settles the Y2.
                break
            } else if try countFrame(), type == MessageType.stop {
                try write(MessageType.getRange)
            }
        }
        return true
    }

    private func write(_ type: UInt8, _ data: [UInt8] = []) throws {
        do {
            try transport.write(Wire.buildMessage(type, data))
        } catch {
            throw ProtocolError.fatal("Unable to write to the device: " + Self.describe(error))
        }
    }

    private func transfer(_ type: UInt8, _ data: [UInt8] = []) throws {
        try write(type, data)
        let maxUnrelatedMessages = 64
        let maxReplyWait = Duration.milliseconds(7500)
        let waited = clock.now
        var unrelated = 0
        while try readData() != type {
            if unrelated == maxUnrelatedMessages || waited.duration(to: clock.now) >= maxReplyWait {
                throw ProtocolError.read(reason: "No response to the command")
            }
            unrelated += 1
        }
    }

    private func readBytes(timeout: Duration) throws -> [UInt8] {
        do {
            return try transport.read(maximum: 16384, timeout: timeout)
        } catch {
            throw ProtocolError.read(reason: Self.describe(error))
        }
    }

    static func describe(_ error: any Error) -> String {
        (error as? Y2Error)?.message ?? error.localizedDescription
    }

    /// Reads one valid device frame. Bytes that are not part of one are discarded; `damaged` counts the
    /// frames dropped on the way. Every wait for more bytes may last `timeoutMs`.
    private func readFrame(timeoutMs: Int) throws -> (frame: [UInt8], damaged: Int) {
        let maxFrameLength = Wire.maxFrameLength
        // A false header inside a damaged frame must not hold back the valid frames behind it.
        let maxResyncLength = minNm > 0.0 && maxNm >= minNm ? 19 + 9 + 2 * Int(maxNm - minNm + 1) : maxFrameLength

        func fill(_ size: Int) throws {
            while received.count < size {
                let bytes = try readBytes(timeout: .milliseconds(timeoutMs))
                if bytes.isEmpty {
                    throw ProtocolError.timeout(
                        "Unable to read from the device: Timeout: no data within \(timeoutMs) ms")
                }
                received += bytes
            }
        }
        var damaged = 0
        var resyncing = false
        var discarded = 0
        func discard(_ count: Int) throws {
            received.removeFirst(count)
            discarded += count
            if discarded > maxFrameLength {
                throw ProtocolError.read(reason: "The device sends data that is not a valid message")
            }
        }
        func discardCandidate() throws {
            damaged += 1
            resyncing = true
            try discard(1)
        }
        while true {
            try fill(6)
            if !(received[0] == 0xCC && received[1] == 0x81) {
                if !resyncing {
                    damaged += 1
                    resyncing = true
                }
                var header: Int?
                for index in 1..<(received.count - 1) where received[index] == 0xCC && received[index + 1] == 0x81 {
                    header = index
                    break
                }
                try discard(header ?? received.count - (received.last == 0xCC ? 1 : 0))
                continue
            }
            let length = Int(received[2]) | Int(received[3]) << 8 | Int(received[4]) << 16
            if length < 9 || length > (resyncing ? maxResyncLength : maxFrameLength) {
                try discardCandidate()
                continue
            }
            try fill(length)
            let frame = Array(received[0..<length])
            if frame[length - 2] != 0x0D || frame[length - 1] != 0x0A
                || Wire.checksum(frame[0..<(length - 3)]) != frame[length - 3]
            {
                try discardCandidate()
                continue
            }
            received.removeFirst(length)
            return (frame, damaged)
        }
    }

    /// Reads one frame, applies it and returns its message type.
    private func readData() throws -> UInt8 {
        // A Y2 occasionally loses bytes from a spectrum on its way to the host, so a damaged frame is dropped unless the
        // damage persists.
        let maxDamagedFrames = 3
        let (frame, damaged) = try readFrame(timeoutMs: 7500)
        damagedFrames = damaged > 0 ? damagedFrames + damaged : 0
        if damagedFrames >= maxDamagedFrames {
            throw ProtocolError.read(reason: "Invalid message checksum or footer")
        }
        let type = frame[5]
        let data = Array(frame[6..<(frame.count - 3)])
        let malformed = ProtocolError.read(reason: "Unexpected response type or payload length")
        switch type {
        case MessageType.stop, MessageType.setExposureMode, MessageType.setExposure:
            break
        case MessageType.getDeviceID:
            guard !data.isEmpty else { throw malformed }
            let id = String(data.map { Character(Unicode.Scalar($0)) })
            if deviceIDChecked && id != deviceID {
                throw ProtocolError.read(reason: "The device ID changed. Unplug it and connect it again.")
            }
            deviceID = id
        case MessageType.getRange:
            guard data.count == 4 else { throw malformed }
            let reportedMin = Double(Wire.uint16LE(data, 0))
            let reportedMax = Double(Wire.uint16LE(data, 2))
            // Spectra are decoded with the range that run() checked. A reply to a GET_RANGE that stopStreaming sent can
            // arrive after stopStreaming returns, so the same range is accepted.
            if rangeChecked && (reportedMin != minNm || reportedMax != maxNm) {
                throw ProtocolError.read(
                    reason: "The device's wavelength range changed. Unplug it and connect it again.")
            }
            minNm = reportedMin
            maxNm = reportedMax
        case MessageType.getExposureMode:
            guard data.count == 1 else { throw malformed }
            exposureMode = data[0]
        case MessageType.getExposure:
            guard data.count == 4 else { throw malformed }
            exposureMilliseconds = Double(Wire.uint32LE(data, 0)) / 1e3
        case MessageType.getData:
            guard data.count > Wire.spectrumInfoSize, (data.count - Wire.spectrumInfoSize).isMultiple(of: 2) else {
                throw malformed
            }
            // A spectrum is a reading only while streaming: Session delivers none before .connected or while paused,
            // and before the GET_RANGE reply there is no range to decode one with.
            guard working else { break }
            guard let spectrum = try Wire.decodeSpectrum(data, minNm: minNm, maxNm: maxNm) else { throw malformed }
            exposureMilliseconds = Double(spectrum.exposureTime)
            deliver(spectrum, frame: frame)
        default:
            throw malformed
        }
        return type
    }

    private func deliver(_ spectrum: Wire.Spectrum, frame: [UInt8]) {
        let status: Exposure.Status =
            switch spectrum.exposureStatus {
            case 0: .normal
            case 1: .over
            case 2: .under
            default: .unknown
            }
        let mode: Exposure.Mode =
            switch exposureMode {
            case nil: .unknown
            case 1: .automatic
            default: .manual
            }
        let raw = RawReading(
            device: deviceID, capturedAt: Date(),
            exposure: Exposure(milliseconds: exposureMilliseconds, mode: mode, status: status),
            samples: spectrum.samples, frame: frame)
        emit(.reading(analyze(raw)))
    }
}
