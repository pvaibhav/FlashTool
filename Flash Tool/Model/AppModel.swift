//
//  AppModel.swift
//  Flash Tool
//

import Foundation
import Observation

struct LoadedImage {
    var url: URL
    var source: ImageSource

    var fileName: String { url.lastPathComponent }
    var entryName: String? { source.entryName }
    var byteSize: UInt64 { source.byteSize }
}

@MainActor
@Observable
final class AppModel {

    enum Phase: Equatable { case setup, working, finished, failed }

    let watcher = DiskWatcher()

    var phase: Phase = .setup
    var image: LoadedImage?
    var selectedDiskID: String?
    var verifyAfterWrite = false
    var isConfirming = false
    var progress = FlashProgress()
    var summary: FlashSummary?
    var errorMessage: String?
    var fileMessage: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?

    var disks: [FlashDisk] { watcher.disks }

    /// A single card needs no picking; with several, the user must choose.
    var selectedDisk: FlashDisk? {
        if let selectedDiskID, let match = disks.first(where: { $0.id == selectedDiskID }) { return match }
        return disks.count == 1 ? disks.first : nil
    }

    var imageFits: Bool {
        guard let image, let disk = selectedDisk else { return true }
        return image.byteSize <= disk.size
    }

    var canFlash: Bool { image != nil && selectedDisk != nil && imageFits }

    /// Why the Flash button is disabled, in one line.
    var blockingMessage: String? {
        if image == nil { return nil }
        if disks.isEmpty { return "No SD card or removable drive is connected." }
        if selectedDisk == nil { return "Choose which card to write to." }
        if !imageFits, let image, let disk = selectedDisk {
            return "The image (\(Format.size(image.byteSize))) is larger than \(disk.title) (\(Format.size(disk.size)))."
        }
        return nil
    }

    // MARK: - Choosing a file

    func load(url: URL) {
        fileMessage = nil
        do {
            let source = try ImageLoader.load(url)
            image = LoadedImage(url: url, source: source)
        } catch {
            image = nil
            fileMessage = describe(error)
        }
    }

    func clearImage() {
        image = nil
        fileMessage = nil
    }

    // MARK: - Flashing

    func requestFlash() {
        guard canFlash else { return }
        isConfirming = true
    }

    func confirmFlash() {
        isConfirming = false
        guard let image, let disk = selectedDisk else { return }
        guard watcher.isStillEligible(disk) else {
            errorMessage = describe(FlashError.diskNotEligible)
            phase = .failed
            return
        }
        summary = nil
        errorMessage = nil
        progress = FlashProgress(stage: .preparing, totalBytes: image.byteSize)
        phase = .working
        task = Task { [weak self] in await self?.perform(image: image, disk: disk) }
    }

    func cancel() {
        task?.cancel()
    }

    func startOver() {
        summary = nil
        errorMessage = nil
        progress = FlashProgress()
        phase = .setup
    }

    private func perform(image: LoadedImage, disk: FlashDisk) async {
        beginBusy()
        defer { endBusy() }

        do {
            try await watcher.unmount(disk)

            let flasher = Flasher(
                source: image.source,
                disk: disk,
                verify: verifyAfterWrite
            ) { [weak self] progress in
                guard let self else { return }
                Task { @MainActor in self.progress = progress }
            }

            let work = Task.detached(priority: .userInitiated) { try flasher.run() }
            let summary = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }

            progress = FlashProgress(
                stage: .ejecting,
                bytesDone: summary.bytesWritten,
                totalBytes: summary.bytesWritten
            )
            // macOS may have re-mounted the freshly written partitions already.
            try? await watcher.unmount(disk)
            try await watcher.eject(disk)

            self.summary = summary
            phase = .finished
        } catch {
            errorMessage = describe(error)
            phase = .failed
        }
    }

    /// Keeps the Mac awake and warns before quitting, for as long as a card is
    /// being written.
    private func beginBusy() {
        AppDelegate.isFlashing = true
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled, .automaticTerminationDisabled],
            reason: "Writing a disk image to a card"
        )
    }

    private func endBusy() {
        AppDelegate.isFlashing = false
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func describe(_ error: Error) -> String {
        if error is CancellationError { return FlashError.cancelled.errorDescription ?? "Cancelled." }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
