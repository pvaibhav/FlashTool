//
//  Flasher.swift
//  Flash Tool
//

import Foundation
import CryptoKit

nonisolated struct FlashProgress: Sendable, Equatable {
    enum Stage: Sendable {
        case preparing, writing, verifying, ejecting

        var label: String {
            switch self {
            case .preparing: return "Preparing…"
            case .writing: return "Writing…"
            case .verifying: return "Verifying…"
            case .ejecting: return "Ejecting…"
            }
        }
    }

    var stage: Stage = .preparing
    var bytesDone: UInt64 = 0
    var totalBytes: UInt64 = 0
    var bytesPerSecond: Double = 0
    var secondsRemaining: Double?

    var fraction: Double {
        totalBytes > 0 ? min(1, Double(bytesDone) / Double(totalBytes)) : 0
    }

    var isDeterminate: Bool { stage == .writing || stage == .verifying }
}

nonisolated struct FlashSummary: Sendable {
    var diskTitle: String
    var bytesWritten: UInt64
    var elapsed: Double
    var averageBytesPerSecond: Double
    var verified: Bool
}

/// Writes an image to a raw disk device, optionally reading it back to check.
///
/// Runs entirely off the main actor; `onProgress` is called several times a
/// second from the background.
nonisolated struct Flasher: Sendable {
    let source: ImageSource
    let disk: FlashDisk
    let verify: Bool
    let onProgress: @Sendable (FlashProgress) -> Void
    /// Injectable so tests can drive the write engine against a plain device.
    var openDevice: @Sendable (FlashDisk) throws -> Int32 = { disk in
        try PrivilegedDevice.open(
            rawDevicePath: disk.rawDevicePath,
            prompt: "Flash Tool needs permission to write to \(disk.title) (\(Format.size(disk.size)))."
        )
    }

    /// 8 MiB is a multiple of every plausible sector size and keeps cards
    /// running at full speed.
    private static let chunkSize = 8 << 20

    func run() throws -> FlashSummary {
        let total = source.byteSize
        guard total > 0 else { throw FlashError.unsupportedFile(source.displayName) }
        guard total <= disk.size else { throw FlashError.imageTooLarge(image: total, disk: disk.size) }

        onProgress(FlashProgress(stage: .preparing, totalBytes: total))

        let descriptor = try openDevice(disk)
        defer { Darwin.close(descriptor) }

        try source.open()
        defer { source.close() }

        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Flasher.chunkSize, alignment: 4096)
        defer { buffer.deallocate() }

        var meter = RateMeter()
        let digest = try write(to: descriptor, buffer: buffer, total: total, meter: &meter)
        let elapsed = meter.elapsed

        if verify {
            try readBackAndCompare(descriptor: descriptor, buffer: buffer, total: total, expected: digest)
        }

        return FlashSummary(
            diskTitle: disk.title,
            bytesWritten: total,
            elapsed: elapsed,
            averageBytesPerSecond: elapsed > 0 ? Double(total) / elapsed : 0,
            verified: verify
        )
    }

    // MARK: - Writing

    private func write(
        to descriptor: Int32,
        buffer: UnsafeMutableRawBufferPointer,
        total: UInt64,
        meter: inout RateMeter
    ) throws -> SHA256Digest {
        guard let base = buffer.baseAddress else { throw FlashError.writeFailed(ENOMEM) }
        let blockSize = Int(max(disk.blockSize, 512))
        var hasher = SHA256()
        var written: UInt64 = 0
        var lastReport: Double = 0

        while written < total {
            if Task.isCancelled { throw FlashError.cancelled }

            let read = try source.read(into: buffer)
            guard read > 0 else { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: read))

            // Raw devices only accept whole sectors, so the tail is zero-padded.
            var toWrite = read
            if read % blockSize != 0 {
                let padded = ((read / blockSize) + 1) * blockSize
                memset(base + read, 0, padded - read)
                toWrite = padded
            }
            try POSIXIO.writeFully(descriptor, base, toWrite)

            written += UInt64(read)
            let speed = meter.update(totalBytes: written)
            let now = RateMeter.now()
            if now - lastReport > 0.1 || written == total {
                lastReport = now
                onProgress(FlashProgress(
                    stage: .writing,
                    bytesDone: written,
                    totalBytes: total,
                    bytesPerSecond: speed,
                    secondsRemaining: meter.secondsRemaining(done: written, total: total)
                ))
            }
        }

        guard written == total else { throw FlashError.writeFailed(EIO) }

        onProgress(FlashProgress(stage: .writing, bytesDone: total, totalBytes: total,
                                 bytesPerSecond: meter.averageSpeed(bytes: total)))

        // Push the card's own cache out before anything is read back.
        if fcntl(descriptor, F_FULLFSYNC) == -1 { _ = fsync(descriptor) }
        return hasher.finalize()
    }

    // MARK: - Verifying

    private func readBackAndCompare(
        descriptor: Int32,
        buffer: UnsafeMutableRawBufferPointer,
        total: UInt64,
        expected: SHA256Digest
    ) throws {
        guard let base = buffer.baseAddress else { throw FlashError.readFailed(ENOMEM) }
        guard lseek(descriptor, 0, SEEK_SET) >= 0 else { throw FlashError.readFailed(errno) }

        var hasher = SHA256()
        var done: UInt64 = 0
        var meter = RateMeter()
        var lastReport: Double = 0

        onProgress(FlashProgress(stage: .verifying, totalBytes: total))

        while done < total {
            if Task.isCancelled { throw FlashError.cancelled }

            let read = try POSIXIO.readFully(descriptor, base, buffer.count)
            guard read > 0 else { throw FlashError.verificationFailed }

            let useful = Int(min(UInt64(read), total - done))
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: useful))
            done += UInt64(useful)

            let speed = meter.update(totalBytes: done)
            let now = RateMeter.now()
            if now - lastReport > 0.1 || done == total {
                lastReport = now
                onProgress(FlashProgress(
                    stage: .verifying,
                    bytesDone: done,
                    totalBytes: total,
                    bytesPerSecond: speed,
                    secondsRemaining: meter.secondsRemaining(done: done, total: total)
                ))
            }
        }

        guard hasher.finalize() == expected else { throw FlashError.verificationFailed }
    }
}
