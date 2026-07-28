//
//  FlashDisk.swift
//  Flash Tool
//

import Foundation
import DiskArbitration

/// A whole disk that could be a flashing target, described entirely by what
/// DiskArbitration told us about it.
nonisolated struct FlashDisk: Identifiable, Hashable, Sendable {
    var bsdName: String            // "disk4"
    var mediaName: String          // "SDXC Card"
    var vendor: String?            // "SanDisk"
    var model: String?             // "SD Card Reader"
    var size: UInt64
    var blockSize: UInt32
    var busProtocol: String?       // "USB", "Secure Digital"
    var isWhole: Bool
    var isWritable: Bool
    var isRemovable: Bool
    var isInternal: Bool
    var isEjectable: Bool
    var isVirtual: Bool
    var volumeNames: [String] = []

    var id: String { bsdName }
    var devicePath: String { "/dev/\(bsdName)" }
    var rawDevicePath: String { "/dev/r\(bsdName)" }

    /// The best human-readable name we can assemble for the card.
    var title: String {
        let vendor = (vendor ?? "").trimmingCharacters(in: .whitespaces)
        let model = (model ?? "").trimmingCharacters(in: .whitespaces)
        if !model.isEmpty {
            if vendor.isEmpty || model.localizedCaseInsensitiveContains(vendor) { return model }
            return "\(vendor) \(model)"
        }
        let media = mediaName.trimmingCharacters(in: .whitespaces)
        if !media.isEmpty { return media }
        return bsdName
    }

    /// "31.91 GB · USB · disk4"
    var subtitle: String {
        var parts = [Format.size(size)]
        if let bus = busProtocol, !bus.isEmpty { parts.append(bus) }
        parts.append(bsdName)
        return parts.joined(separator: " · ")
    }

    /// Everything VoiceOver should hear about this device, in one phrase.
    var accessibilityDescription: String {
        var text = "\(title), \(Format.size(size)), \(busProtocol ?? "disk"), \(bsdName)"
        if !volumeNames.isEmpty {
            text += ", containing \(volumeNames.joined(separator: ", "))"
        }
        return text
    }

    var icon: String {
        (busProtocol == "Secure Digital" || mediaName.localizedCaseInsensitiveContains("SD"))
            ? "sdcard"
            : "externaldrive"
    }

    /// The one rule that decides whether a disk may be offered as a target.
    ///
    /// - It must be a whole, writable, real disk. Mounted disk images and the
    ///   synthesised disks APFS creates for its containers are whole disks too,
    ///   so they are excluded explicitly — writing to one would be nonsense.
    /// - It must be removable media, or external.  The first branch covers card
    ///   slots and readers, which report themselves as *internal* even when
    ///   they hang off USB; the second covers USB sticks and drives, whose
    ///   media is reported as fixed and not ejectable. Internal fixed drives
    ///   satisfy neither.
    /// - It must not be backing the running system.
    func isEligibleTarget(bootDisks: Set<String>) -> Bool {
        guard isWhole, isWritable, !isVirtual, size > 0 else { return false }
        guard !bootDisks.contains(bsdName) else { return false }
        return isRemovable || !isInternal
    }
}

nonisolated extension FlashDisk {
    /// Builds a disk from a DiskArbitration description dictionary.
    init(bsdName: String, description: [String: Any]) {
        func string(_ key: CFString) -> String? {
            (description[key as String] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func bool(_ key: CFString) -> Bool {
            (description[key as String] as? NSNumber)?.boolValue ?? false
        }

        let model = string(kDADiskDescriptionDeviceModelKey)
        let busProtocol = string(kDADiskDescriptionDeviceProtocolKey)
        let mediaName = string(kDADiskDescriptionMediaNameKey) ?? ""
        let mediaPath = string(kDADiskDescriptionMediaPathKey) ?? ""

        self.bsdName = bsdName
        self.mediaName = mediaName
        self.vendor = string(kDADiskDescriptionDeviceVendorKey)
        self.model = model
        self.size = (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.uint64Value ?? 0
        self.blockSize = (description[kDADiskDescriptionMediaBlockSizeKey as String] as? NSNumber)?.uint32Value ?? 512
        self.busProtocol = busProtocol
        self.isWhole = bool(kDADiskDescriptionMediaWholeKey)
        self.isWritable = bool(kDADiskDescriptionMediaWritableKey)
        self.isRemovable = bool(kDADiskDescriptionMediaRemovableKey)
        self.isInternal = bool(kDADiskDescriptionDeviceInternalKey)
        self.isEjectable = bool(kDADiskDescriptionMediaEjectableKey)
        // Mounted disk images, plus the whole disks APFS and RAID synthesise on
        // top of the real hardware — they must never be written to directly.
        self.isVirtual = busProtocol == "Virtual Interface"
            || model == "Disk Image"
            || mediaName == "AppleAPFSMedia"
            || mediaName.hasPrefix("AppleRAID")
            || mediaPath.contains("AppleAPFSContainerScheme")
            || mediaPath.contains("AppleRAID")
    }

    /// "disk4s1" and "disk4s1s2" both belong to "disk4".
    static func wholeDiskName(of bsdName: String) -> String {
        guard let range = bsdName.range(of: #"^disk\d+"#, options: .regularExpression) else { return bsdName }
        return String(bsdName[range])
    }
}
