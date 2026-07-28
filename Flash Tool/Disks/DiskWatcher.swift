//
//  DiskWatcher.swift
//  Flash Tool
//

import Foundation
import DiskArbitration
import Observation

/// Keeps a live list of disks that may be flashed, and performs the unmount /
/// eject operations around a write.
///
/// The DiskArbitration session runs on the main queue, so everything here stays
/// on the main actor and needs no locking.
@MainActor
@Observable
final class DiskWatcher {

    private(set) var disks: [FlashDisk] = []

    @ObservationIgnored private var session: DASession?
    @ObservationIgnored private var descriptions: [String: [String: Any]] = [:]
    @ObservationIgnored private var bootDisks: Set<String> = []
    @ObservationIgnored private var rebuildScheduled = false

    init() {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return }
        self.session = session

        let context = Unmanaged.passUnretained(self).toOpaque()

        DARegisterDiskAppearedCallback(session, nil, { disk, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().refresh(disk)
            }
        }, context)

        DARegisterDiskDisappearedCallback(session, nil, { disk, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().forget(disk)
            }
        }, context)

        DARegisterDiskDescriptionChangedCallback(session, nil, nil, { disk, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<DiskWatcher>.fromOpaque(context).takeUnretainedValue().refresh(disk)
            }
        }, context)

        DASessionSetDispatchQueue(session, DispatchQueue.main)

        Task { [weak self] in
            let boot = await Task.detached { BootDisks.current() }.value
            self?.bootDisks = boot
            self?.rebuild()
        }
    }

    // MARK: - Inventory

    private func refresh(_ disk: DADisk) {
        guard let name = DADiskGetBSDName(disk).map({ String(cString: $0) }) else { return }
        descriptions[name] = DADiskCopyDescription(disk) as? [String: Any]
        scheduleRebuild()
    }

    private func forget(_ disk: DADisk) {
        guard let name = DADiskGetBSDName(disk).map({ String(cString: $0) }) else { return }
        descriptions.removeValue(forKey: name)
        scheduleRebuild()
    }

    /// Disks arrive in bursts (a card plus all of its partitions), so coalesce.
    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            self.rebuildScheduled = false
            self.rebuild()
        }
    }

    private func rebuild() {
        var wholeDisks: [String: FlashDisk] = [:]
        var volumeNames: [String: [String]] = [:]

        for (name, description) in descriptions {
            let disk = FlashDisk(bsdName: name, description: description)
            if disk.isWhole {
                wholeDisks[name] = disk
            }
            if let volume = description[kDADiskDescriptionVolumeNameKey as String] as? String,
               !volume.isEmpty {
                volumeNames[FlashDisk.wholeDiskName(of: name), default: []].append(volume)
            }
        }

        disks = wholeDisks.values
            .filter { $0.isEligibleTarget(bootDisks: bootDisks) }
            .map { disk in
                var disk = disk
                disk.volumeNames = (volumeNames[disk.bsdName] ?? []).sorted()
                return disk
            }
            .sorted { $0.bsdName.compare($1.bsdName, options: .numeric) == .orderedAscending }
    }

    /// Re-checks a disk right before it is written to.
    func isStillEligible(_ disk: FlashDisk) -> Bool {
        guard let description = descriptions[disk.bsdName] else { return false }
        let current = FlashDisk(bsdName: disk.bsdName, description: description)
        return current.isEligibleTarget(bootDisks: bootDisks) && current.size == disk.size
    }

    // MARK: - Operations

    func unmount(_ disk: FlashDisk) async throws {
        do {
            try await perform(disk) { daDisk, context, callback in
                let options = DADiskUnmountOptions(kDADiskUnmountOptionWhole)
                    | DADiskUnmountOptions(kDADiskUnmountOptionForce)
                DADiskUnmount(daDisk, options, callback, context)
            }
        } catch {
            // diskutil copes with a few cases DiskArbitration refuses (busy APFS
            // containers, nothing mounted at all), so give it the last word.
            let result = Shell.run("/usr/sbin/diskutil", ["unmountDisk", "force", disk.devicePath])
            guard result.status == 0 else {
                throw FlashError.unmountFailed((error as? FlashError)?.failureText ?? result.output)
            }
        }
    }

    func eject(_ disk: FlashDisk) async throws {
        do {
            try await perform(disk) { daDisk, context, callback in
                DADiskEject(daDisk, DADiskEjectOptions(kDADiskEjectOptionDefault), callback, context)
            }
        } catch {
            let result = Shell.run("/usr/sbin/diskutil", ["eject", disk.devicePath])
            guard result.status == 0 else {
                throw FlashError.ejectFailed((error as? FlashError)?.failureText ?? result.output)
            }
        }
    }

    private func perform(
        _ disk: FlashDisk,
        _ body: (DADisk, UnsafeMutableRawPointer, @escaping DADiskUnmountCallback) -> Void
    ) async throws {
        guard let session,
              let daDisk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, disk.bsdName)
        else { throw FlashError.diskGone }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = Unmanaged.passRetained(ContinuationBox(continuation)).toOpaque()
            body(daDisk, box) { _, dissenter, context in
                guard let context else { return }
                let box = Unmanaged<ContinuationBox>.fromOpaque(context).takeRetainedValue()
                if let dissenter {
                    let status = DADissenterGetStatus(dissenter)
                    let text = DADissenterGetStatusString(dissenter) as String?
                    box.continuation.resume(
                        throwing: FlashError.unmountFailed(text ?? String(format: "error 0x%08X", status))
                    )
                } else {
                    box.continuation.resume()
                }
            }
        }
    }
}

private final class ContinuationBox {
    let continuation: CheckedContinuation<Void, Error>
    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
}

private extension FlashError {
    var failureText: String {
        switch self {
        case .unmountFailed(let text), .ejectFailed(let text): return text
        default: return errorDescription ?? "unknown error"
        }
    }
}

/// Whole disks that back the running system and must never be offered.
nonisolated enum BootDisks {
    static func current() -> Set<String> {
        var names: Set<String> = []

        // The volume mounted at "/" — for APFS this is a synthesised disk, so
        // the physical stores below are what actually matter.
        var stat = statfs()
        if statfs("/", &stat) == 0 {
            let device = withUnsafeBytes(of: stat.f_mntfromname) { raw -> String in
                String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            if device.hasPrefix("/dev/") {
                names.insert(FlashDisk.wholeDiskName(of: String(device.dropFirst(5))))
            }
        }

        let result = Shell.run("/usr/sbin/diskutil", ["info", "-plist", "/"])
        if result.status == 0,
           let info = try? PropertyListSerialization.propertyList(from: result.data, format: nil) as? [String: Any] {
            if let parent = info["ParentWholeDisk"] as? String {
                names.insert(FlashDisk.wholeDiskName(of: parent))
            }
            if let stores = info["APFSPhysicalStores"] as? [[String: Any]] {
                for store in stores {
                    if let identifier = store["APFSPhysicalStore"] as? String {
                        names.insert(FlashDisk.wholeDiskName(of: identifier))
                    }
                    if let identifier = store["DeviceIdentifier"] as? String {
                        names.insert(FlashDisk.wholeDiskName(of: identifier))
                    }
                }
            }
        }

        return names
    }
}

nonisolated enum Shell {
    struct Result {
        var status: Int32
        var data: Data
        var output: String { String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    }

    @discardableResult
    static func run(_ path: String, _ arguments: [String]) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return Result(status: -1, data: Data())
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, data: data)
    }
}
