//
//  ZipImageSourceTests.swift
//  Flash ToolTests
//

import Testing
import Foundation
@testable import Flash_Tool

private enum Fixture {

    static func imageData(bytes: Int, seed: UInt64 = 12345) -> Data {
        // Compressible in places, random in others, so deflate actually works.
        var generator = SplitMix64(seed: seed)
        var data = Data(capacity: bytes)
        while data.count < bytes {
            if data.count % 4096 < 2048 {
                data.append(contentsOf: [UInt8](repeating: 0xA5, count: min(2048, bytes - data.count)))
            } else {
                let chunk = min(2048, bytes - data.count)
                data.append(contentsOf: (0..<chunk).map { _ in UInt8(truncatingIfNeeded: generator.next()) })
            }
        }
        return data
    }

    /// Builds a zip with the system `zip` tool, i.e. a real-world archive.
    static func makeZip(entries: [String: Data], stored: Bool = false) throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("flashtool-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in entries {
            let file = directory.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try data.write(to: file)
        }
        let archive = directory.appendingPathComponent("archive.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-r"] + (stored ? ["-0"] : []) + [archive.path] + entries.keys.sorted()
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        return archive
    }

    static func readAll(_ source: ImageSource) throws -> Data {
        try source.open()
        defer { source.close() }
        let chunk = 64 << 10
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 4096)
        defer { buffer.deallocate() }
        var data = Data()
        while true {
            let read = try source.read(into: buffer)
            if read == 0 { break }
            data.append(contentsOf: UnsafeRawBufferPointer(start: buffer.baseAddress!, count: read))
        }
        return data
    }
}

private struct SplitMix64 {
    var seed: UInt64
    mutating func next() -> UInt64 {
        seed &+= 0x9E37_79B9_7F4A_7C15
        var z = seed
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct ZipImageSourceTests {

    @Test func inflatesDeflatedImageByteForByte() throws {
        let image = Fixture.imageData(bytes: 3 << 20)
        let archive = try Fixture.makeZip(entries: ["raspios.img": image])

        let source = try ZipImageSource(url: archive)
        #expect(source.entryName == "raspios.img")
        #expect(source.byteSize == UInt64(image.count))
        #expect(try Fixture.readAll(source) == image)
    }

    @Test func readsStoredImageByteForByte() throws {
        let image = Fixture.imageData(bytes: 512 << 10, seed: 99)
        let archive = try Fixture.makeZip(entries: ["stored.img": image], stored: true)

        let source = try ZipImageSource(url: archive)
        #expect(source.byteSize == UInt64(image.count))
        #expect(try Fixture.readAll(source) == image)
    }

    @Test func picksTheLargestImageAndIgnoresOtherFiles() throws {
        let small = Fixture.imageData(bytes: 64 << 10, seed: 1)
        let large = Fixture.imageData(bytes: 256 << 10, seed: 2)
        let archive = try Fixture.makeZip(entries: [
            "small.img": small,
            "big.img": large,
            "README.txt": Data("hello".utf8),
            "__MACOSX/._big.img": Data(repeating: 0, count: 1024),
        ])

        let source = try ZipImageSource(url: archive)
        #expect(source.entryName == "big.img")
        #expect(try Fixture.readAll(source) == large)
    }

    @Test func rejectsArchiveWithoutAnImage() throws {
        let archive = try Fixture.makeZip(entries: ["notes.txt": Data("nothing here".utf8)])
        #expect(throws: FlashError.self) { _ = try ZipImageSource(url: archive) }
    }

    @Test func reportsDamagedArchives() throws {
        let image = Fixture.imageData(bytes: 1 << 20, seed: 7)
        let archive = try Fixture.makeZip(entries: ["broken.img": image])

        // Corrupt a byte in the middle of the compressed payload.
        let handle = try FileHandle(forUpdating: archive)
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: size / 2)
        let original = try handle.read(upToCount: 1)!.first!
        try handle.seek(toOffset: size / 2)
        try handle.write(contentsOf: [original ^ 0xFF])
        try handle.close()

        #expect(throws: (any Error).self) {
            let source = try ZipImageSource(url: archive)
            _ = try Fixture.readAll(source)
        }
    }

    @Test func rawImageSourceReadsWholeFile() throws {
        let image = Fixture.imageData(bytes: 300 << 10, seed: 3)
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("flashtool-\(UUID().uuidString).img")
        try image.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let source = try RawImageSource(url: url)
        #expect(source.byteSize == UInt64(image.count))
        #expect(source.entryName == nil)
        #expect(try Fixture.readAll(source) == image)
    }

    @Test func rejectsUnsupportedExtensions() throws {
        let url = URL(fileURLWithPath: "/tmp/whatever.dmg")
        #expect(throws: FlashError.self) { _ = try ImageLoader.load(url) }
    }
}
