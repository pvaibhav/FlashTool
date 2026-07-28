//
//  Flash_ToolApp.swift
//  Flash Tool
//
//  Created by Prashant Vaibhav on 28.07.26.
//

import SwiftUI

@main
struct Flash_ToolApp: App {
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
