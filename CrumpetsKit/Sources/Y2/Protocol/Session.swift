// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Synchronization

public enum SessionEvent: Sendable {
    /// The engine has synchronized with the device and switched it to automatic exposure. Streaming starts
    /// next unless the session is paused.
    case connected
    case reading(Reading)
    /// The last event. `error` is nil after a stop() and otherwise the terminal error text.
    case finished(error: String?)
}

/// The state the session's thread polls between reads.
final class SessionControl: @unchecked Sendable {
    enum Wake {
        case changed
        case timedOut
    }

    struct State {
        var stop: Bool
        var paused: Bool
        var generation: Int
    }

    private let condition = NSCondition()
    private var stopFlag = false
    private var pauseFlag: Bool
    private var finishedFlag = false
    private var generation = 0

    init(paused: Bool) {
        pauseFlag = paused
    }

    var state: State {
        condition.withLock { State(stop: stopFlag, paused: pauseFlag, generation: generation) }
    }

    var stopRequested: Bool {
        condition.withLock { stopFlag }
    }

    var finished: Bool {
        condition.withLock { finishedFlag }
    }

    func requestStop() {
        condition.withLock {
            stopFlag = true
            generation += 1
            condition.broadcast()
        }
    }

    func setPaused(_ value: Bool) {
        condition.withLock {
            pauseFlag = value
            generation += 1
            condition.broadcast()
        }
    }

    func markFinished() {
        condition.withLock {
            finishedFlag = true
            condition.broadcast()
        }
    }

    /// Returns when stop or pause state has changed since `state` returned `generation`, or when `timeout`
    /// elapses.
    func waitForChange(after generation: Int, timeout: Duration) -> Wake {
        let deadline = ContinuousClock.now + timeout
        return condition.withLock {
            while self.generation == generation {
                if !wait(until: deadline) { return .timedOut }
            }
            return .changed
        }
    }

    /// Blocks the calling thread.
    func waitUntilFinished(deadline: ContinuousClock.Instant) -> Bool {
        condition.withLock {
            while !finishedFlag {
                if !wait(until: deadline) { return finishedFlag }
            }
            return true
        }
    }

    /// Waits on the condition, which the caller holds; false once `deadline` has passed.
    private func wait(until deadline: ContinuousClock.Instant) -> Bool {
        let remaining = ContinuousClock.now.duration(to: deadline)
        if remaining <= .zero { return false }
        let (seconds, attoseconds) = remaining.components
        _ = condition.wait(until: Date(timeIntervalSinceNow: Double(seconds) + Double(attoseconds) / 1e18))
        return true
    }
}

/// One connection to a Y2, run on its own thread. Create with start(); consume `events` on any
/// actor; the stream ends after `.finished`. Releasing the last reference stops the session, and so
/// does cancelling the task that consumes `events`.
public final class Session: Sendable {
    /// Delivery is unbounded; readings arrive about once per exposure.
    public let events: AsyncStream<SessionEvent>
    let control: SessionControl

    private static let live = Mutex<[ObjectIdentifier: SessionControl]>([:])

    init(events: AsyncStream<SessionEvent>, control: SessionControl) {
        self.events = events
        self.control = control
    }

    deinit {
        control.requestStop()
    }

    /// Opens the candidate on the session's thread, so a failure to open arrives as `.finished(error:)`.
    public static func start(_ candidate: DeviceCandidate) -> Session {
        start { try Discovery.openTransport(candidate) }
    }

    /// For tests and other transports: `open` runs on the session's thread.
    public static func start(open: @escaping @Sendable () throws -> any Transport) -> Session {
        start(open: open, analyze: Analyzer.analyze)
    }

    static func start(
        open: @escaping @Sendable () throws -> any Transport, analyze: @escaping @Sendable (RawReading) -> Reading,
        paused: Bool = false
    ) -> Session {
        let (events, continuation) = AsyncStream<SessionEvent>.makeStream()
        let control = SessionControl(paused: paused)
        continuation.onTermination = { _ in control.requestStop() }
        let key = ObjectIdentifier(control)
        live.withLock { $0[key] = control }
        let thread = Thread {
            var failure: String?
            do {
                let transport = try open()
                let engine = Engine(
                    transport: transport, control: control, analyze: analyze, emit: { continuation.yield($0) })
                failure = engine.run()
                transport.close()
            } catch {
                failure = "Unable to open device: " + Engine.describe(error)
            }
            control.markFinished()
            _ = live.withLock { $0.removeValue(forKey: key) }
            continuation.yield(.finished(error: failure))
            continuation.finish()
        }
        thread.name = "Y2 session"
        thread.qualityOfService = .userInitiated
        thread.start()
        return Session(events: events, control: control)
    }

    /// Asks the engine to stop streaming and close; returns at once. `.finished` follows. The engine
    /// notices between frames, so a device that has gone quiet delays it until the read times out.
    public func stop() {
        control.requestStop()
    }

    /// Stops streaming (the device is told to stop) but keeps the connection until resume() or stop().
    /// No readings are delivered while paused.
    public func pause() {
        control.setPaused(true)
    }

    public func resume() {
        control.setPaused(false)
    }

    public var isFinished: Bool {
        control.finished
    }

    /// Waits until the engine has returned and the transport is closed, which is just before `.finished`
    /// is yielded; false if `timeout` elapsed first.
    public func waitUntilFinished(timeout: Duration) async -> Bool {
        await Self.wait(for: [control], timeout: timeout)
    }

    /// Stops every live session and waits up to `timeout` for their transports to close (the app's
    /// termination path).
    public static func stopAll(timeout: Duration = .seconds(16)) async {
        let controls = live.withLock { Array($0.values) }
        for control in controls {
            control.requestStop()
        }
        _ = await wait(for: controls, timeout: timeout)
    }

    private static func wait(for controls: [SessionControl], timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        return await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                continuation.resume(returning: controls.allSatisfy { $0.waitUntilFinished(deadline: deadline) })
            }
        }
    }
}
