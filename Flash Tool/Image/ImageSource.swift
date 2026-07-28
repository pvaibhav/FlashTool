//
//  ImageSource.swift
//  Flash Tool
//

import Foundation

/// A stream of disk-image bytes, whether it comes straight off disk or out of
/// a zip archive. `read(into:)` fills the whole buffer unless the end is
/// reached, so callers can write in fixed-size blocks.
nonisolated protocol ImageSource: AnyObject, Sendable {
    /// The file the user chose.
    var displayName: String { get }
    /// The entry inside the archive, when the image came from one.
    var entryName: String? { get }
    /// Uncompressed size, known before any data is read.
    var byteSize: UInt64 { get }

    func open() throws
    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int
    func close()
}

nonisolated enum ImageLoader {
    static func load(_ url: URL) throws -> ImageSource {
        switch url.pathExtension.lowercased() {
        case "zip":
            return try ZipImageSource(url: url)
        case "img", "iso", "raw":
            return try RawImageSource(url: url)
        default:
            throw FlashError.unsupportedFile(url.lastPathComponent)
        }
    }
}

/// A plain `.img` / `.iso` file.
nonisolated final class RawImageSource: ImageSource, @unchecked Sendable {
    let url: URL
    let byteSize: UInt64
    private var descriptor: Int32 = -1

    var displayName: String { url.lastPathComponent }
    var entryName: String? { nil }

    init(url: URL) throws {
        self.url = url
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        self.byteSize = UInt64(values?.fileSize ?? 0)
        guard byteSize > 0 else { throw FlashError.unsupportedFile(url.lastPathComponent) }
    }

    func open() throws {
        descriptor = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY)
        }
        guard descriptor >= 0 else { throw FlashError.unreadableImage(errno) }
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        guard let base = buffer.baseAddress else { return 0 }
        return try POSIXIO.readFully(descriptor, base, buffer.count)
    }

    func close() {
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
    }
}

nonisolated enum POSIXIO {
    /// Reads until the buffer is full or the file ends. Returns the byte count.
    static func readFully(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) throws -> Int {
        var done = 0
        while done < count {
            let result = Darwin.read(descriptor, buffer + done, count - done)
            if result < 0 {
                if errno == EINTR { continue }
                throw FlashError.readFailed(errno)
            }
            if result == 0 { break }
            done += result
        }
        return done
    }

    /// Reads at an absolute offset, for parsing archive structures.
    static func readAt(_ descriptor: Int32, offset: UInt64, count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        var done = 0
        try bytes.withUnsafeMutableBytes { raw in
            while done < count {
                let result = pread(descriptor, raw.baseAddress! + done, count - done, off_t(offset) + off_t(done))
                if result < 0 {
                    if errno == EINTR { continue }
                    throw FlashError.readFailed(errno)
                }
                if result == 0 { break }
                done += result
            }
        }
        if done < count { bytes.removeLast(count - done) }
        return bytes
    }

    static func writeFully(_ descriptor: Int32, _ buffer: UnsafeRawPointer, _ count: Int) throws {
        var done = 0
        while done < count {
            let result = Darwin.write(descriptor, buffer + done, count - done)
            if result < 0 {
                if errno == EINTR { continue }
                throw FlashError.fromWriteErrno(errno)
            }
            if result == 0 { throw FlashError.writeFailed(EIO) }
            done += result
        }
    }
}
