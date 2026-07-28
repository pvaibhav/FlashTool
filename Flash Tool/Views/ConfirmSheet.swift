//
//  ConfirmSheet.swift
//  Flash Tool
//

import SwiftUI

struct ConfirmSheet: View {
    let disk: FlashDisk
    let image: LoadedImage
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 38))
                .foregroundStyle(.orange)

            Text("Erase \(disk.title)?")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)

            VStack(spacing: 6) {
                Text("Everything on this \(Format.size(disk.size)) device (\(disk.bsdName)) will be permanently erased and replaced with **\(image.fileName)**.")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if !disk.volumeNames.isEmpty {
                    Text("Existing volumes: \(disk.volumeNames.joined(separator: ", "))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.large)
                Button("Erase and Flash", action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.red)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 380)
    }
}
