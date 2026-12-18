// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import Foundation
import Observation
import SwiftUI
import Y2

extension Color {
    init(_ rgb: RGB) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }
}

@MainActor @Observable final class Instrument {
    enum State {
        case disconnected
        case connecting
        case live
        case stopping
    }

    private var session: Session?
    private var candidates: [DeviceCandidate] = []
    private var failedPorts: [String]?
    private var chosenPort: String?
    var state = State.disconnected
    var paused = false
    var inForeground = true
    var ports: [String] = []
    var port = "" {
        didSet { if port != oldValue { failedPorts = nil } }
    }
    var reading: Reading?
    var error: String?
    var driverSetting = DriverSetting.unknown(failure: nil)
    private var driverSettingAnswered = false

    var canResume: Bool { paused || failedPorts != nil }

    var canPauseOrResume: Bool { canResume || (state != .stopping && Discovery.unsupportedReason == nil) }

    var isConnectingOrLive: Bool { state == .connecting || state == .live }

    var needsPortChoice: Bool { ports.count > 1 || (chosenPort != nil && port.isEmpty && !ports.isEmpty) }

    var status: String {
        switch state {
        case .connecting: return "Connecting"
        case .live: return "Live"
        case .stopping: return paused ? "Pausing" : "Stopping"
        case .disconnected:
            if Discovery.unsupportedReason != nil { return "Not supported on this device" }
            if paused { return "Paused" }
            if failedPorts != nil { return "Stopped" }
            if let chosenPort, !ports.contains(chosenPort) { return "Waiting for \(Self.portName(chosenPort))" }
            #if os(macOS)
            if ports.isEmpty { return "Looking for the Y2" }
            if port.isEmpty { return "Choose the Y2's serial port" }
            #else
            if ports.isEmpty { return driverSetting == .off ? "Turn on the Y2 Spectrometer driver" : "Connect the Y2" }
            #endif
            return "Waiting for the Y2"
        }
    }

    #if os(macOS)
    private static let portKey = "serialPort"
    #endif

    /// What to do while no session is running, or nil where there is nothing to do but wait.
    var waitingAdvice: String? {
        guard state == .disconnected, Discovery.unsupportedReason == nil else { return nil }
        #if os(macOS)
        if paused { return "Reading is paused. Choose Resume to continue." }
        if failedPorts != nil { return "Choose Resume, or unplug the Y2 and plug it in again." }
        if ports.isEmpty { return "Connect the Y2 to this Mac by USB." }
        if let chosenPort, !ports.contains(chosenPort) {
            return "Connect the Y2 to the USB socket it was in, or choose another port."
        }
        if port.isEmpty {
            return """
                More than one serial port of the Y2's kind is connected. Choose the Y2's port. To tell which it is, \
                unplug the Y2 and see which port leaves the list.
                """
        }
        return nil
        #else
        if paused { return "Reading is paused. Tap Resume to continue." }
        if failedPorts != nil { return "Tap Resume, or unplug the Y2 and plug it in again." }
        return ports.isEmpty ? noDeviceAdvice : nil
        #endif
    }

    /// Whether the app is waiting for a Y2 to be found, which on iPad the driver's setting in Settings can prevent.
    var isLookingForDevice: Bool {
        state == .disconnected && !paused && failedPorts == nil && ports.isEmpty && Discovery.unsupportedReason == nil
    }

    /// Whether to offer the app's page of Settings, where the driver is turned on: while no Y2 is found and the
    /// system's latest answer is not that the driver is on.
    var offersDriverSettings: Bool { isLookingForDevice && driverSettingAnswered && driverSetting != .on }

    /// What to do while no Y2 is found on iPad, as far as the driver's setting in Settings is known.
    var noDeviceAdvice: String {
        switch driverSetting {
        case .off:
            """
            Turn on the Y2 Spectrometer driver in Settings → Apps → Crumpets. If the Y2 is connected, unplug it and \
            plug it in again.
            """
        case .on:
            "Connect the Y2. If it is connected, unplug it and plug it in again."
        case .unknown:
            """
            Connect the Y2. If it is connected, turn on its driver, Y2 Spectrometer, in Settings → Apps → Crumpets, \
            then unplug the Y2 and plug it in again. The driver needs an iPad with an M1 or later chip.
            """
        }
    }

    /// Why iPadOS did not say whether the driver is on, when it was asked and the query failed.
    var driverSettingFailure: String? {
        if case .unknown(let failure) = driverSetting { failure } else { nil }
    }

    /// The name a serial port is shown by, such as cu.usbserial-110 for /dev/cu.usbserial-110.
    static func portName(_ id: String) -> String {
        URL(fileURLWithPath: id).lastPathComponent
    }

    func refreshPorts() {
        candidates = Discovery.candidates()
        let found = candidates.map(\.id)
        if found != ports { ports = found }
        // Nothing asks the system while a Y2 is found, so its last answer is out of date once the Y2 is gone.
        if !ports.isEmpty, driverSetting != .unknown(failure: nil) { driverSetting = .unknown(failure: nil) }
        if !ports.isEmpty, driverSettingAnswered { driverSettingAnswered = false }
        if let chosenPort {
            port = ports.contains(chosenPort) ? chosenPort : ""
        } else if port.isEmpty || !ports.contains(port) {
            port = ports.count == 1 ? ports[0] : ""
            #if os(macOS)
            // The port chosen in an earlier run counts as chosen only while it is one of several. A lone port is
            // taken whatever was chosen before, so a Y2 moved to another USB socket is not waited for.
            if ports.count > 1, let remembered = UserDefaults.standard.string(forKey: Self.portKey),
               ports.contains(remembered) {
                chosenPort = remembered
                port = remembered
            }
            #endif
        }
    }

    #if os(iOS)
    /// Asks the system whether the driver is turned on, while no Y2 is found and the answer can say why. The answer
    /// is dropped if a Y2 is found before it arrives.
    func refreshDriverSetting() async {
        guard ports.isEmpty, inForeground, Discovery.unsupportedReason == nil else { return }
        let setting = await Task.detached { Discovery.driverSetting() }.value
        guard ports.isEmpty else { return }
        if !driverSettingAnswered { driverSettingAnswered = true }
        if setting != driverSetting { driverSetting = setting }
    }
    #endif

    func choose(_ selection: String) {
        chosenPort = selection.isEmpty ? nil : selection
        port = selection
        #if os(macOS)
        UserDefaults.standard.set(chosenPort, forKey: Self.portKey)
        #endif
    }

    func connectIfReady() {
        guard session == nil, inForeground, Discovery.unsupportedReason == nil else { return }
        refreshPorts()
        guard !paused else { return }
        if let failedPorts {
            guard failedPorts != ports else { return }
            self.failedPorts = nil
        }
        guard let candidate = candidates.first(where: { $0.id == port }) else { return }
        start(candidate)
    }

    func setForeground(_ active: Bool) {
        inForeground = active
        if active { failedPorts = nil } else { stop() }
    }

    func pause() {
        paused = true
        stop()
    }

    func resume() {
        paused = false
        failedPorts = nil
        error = nil
        connectIfReady()
    }

    func stop() {
        guard let session, state != .stopping else { return }
        state = .stopping
        session.stop()
    }

    private func start(_ candidate: DeviceCandidate) {
        let session = Session.start(candidate)
        self.session = session
        state = .connecting
        // The task holds only the stream: holding the session would keep it running after the instrument is released.
        Task { [weak self, events = session.events] in
            for await event in events {
                self?.handle(event)
            }
        }
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .connected:
            break
        case .reading(let reading):
            self.reading = reading
            error = nil
            if state != .stopping { state = .live }
        case .finished(let failure):
            if let failure {
                error = failure
                // A session stopped for the background reconnects in the foreground even if its stop failed.
                if state != .stopping { recordFailure() }
            }
            session = nil
            state = .disconnected
        }
    }

    private func recordFailure() {
        // The list is not refreshed during a session, and only a change after the failure is a reason to retry.
        let failed = port
        refreshPorts()
        failedPorts = port == failed ? ports : nil
    }
}
