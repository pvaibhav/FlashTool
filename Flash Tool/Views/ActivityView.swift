//
//  ActivityView.swift
//  Flash Tool
//

import SwiftUI

/// Shown while the card is being written and verified.
struct ActivityView: View {
    @Bindable var model: AppModel

    private var progress: FlashProgress { model.progress }

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)

            Image(systemName: progress.stage == .verifying ? "checklist" : "sdcard")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)

            Text(progress.stage.label)
                .font(.title3.weight(.semibold))

            if progress.isDeterminate {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }

            VStack(spacing: 4) {
                Text(statusLine)
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let disk = model.selectedDisk {
                    Text(disk.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Label("Keep the card connected until this finishes.", systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Button("Cancel") { model.cancel() }
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusLine: String {
        guard progress.isDeterminate, progress.totalBytes > 0 else { return "Just a moment…" }
        var parts = ["\(Format.size(progress.bytesDone)) of \(Format.size(progress.totalBytes))"]
        if progress.bytesPerSecond >= 1 {
            parts.append(Format.speed(progress.bytesPerSecond))
            parts.append(Format.remaining(progress.secondsRemaining))
        }
        return parts.joined(separator: " · ")
    }
}

/// Shown once the card has been flashed, or something went wrong.
struct ResultView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)

            Image(systemName: succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .font(.system(size: 46))
                .foregroundStyle(succeeded ? Color.green : Color.red)

            Text(succeeded ? "Done" : "Couldn’t finish")
                .font(.title2.weight(.semibold))

            Text(message)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)

            if let summary = model.summary {
                Text(details(for: summary))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button(succeeded ? "Flash Another" : "Try Again") { model.startOver() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var succeeded: Bool { model.phase == .finished }

    private var message: String {
        if let summary = model.summary, succeeded {
            return "\(summary.diskTitle) was flashed\(summary.verified ? ", verified" : "") and ejected. You can remove it now."
        }
        return model.errorMessage ?? "Something went wrong."
    }

    private func details(for summary: FlashSummary) -> String {
        "\(Format.size(summary.bytesWritten)) in \(Format.duration(summary.elapsed)) · \(Format.speed(summary.averageBytesPerSecond)) average"
    }
}
