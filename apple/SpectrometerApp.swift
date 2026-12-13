import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor func stopAllSessions() async {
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

@main struct SpectrometerApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Spectrometer", id: "spectrum") {
            ReportView().frame(minWidth: 760, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 800)
        #else
        WindowGroup { ReportView() }
        #endif
    }
}
