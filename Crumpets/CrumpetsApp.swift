// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import Y2
#if os(macOS)
import AppKit
#endif

#if os(macOS)
@MainActor private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // The app has one window, so the View menu's tab bar items would do nothing.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await Session.stopAll()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
#endif

@main struct CrumpetsApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        Window("Crumpets", id: "spectrum") {
            ReportView().frame(minWidth: 960, minHeight: 660)
        }
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect.size
            return WindowPlacement(size: CGSize(width: max(960, min(screen.width * 0.9, 1680)),
                                                height: max(660, min(screen.height * 0.9, 1050))))
        }
        .commands { ReportCommands() }
        #else
        WindowGroup {
            NavigationStack {
                ReportView().navigationTitle("Crumpets").toolbarTitleDisplayMode(.inline)
            }
        }
        .commands { ReportCommands() }
        #endif
    }
}
