//
//  ContentView.swift
//  Flash Tool
//
//  Created by Prashant Vaibhav on 28.07.26.
//

import SwiftUI

struct ContentView: View {
    @State private var model = AppModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch model.phase {
            case .setup:
                SetupView(model: model)
            case .working:
                ActivityView(model: model)
            case .finished, .failed:
                ResultView(model: model)
            }
        }
        // A minimum rather than a fixed height, so the window grows instead of
        // clipping when the user turns up the system text size.
        .frame(width: 440)
        .frame(minHeight: 520)
        .animation(reduceMotion ? nil : .snappy, value: model.phase)
        .sheet(isPresented: $model.isConfirming) {
            if let disk = model.selectedDisk, let image = model.image {
                ConfirmSheet(
                    disk: disk,
                    image: image,
                    onConfirm: { model.confirmFlash() },
                    onCancel: { model.isConfirming = false }
                )
            }
        }
        .onAppear {
            #if DEBUG
            model.applyLaunchArguments()
            #endif
        }
        .onChange(of: model.phase) { _, phase in
            switch phase {
            case .finished:
                AccessibilityNotification.Announcement(model.summary.map {
                    "\($0.diskTitle) was flashed and ejected. You can remove it now."
                } ?? "Finished").post()
            case .failed:
                AccessibilityNotification.Announcement(
                    model.errorMessage ?? "Flashing could not be finished."
                ).post()
            case .working:
                AccessibilityNotification.Announcement("Writing started").post()
            case .setup:
                break
            }
        }
    }
}

#Preview {
    ContentView()
}
