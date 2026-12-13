import SwiftUI
#if os(macOS)
import AppKit
#endif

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
            ReportView().frame(minWidth: 960, minHeight: 660)
        }
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect.size
            return WindowPlacement(size: CGSize(width: max(960, min(screen.width * 0.9, 1680)),
                                                height: max(660, min(screen.height * 0.9, 1050))))
        }
        #else
        WindowGroup { ReportView() }
        #endif
    }
}
