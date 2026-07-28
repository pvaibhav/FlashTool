//
//  SetupView.swift
//  Flash Tool
//

import SwiftUI
import UniformTypeIdentifiers

struct SetupView: View {
    @Bindable var model: AppModel
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isTargeted = false
    @State private var isChoosingFile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            imageSection
            destinationSection
            Toggle("Verify after writing", isOn: $model.verifyAfterWrite)
                .help("Reads the card back and compares it with the image. Takes about twice as long.")
                .accessibilityHint("Checks the card by reading it back after writing")
            Spacer(minLength: 0)
            footer
        }
        .padding(20)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.load(url: url)
            return true
        } isTargeted: { isTargeted = $0 }
        .fileImporter(
            isPresented: $isChoosingFile,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first { model.load(url: url) }
        }
    }

    // MARK: - Image

    @ViewBuilder
    private var imageSection: some View {
        if let image = model.image {
            HStack(spacing: 12) {
                Image(systemName: "doc.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(image.fileName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle(for: image))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Selected image: \(image.fileName), \(subtitle(for: image))")
                Spacer(minLength: 0)
                Button {
                    model.clearImage()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Choose a different image")
                .accessibilityLabel("Remove selected image")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                // Filled panels are subtle by design; give them an edge when
                // the user has asked for more contrast.
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(.separator, lineWidth: contrast == .increased ? 1 : 0)
            )
        } else {
            VStack(spacing: 10) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Drop a disk image here")
                    .font(.headline)
                Text("An .img file, or a .zip containing one")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Choose File…") { isChoosingFile = true }
                    .padding(.top, 2)
                    .accessibilityHint("Opens a file chooser")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 26)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(
                        isTargeted
                            ? AnyShapeStyle(Color.accentColor)
                            : AnyShapeStyle(contrast == .increased ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tertiary)),
                        style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.5, dash: [6, 4])
                    )
            )
            .animation(.easeOut(duration: 0.15), value: isTargeted)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Disk image")
            .accessibilityHint("Drop an .img file, or a .zip containing one, here")
        }

        if let message = model.fileMessage {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(message)
        }
    }

    private func subtitle(for image: LoadedImage) -> String {
        var text = Format.size(image.byteSize)
        if let entry = image.entryName {
            text += " · \((entry as NSString).lastPathComponent)"
        }
        return text
    }

    // MARK: - Destination

    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Write to")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            if model.disks.isEmpty {
                Label("Insert an SD card to continue.", systemImage: "sdcard")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            } else if model.disks.count > 2 {
                // Only scroll once the list would push the button off-window.
                ScrollView {
                    diskList.padding(.vertical, 1)
                }
                .frame(height: 220)
            } else {
                diskList
            }
        }
    }

    private var diskList: some View {
        VStack(spacing: 8) {
            ForEach(model.disks) { disk in
                Button {
                    model.selectedDiskID = disk.id
                } label: {
                    DiskRow(
                        disk: disk,
                        isSelected: model.selectedDisk?.id == disk.id,
                        showsChoice: model.disks.count > 1
                    )
                }
                .buttonStyle(.plain)
                .help(disk.volumeNames.isEmpty
                      ? "\(disk.title) — \(disk.subtitle)"
                      : "\(disk.title) — \(disk.subtitle), containing \(disk.volumeNames.joined(separator: ", "))")
                .accessibilityLabel(disk.accessibilityDescription)
                .accessibilityHint("Writes the image to this device")
                .accessibilityAddTraits(model.selectedDisk?.id == disk.id ? .isSelected : [])
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(spacing: 10) {
            if let message = model.blockingMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                model.requestFlash()
            } label: {
                Text("Flash…")
                    .frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!model.canFlash)
            .accessibilityHint("Asks you to confirm before erasing the card")
        }
        .frame(maxWidth: .infinity)
    }
}

struct DiskRow: View {
    let disk: FlashDisk
    let isSelected: Bool
    let showsChoice: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: disk.icon)
                .font(.system(size: 24))
                .foregroundStyle(.tint)
                .frame(width: 30)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(disk.title)
                    .font(.headline)
                    .lineLimit(1)
                Text(disk.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !disk.volumeNames.isEmpty {
                    Text("Contains \(disk.volumeNames.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if showsChoice {
                // A shape as well as a colour, so selection is visible without
                // relying on colour perception.
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isSelected && showsChoice ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator),
                    lineWidth: isSelected && showsChoice ? 2 : (contrast == .increased ? 1 : 0)
                )
        )
    }
}
