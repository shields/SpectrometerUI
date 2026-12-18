// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import Y2
#if os(macOS)
import AppKit
#endif

/// What the menu commands need from the report window, besides its instrument.
struct ReportActions {
    let tab: Binding<ReportTab>
    let spectrumRange: Binding<SpectrumRange>
    let saveCapture: @MainActor () -> Void
    let isChoosingFolder: Bool
    let savedCapture: URL?
}

extension FocusedValues {
    @Entry var instrument: Instrument?
    @Entry var reportActions: ReportActions?
}

struct ReportCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .saveItem) { FileItems() }
        // Selected text and the folder chooser's fields need the standard Copy, so these items follow it.
        CommandGroup(after: .pasteboard) { CopyItems() }
        CommandGroup(before: .toolbar) { ViewItems() }
        CommandMenu("Spectrometer") { SpectrometerItems() }
        #if os(macOS)
        CommandGroup(replacing: .help) {
            Link("Crumpets Help", destination: URL(string: "https://github.com/shields/crumpets#readme")!)
                .keyboardShortcut("?")
        }
        #endif
    }
}

private struct FileItems: View {
    @FocusedValue(\.instrument) private var instrument
    @FocusedValue(\.reportActions) private var actions

    var body: some View {
        Divider()
        Button("Save Capture…") { actions?.saveCapture() }
            .keyboardShortcut("s")
            .disabled(instrument?.reading == nil || actions == nil || actions?.isChoosingFolder == true)
        #if os(macOS)
        Button("Show Capture in Finder") {
            if let saved = actions?.savedCapture { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
        }
        .keyboardShortcut("r", modifiers: [.shift, .command])
        .disabled(actions?.savedCapture == nil)
        #endif
    }
}

private struct CopyItems: View {
    @FocusedValue(\.instrument) private var instrument

    var body: some View {
        Divider()
        Button("Copy Reading") {
            if let reading = instrument?.reading { Clipboard.copy(readingText(reading), tabular: true) }
        }
        .keyboardShortcut("c", modifiers: [.shift, .command])
        .disabled(instrument?.reading == nil)
        Button("Copy Spectrum") {
            if let reading = instrument?.reading { Clipboard.copy(spectrumText(reading), tabular: true) }
        }
        .keyboardShortcut("c", modifiers: [.option, .command])
        .disabled(instrument?.reading == nil)
    }
}

private struct ViewItems: View {
    @FocusedValue(\.instrument) private var instrument
    @FocusedValue(\.reportActions) private var actions

    private var showsSpectra: Bool {
        guard actions?.tab.wrappedValue == .colorRendition, case .available = instrument?.reading?.tm30 else {
            return false
        }
        return true
    }

    var body: some View {
        let tab = actions?.tab ?? .constant(.colorRendition)
        ForEach(Array(ReportTab.allCases.enumerated()), id: \.element) { index, item in
            Toggle(item.title, isOn: Binding(get: { tab.wrappedValue == item }, set: { _ in tab.wrappedValue = item }))
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
        }
        .disabled(instrument?.reading == nil || actions == nil)
        Picker("Spectrum Range", selection: actions?.spectrumRange ?? .constant(.tm30)) {
            ForEach(SpectrumRange.allCases) { Text($0.title).tag($0) }
        }
        .disabled(!showsSpectra)
        Divider()
    }
}

private struct SpectrometerItems: View {
    @FocusedValue(\.instrument) private var instrument

    var body: some View {
        // A shortcut without a modifier, such as Space, could take a key that the folder chooser's text fields need.
        Button(instrument?.canResume == true ? "Resume" : "Pause") {
            guard let instrument else { return }
            if instrument.canResume { instrument.resume() } else { instrument.pause() }
        }
        .keyboardShortcut("r")
        .disabled(instrument.map { !$0.canPauseOrResume } ?? true)
        #if os(macOS)
        Divider()
        Menu("Serial Port") {
            if let instrument {
                ForEach(instrument.ports, id: \.self) { port in
                    Toggle(Instrument.portName(port),
                           isOn: Binding(get: { instrument.port == port }, set: { if $0 { instrument.choose(port) } }))
                }
                .disabled(instrument.state != .disconnected)
            }
            if instrument?.ports.isEmpty != false { Text("No Serial Ports Found") }
        }
        #endif
    }
}
