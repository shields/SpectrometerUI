// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation

/// A byte pipe to a Y2. A session makes every call, close() included, on its own thread. An
/// implementation needs no internal locking beyond what makes close() safe to call from a second thread
/// while a read or write is in progress.
public protocol Transport: AnyObject, Sendable {
    /// Returns the bytes that arrive within `timeout`, at most `maximum` of them, or an empty array on
    /// timeout. Throws Y2Error when the device is gone or fails.
    func read(maximum: Int, timeout: Duration) throws -> [UInt8]
    /// Writes all of `bytes` or throws Y2Error.
    func write(_ bytes: [UInt8]) throws
    /// Releases the device; idempotent. Also unblocks a read in progress on another thread.
    func close()
}
