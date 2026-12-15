// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Darwin
import Foundation
import Synchronization

/// A POSIX serial port at 115200 baud, 8N1, raw, without flow control.
final class SerialTransport: Transport {
    private struct State {
        var descriptor: Int32
        var wakeRead: Int32
        var wakeWrite: Int32
        var users = 0
        var closed = false
    }

    private let state: Mutex<State>

    init(path: String) throws {
        let descriptor = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        if descriptor < 0 {
            throw Y2Error(Self.errnoText())
        }
        var pipeEnds: [Int32] = [0, 0]
        guard pipe(&pipeEnds) == 0 else {
            let text = Self.errnoText()
            Darwin.close(descriptor)
            throw Y2Error(text)
        }
        for end in pipeEnds {
            _ = fcntl(end, F_SETFL, fcntl(end, F_GETFL) | O_NONBLOCK)
        }
        state = Mutex(State(descriptor: descriptor, wakeRead: pipeEnds[0], wakeWrite: pipeEnds[1]))
        do {
            try configure(descriptor)
        } catch {
            close()
            throw error
        }
    }

    deinit {
        close()
    }

    private func configure(_ descriptor: Int32) throws {
        if ioctl(descriptor, TIOCEXCL) != 0 {
            throw Y2Error("Unable to take exclusive use of the port: " + Self.errnoText())
        }
        var settings = termios()
        if tcgetattr(descriptor, &settings) != 0 {
            throw Y2Error(Self.errnoText())
        }
        cfmakeraw(&settings)
        settings.c_cflag &= ~tcflag_t(PARENB | CSTOPB | CSIZE | CRTSCTS)
        settings.c_cflag |= tcflag_t(CS8 | CLOCAL | CREAD)
        settings.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        settings.c_cc.16 = 0  // VMIN
        settings.c_cc.17 = 0  // VTIME
        if cfsetspeed(&settings, speed_t(115200)) != 0 || tcsetattr(descriptor, TCSANOW, &settings) != 0 {
            throw Y2Error(Self.errnoText())
        }
    }

    private static func errnoText() -> String {
        String(cString: strerror(errno))
    }

    /// The descriptors for one read or write, which close() leaves open until endUse() follows.
    private func beginUse() throws -> (descriptor: Int32, wake: Int32) {
        let acquired: (descriptor: Int32, wake: Int32)? = state.withLock {
            if $0.closed { return nil }
            $0.users += 1
            return ($0.descriptor, $0.wakeRead)
        }
        guard let acquired else {
            throw Y2Error("The port is closed")
        }
        return acquired
    }

    func read(maximum: Int, timeout: Duration) throws -> [UInt8] {
        let (descriptor, wake) = try beginUse()
        defer { endUse() }

        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var buffer = [UInt8](repeating: 0, count: maximum)
        while true {
            let remaining = max(0, clock.now.duration(to: deadline).wholeMilliseconds)
            var polled = [pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0), pollfd(fd: wake, events: Int16(POLLIN), revents: 0)]
            let ready = poll(&polled, 2, Int32(min(remaining, Int(Int32.max))))
            if ready < 0 {
                if errno == EINTR { continue }
                throw Y2Error(Self.errnoText())
            }
            if polled[1].revents != 0 {
                throw Y2Error("The port was closed")
            }
            if ready == 0 {
                return []
            }
            let count = Darwin.read(descriptor, &buffer, maximum)
            if count > 0 {
                return Array(buffer[0..<count])
            }
            if count == 0 {
                throw Y2Error("The device disconnected")
            }
            if errno == EAGAIN || errno == EINTR {
                if clock.now >= deadline { return [] }
                continue
            }
            throw Y2Error(Self.errnoText())
        }
    }

    func write(_ bytes: [UInt8]) throws {
        let (descriptor, _) = try beginUse()
        defer { endUse() }
        let clock = ContinuousClock()
        let deadline = clock.now + .milliseconds(1000)
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                offset += count
                continue
            }
            if count < 0 && errno == EINTR { continue }
            if count < 0 && errno != EAGAIN {
                throw Y2Error(Self.errnoText())
            }
            let remaining = clock.now.duration(to: deadline).wholeMilliseconds
            if remaining <= 0 {
                throw Y2Error("Timed out writing to the port")
            }
            var polled = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
            _ = poll(&polled, 1, Int32(remaining))
        }
    }

    func close() {
        let toRelease: State? = state.withLock {
            guard !$0.closed else { return nil }
            $0.closed = true
            var one: UInt8 = 1
            _ = Darwin.write($0.wakeWrite, &one, 1)
            return $0.users > 0 ? nil : $0
        }
        if let toRelease {
            Self.release(toRelease)
        }
    }

    private func endUse() {
        let toRelease: State? = state.withLock {
            $0.users -= 1
            return $0.closed && $0.users == 0 ? $0 : nil
        }
        if let toRelease {
            Self.release(toRelease)
        }
    }

    private static func release(_ state: State) {
        Darwin.close(state.descriptor)
        Darwin.close(state.wakeRead)
        Darwin.close(state.wakeWrite)
    }
}
