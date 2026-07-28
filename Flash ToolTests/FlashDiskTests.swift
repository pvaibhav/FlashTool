//
//  FlashDiskTests.swift
//  Flash ToolTests
//

import Testing
import Foundation
@testable import Flash_Tool

private func disk(
    _ bsdName: String,
    whole: Bool = true,
    writable: Bool = true,
    removable: Bool = false,
    internalDevice: Bool = false,
    ejectable: Bool = true,
    virtual: Bool = false,
    size: UInt64 = 32 << 30
) -> FlashDisk {
    FlashDisk(
        bsdName: bsdName, mediaName: "Media", vendor: nil, model: nil,
        size: size, blockSize: 512, busProtocol: "USB",
        isWhole: whole, isWritable: writable, isRemovable: removable,
        isInternal: internalDevice, isEjectable: ejectable, isVirtual: virtual
    )
}

@Suite struct FlashDiskEligibilityTests {

    @Test func acceptsUsbStickReportingFixedNonEjectableMedia() {
        // What DiskArbitration actually says about USB sticks and drives:
        // external, but neither "removable" nor "ejectable".
        #expect(disk("disk4", removable: false, ejectable: false).isEligibleTarget(bootDisks: ["disk0"]))
    }

    @Test func acceptsBuiltInSDSlotWhichReportsAsInternal() {
        // The MacBook card slot is internal, but its media is removable.
        #expect(disk("disk6", removable: true, internalDevice: true).isEligibleTarget(bootDisks: ["disk0"]))
    }

    @Test func rejectsInternalFixedDrive() {
        #expect(!disk("disk0", internalDevice: true, ejectable: false).isEligibleTarget(bootDisks: []))
    }

    @Test func rejectsBootDisk() {
        #expect(!disk("disk2").isEligibleTarget(bootDisks: ["disk2"]))
    }

    @Test func rejectsMountedDiskImage() {
        #expect(!disk("disk9", virtual: true).isEligibleTarget(bootDisks: []))
    }

    @Test func rejectsSynthesisedAPFSContainerDisk() {
        // An APFS container is a whole, writable, external disk of its own —
        // this is what an external SSD's container looks like to us.
        let container = FlashDisk(bsdName: "disk3", description: [
            "DAMediaWhole": NSNumber(value: true),
            "DAMediaWritable": NSNumber(value: true),
            "DAMediaSize": NSNumber(value: 2_000_189_177_856),
            "DADeviceInternal": NSNumber(value: false),
            "DADeviceProtocol": "USB",
            "DADeviceModel": "Extreme Pro DDE1",
            "DAMediaName": "AppleAPFSMedia",
            "DAMediaPath": "IOService:/…/IOGUIDPartitionScheme/Untitled 2@2/AppleAPFSContainerScheme/AppleAPFSMedia",
        ])
        #expect(container.isVirtual)
        #expect(!container.isEligibleTarget(bootDisks: ["disk0", "disk1"]))
    }

    @Test func rejectsPartitionsReadOnlyAndEmptyMedia() {
        #expect(!disk("disk4s1", whole: false).isEligibleTarget(bootDisks: []))
        #expect(!disk("disk4", writable: false).isEligibleTarget(bootDisks: []))
        #expect(!disk("disk4", size: 0).isEligibleTarget(bootDisks: []))
    }

    @Test func mapsPartitionsToTheirWholeDisk() {
        #expect(FlashDisk.wholeDiskName(of: "disk4s1") == "disk4")
        #expect(FlashDisk.wholeDiskName(of: "disk12s1s2") == "disk12")
        #expect(FlashDisk.wholeDiskName(of: "disk3") == "disk3")
    }

    @Test func buildsFromDiskArbitrationDescription() {
        let description: [String: Any] = [
            "DAMediaBSDName": "disk4",
            "DAMediaName": "Storage Media",
            "DADeviceVendor": "Generic",
            "DADeviceModel": "SD Reader",
            "DAMediaSize": NSNumber(value: 31_914_983_424),
            "DAMediaBlockSize": NSNumber(value: 512),
            "DADeviceProtocol": "USB",
            "DAMediaWhole": NSNumber(value: true),
            "DAMediaWritable": NSNumber(value: true),
            "DAMediaRemovable": NSNumber(value: true),
            "DADeviceInternal": NSNumber(value: false),
            "DAMediaEjectable": NSNumber(value: true),
        ]
        let parsed = FlashDisk(bsdName: "disk4", description: description)
        #expect(parsed.title == "Generic SD Reader")
        #expect(parsed.isEligibleTarget(bootDisks: ["disk0"]))
        #expect(parsed.subtitle.contains("disk4"))
        #expect(!parsed.isVirtual)
    }

    @Test func recognisesDiskImagesFromTheirDescription() {
        let parsed = FlashDisk(bsdName: "disk8", description: [
            "DAMediaWhole": NSNumber(value: true),
            "DAMediaWritable": NSNumber(value: true),
            "DAMediaEjectable": NSNumber(value: true),
            "DAMediaSize": NSNumber(value: 1 << 30),
            "DADeviceModel": "Disk Image",
            "DADeviceProtocol": "Virtual Interface",
        ])
        #expect(parsed.isVirtual)
        #expect(!parsed.isEligibleTarget(bootDisks: []))
    }
}

@Suite struct FormattingTests {

    @Test func describesRemainingTime() {
        #expect(Format.remaining(20) == "less than a minute left")
        #expect(Format.remaining(150) == "about 3 min left")
        #expect(Format.remaining(3600) == "about 1 hr left")
        #expect(Format.remaining(4320) == "about 1 hr 12 min left")
        #expect(Format.remaining(nil) == "estimating time…")
    }

    @Test func describesDurationsAndSpeed() {
        #expect(Format.duration(48) == "48s")
        #expect(Format.duration(187) == "3m 07s")
        #expect(Format.speed(0) == "—")
        #expect(Format.speed(24_600_000).hasSuffix("/s"))
    }

    @Test func meterSmoothsSpeedAndEstimates() {
        var meter = RateMeter()
        Thread.sleep(forTimeInterval: 0.15)
        let speed = meter.update(totalBytes: 10 << 20)
        #expect(speed > 0)
        #expect(meter.secondsRemaining(done: 10 << 20, total: 20 << 20) != nil)
        #expect(meter.secondsRemaining(done: 20 << 20, total: 20 << 20) == nil)
    }
}
