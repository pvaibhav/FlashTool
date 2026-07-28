//
//  FlasherTests.swift
//  Flash ToolTests
//
//  Drives the real write/verify engine against a file-backed device attached
//  with hdiutil, so nothing but a temporary image is ever written to.
//

import Testing
import Foundation
@testable import Flash_Tool

private final class FakeCard {
    let backingFile: URL
    let bsdName: String
    let size: UInt64

    init(megabytes: Int) throws {
        size = UInt64(megabytes) << 20
        backingFile = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("flashtool-card-\(UUID().uuidString).img")
        FileManager.default.createFile(atPath: backingFile.path, contents: nil)
        let handle = try FileHandle(forWritingTo: backingFile)
        try handle.truncate(atOffset: size)
        try handle.close()

        let attach = Shell.run("/usr/bin/hdiutil", [
            "attach", "-nomount", "-imagekey", "diskimage-class=CRawDiskImage", backingFile.path,
        ])
        guard attach.status == 0,
              let device = attach.output.split(separator: "\n").first?
                  .split(separator: " ").first.map(String.init),
              device.hasPrefix("/dev/disk")
        else {
            throw FlashError.deviceOpenFailed("hdiutil: \(attach.output)")
        }
        bsdName = String(device.dropFirst("/dev/".count))
    }

    var disk: FlashDisk {
        FlashDisk(
            bsdName: bsdName, mediaName: "Test Card", vendor: nil, model: nil,
            size: size, blockSize: 512, busProtocol: "USB",
            isWhole: true, isWritable: true, isRemovable: true,
            isInternal: false, isEjectable: true, isVirtual: false
        )
    }

    /// Reads the written bytes back through the backing file, not the device.
    func contents(prefix count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: backingFile)
        defer { try? handle.close() }
        return try handle.read(upToCount: count) ?? Data()
    }

    deinit {
        Shell.run("/usr/bin/hdiutil", ["detach", "/dev/" + bsdName, "-force"])
        try? FileManager.default.removeItem(at: backingFile)
    }
}

/// Opens the attached device directly: hdiutil hands ownership to us, so the
/// authorised path isn't needed to exercise the write engine.
private let plainOpen: @Sendable (FlashDisk) throws -> Int32 = { disk in
    let descriptor = disk.rawDevicePath.withCString { open($0, O_RDWR) }
    guard descriptor >= 0 else { throw FlashError.deviceOpenFailed(String(cString: strerror(errno))) }
    return descriptor
}

@Suite(.serialized) struct FlasherTests {

    private func makeImage(bytes: Int) throws -> (URL, Data) {
        var data = Data(capacity: bytes)
        var value: UInt8 = 0
        while data.count < bytes {
            data.append(value)
            value = value &+ 31
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("flashtool-image-\(UUID().uuidString).img")
        try data.write(to: url)
        return (url, data)
    }

    @Test func writesImageToDeviceAndVerifiesIt() throws {
        let card = try FakeCard(megabytes: 96)
        // Deliberately not a multiple of the 8 MiB chunk or the sector size, so
        // the tail padding path runs.
        let (url, expected) = try makeImage(bytes: (20 << 20) + 1234)
        defer { try? FileManager.default.removeItem(at: url) }

        var stages: [FlashProgress.Stage] = []
        var lastFraction = 0.0
        let flasher = Flasher(
            source: try RawImageSource(url: url),
            disk: card.disk,
            verify: true,
            onProgress: { progress in
                if stages.last != progress.stage { stages.append(progress.stage) }
                lastFraction = progress.fraction
            },
            openDevice: plainOpen
        )

        let summary = try flasher.run()

        #expect(summary.bytesWritten == UInt64(expected.count))
        #expect(summary.verified)
        #expect(summary.averageBytesPerSecond > 0)
        #expect(lastFraction == 1.0)
        #expect(stages.contains(.writing))
        #expect(stages.contains(.verifying))
        #expect(try card.contents(prefix: expected.count) == expected)
    }

    @Test func writesAnImageStreamedOutOfAZip() throws {
        let card = try FakeCard(megabytes: 64)
        let (url, expected) = try makeImage(bytes: 5 << 20)
        defer { try? FileManager.default.removeItem(at: url) }

        let directory = url.deletingLastPathComponent()
        let archive = directory.appendingPathComponent("flashtool-\(UUID().uuidString).zip")
        let zip = Shell.run("/usr/bin/zip", ["-qj", archive.path, url.path])
        #expect(zip.status == 0)
        defer { try? FileManager.default.removeItem(at: archive) }

        let flasher = Flasher(
            source: try ZipImageSource(url: archive),
            disk: card.disk,
            verify: true,
            onProgress: { _ in },
            openDevice: plainOpen
        )
        let summary = try flasher.run()

        #expect(summary.bytesWritten == UInt64(expected.count))
        #expect(try card.contents(prefix: expected.count) == expected)
    }

    @Test func refusesAnImageLargerThanTheCard() throws {
        let card = try FakeCard(megabytes: 8)
        let (url, _) = try makeImage(bytes: 12 << 20)
        defer { try? FileManager.default.removeItem(at: url) }

        let flasher = Flasher(
            source: try RawImageSource(url: url),
            disk: card.disk,
            verify: false,
            onProgress: { _ in },
            openDevice: plainOpen
        )
        #expect(throws: FlashError.self) { try flasher.run() }
    }

    @Test func verificationCatchesACardThatDoesNotReadBack() throws {
        let card = try FakeCard(megabytes: 32)
        let (url, _) = try makeImage(bytes: 4 << 20)
        defer { try? FileManager.default.removeItem(at: url) }

        // Corrupt the first sector at the exact moment the read-back starts,
        // which is what a failing or counterfeit card looks like.
        let devicePath = card.disk.rawDevicePath
        let flasher = Flasher(
            source: try RawImageSource(url: url),
            disk: card.disk,
            verify: true,
            onProgress: { progress in
                guard progress.stage == .verifying, progress.bytesDone == 0 else { return }
                let descriptor = devicePath.withCString { open($0, O_RDWR) }
                guard descriptor >= 0 else { return }
                let junk = [UInt8](repeating: 0xFF, count: 512)
                _ = junk.withUnsafeBytes { pwrite(descriptor, $0.baseAddress, 512, 0) }
                close(descriptor)
            },
            openDevice: plainOpen
        )

        #expect(throws: FlashError.verificationFailed) { try flasher.run() }
    }
}
