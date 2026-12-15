// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Synchronization
internal import CY2IOKit

/// The iPadOS path: a user client of the Y2Driver DriverKit extension, which moves bytes between the
/// app and the Y2's USB bulk endpoints.
final class DriverKitTransport: Transport {
    private let connection: Mutex<UInt32>
    private let pending = Mutex<[UInt8]>([])

    init(entryID: UInt64) throws {
        var opened: UInt32 = 0
        let status = y2io_open(entryID, &opened)
        if status == Y2IO_NOT_FOUND {
            throw Y2Error(Discovery.driverMissingText)
        }
        if status != 0 {
            throw Y2Error(Self.describe(status))
        }
        connection = Mutex(opened)
    }

    deinit {
        close()
    }

    static func describe(_ status: Int32) -> String {
        var text = [CChar](repeating: 0, count: 256)
        y2io_describe(status, &text, text.count)
        return string(fromCString: text)
    }

    func read(maximum: Int, timeout: Duration) throws -> [UInt8] {
        if pending.withLock({ $0.isEmpty }) {
            let clock = ContinuousClock()
            let deadline = clock.now + timeout
            var buffer = [UInt8](repeating: 0, count: Int(Y2IO_MAX_TRANSFER))
            while pending.withLock({ $0.isEmpty }) {
                let remaining = clock.now.duration(to: deadline).wholeMilliseconds
                if remaining <= 0 {
                    return []
                }
                guard let handle = connection.withLock({ $0 != 0 ? $0 : nil }) else {
                    throw Y2Error("The device is closed")
                }
                var length = buffer.count
                var timedOut: Int32 = 0
                let status = y2io_read(handle, UInt64(min(remaining, Int(Y2IO_MAX_READ_TIMEOUT_MS))), &buffer, &length, &timedOut)
                if status != 0 {
                    throw Y2Error(Self.describe(status))
                }
                pending.withLock { $0 += buffer[0..<length] }
            }
        }
        return pending.withLock { pending in
            let count = min(maximum, pending.count)
            defer { pending.removeFirst(count) }
            return Array(pending[0..<count])
        }
    }

    func write(_ bytes: [UInt8]) throws {
        guard let handle = connection.withLock({ $0 != 0 ? $0 : nil }) else {
            throw Y2Error("The device is closed")
        }
        var offset = 0
        while offset < bytes.count {
            let chunk = Array(bytes[offset..<min(bytes.count, offset + Int(Y2IO_MAX_TRANSFER))])
            let status = y2io_write(handle, chunk, chunk.count)
            if status != 0 {
                throw Y2Error(Self.describe(status))
            }
            offset += chunk.count
        }
    }

    func close() {
        let handle = connection.withLock { value in
            defer { value = 0 }
            return value
        }
        y2io_close(handle)
    }
}
