//
//  ContentView.swift
//  Flash Tool
//
//  Created by Prashant Vaibhav on 28.07.26.
//

import SwiftUI

struct ContentView: View {
    @State private var model = AppModel()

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
        .frame(width: 440, height: 520)
        .animation(.snappy, value: model.phase)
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
    }
}

#Preview {
    ContentView()
}
