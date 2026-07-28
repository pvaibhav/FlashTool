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
                .accessibilityHidden(true)

            Text("Erase \(disk.title)?")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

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
                // Destructive role rather than a red tint, so the system styles
                // it the way every other erase button on the Mac is styled.
                Button("Erase and Flash", role: .destructive, action: onConfirm)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityHint("Erases \(disk.title) and writes \(image.fileName) to it")
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 380)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Confirm erasing \(disk.accessibilityDescription)")
    }
}
