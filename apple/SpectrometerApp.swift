import Charts
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor private func stopAllSessions() async {
    y2_stop_all()
    let deadline = ContinuousClock.now + .seconds(16)
    while y2_all_finished() == 0 && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(50))
    }
}

#if os(macOS)
@MainActor private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        y2_stop_all()
        if y2_all_finished() != 0 { return .terminateNow }
        Task {
            await stopAllSessions()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif

@MainActor private struct SpectrumView: View {
    @State private var instrument = Instrument()
    @State private var exporting: Reading?
    @State private var chooseFolder = false
    @State private var saved: URL?
    @State private var saveError: String?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                #if os(macOS)
                Picker("Serial port", selection: $instrument.port) {
                    Text(instrument.ports.isEmpty ? "No CH340 serial ports found" : "Select a port").tag("")
                    ForEach(instrument.ports, id: \.self) { Text($0).tag($0) }
                }
                .disabled(instrument.state != .disconnected)
                Button("Refresh", systemImage: "arrow.clockwise") { instrument.refreshPorts() }
                    .disabled(instrument.state != .disconnected)
                #endif
                Spacer()
                Text(instrument.state.rawValue).foregroundStyle(.secondary)
                if instrument.state == .disconnected {
                    Button("Start live", systemImage: "play.fill") { instrument.start() }
                        #if os(macOS)
                        .disabled(instrument.port.isEmpty)
                        #endif
                } else {
                    Button("Stop", systemImage: "stop.fill") { instrument.stop() }
                        .disabled(instrument.state == .stopping)
                }
            }
            if let reading = instrument.reading {
                Text(reading.device).font(.headline)
                Chart(reading.samples, id: \.wavelength) { sample in
                    LineMark(x: .value("Wavelength", sample.wavelength),
                             y: .value("Spectral irradiance", sample.irradiance))
                }
                .chartXAxisLabel("Wavelength (nm)")
                .chartYAxisLabel("Spectral irradiance (W m⁻² nm⁻¹)")
                .frame(maxHeight: .infinity)
                Text("\(reading.samples.count) samples · \(reading.exposure.formatted()) ms · \(reading.exposureStatus)")
                    .monospacedDigit()
            } else {
                ContentUnavailableView("Waiting for a spectrum", systemImage: "waveform.path.ecg")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let error = instrument.error {
                Text(error).foregroundStyle(.red).textSelection(.enabled)
            }
            if let saveError {
                Text(saveError).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Button("Save capture…", systemImage: "square.and.arrow.down") {
                    exporting = instrument.reading
                    chooseFolder = true
                }
                .disabled(instrument.reading == nil)
                if let saved {
                    #if os(macOS)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([saved])
                    }
                    #else
                    Text("Saved \(saved.lastPathComponent)").font(.caption)
                    #endif
                }
            }
        }
        .padding(24)
        .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
            defer { exporting = nil }
            saveError = nil
            do {
                let directory = try result.get()
                let scoped = directory.startAccessingSecurityScopedResource()
                defer { if scoped { directory.stopAccessingSecurityScopedResource() } }
                saved = nil
                saved = try exporting?.save(in: directory)
            } catch {
                if (error as NSError).code != NSUserCancelledError {
                    saveError = error.localizedDescription
                }
            }
        }
        #if os(macOS)
        .onAppear { instrument.refreshPorts() }
        #endif
        .task(id: instrument.state != .disconnected) {
            while !Task.isCancelled && instrument.state != .disconnected {
                instrument.update()
                do { try await Task.sleep(for: .milliseconds(125)) } catch { break }
            }
        }
        .onDisappear { instrument.stop() }
        #if os(iOS)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            instrument.stop()
            let task = UIApplication.shared.beginBackgroundTask(withName: "Stop the Y2", expirationHandler: nil)
            Task {
                await stopAllSessions()
                UIApplication.shared.endBackgroundTask(task)
            }
        }
        #endif
    }
}

@main struct SpectrometerApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Spectrometer", id: "spectrum") {
            SpectrumView().frame(minWidth: 560, minHeight: 360)
        }
        .defaultSize(width: 820, height: 520)
        #else
        WindowGroup { SpectrumView() }
        #endif
    }
}
