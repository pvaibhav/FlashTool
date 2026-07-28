//
//  Flash_ToolApp.swift
//  Flash Tool
//
//  Created by Prashant Vaibhav on 28.07.26.
//

import SwiftUI
import AppKit

@main
struct Flash_ToolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}

/// Guards against quitting — or closing the window — in the middle of a write,
/// which would leave the card unusable without warning.
final class AppDelegate: NSObject, NSApplicationDelegate {

    /// Set by the model while a card is being written.
    static var isFlashing = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard AppDelegate.isFlashing else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Stop writing to the card?"
        alert.informativeText = """
        The card is only partly written. It won’t work until it has been flashed again.
        """
        alert.addButton(withTitle: "Keep Writing")
        alert.addButton(withTitle: "Stop and Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
