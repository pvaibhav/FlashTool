//
//  ZipImageSource.swift
//  Flash Tool
//

import Foundation
import Compression

/// Streams the disk image out of a `.zip` without extracting it first.
///
/// Zip stores deflate data raw (RFC 1951), which is exactly what the
/// Compression framework's `COMPRESSION_ZLIB` decodes, so the archive is
/// inflated straight into the buffer that gets written to the card. Nothing
/// touches the local disk and the progress bar is exact, because the
/// uncompressed size is read from the central directory up front.
nonisolated final class ZipImageSource: ImageSource, @unchecked Sendable {

    struct Entry {
        var name: String
        var method: UInt16
        var crc32: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var localHeaderOffset: UInt64
    }

    private let url: URL
    private let entry: Entry
    private var descriptor: Int32 = -1
    private var stream: UnsafeMutablePointer<compression_stream>?
    private var streamInitialized = false
    private var input: UnsafeMutablePointer<UInt8>?
    private let inputCapacity = 1 << 20
    private var compressedRemaining: UInt64 = 0
    private var produced: UInt64 = 0
    private var crc = CRC32()
    private var checkedCRC = false
    private var streamEnded = false

    var displayName: String { url.lastPathComponent }
    var entryName: String? { entry.name }
    var byteSize: UInt64 { entry.uncompressedSize }

    init(url: URL) throws {
        self.url = url
        self.entry = try ZipImageSource.findImageEntry(in: url)
    }

    deinit { close() }

    // MARK: - Streaming

    func open() throws {
        descriptor = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return Int32(-1) }
            return Darwin.open(path, O_RDONLY)
        }
        guard descriptor >= 0 else { throw FlashError.unreadableImage(errno) }

        // The local header repeats the name and extra field with its own
        // lengths, so the data offset has to be read from there.
        let header = try POSIXIO.readAt(descriptor, offset: entry.localHeaderOffset, count: 30)
        guard header.count == 30, ByteReader.u32(header, 0) == 0x0403_4b50 else {
            throw FlashError.unreadableArchive("damaged entry header")
        }
        let dataOffset = entry.localHeaderOffset
            + 30
            + UInt64(ByteReader.u16(header, 26))
            + UInt64(ByteReader.u16(header, 28))
        guard lseek(descriptor, off_t(dataOffset), SEEK_SET) >= 0 else {
            throw FlashError.readFailed(errno)
        }

        compressedRemaining = entry.compressedSize
        produced = 0
        crc = CRC32()
        checkedCRC = false
        streamEnded = false

        if entry.method == 8 {
            let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
            guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
                    == COMPRESSION_STATUS_OK else {
                stream.deallocate()
                throw FlashError.unreadableArchive("decompressor unavailable")
            }
            stream.pointee.src_size = 0
            stream.pointee.dst_size = 0
            self.stream = stream
            self.streamInitialized = true
            self.input = UnsafeMutablePointer<UInt8>.allocate(capacity: inputCapacity)
        }
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        guard let base = buffer.baseAddress, buffer.count > 0 else { return 0 }
        let wanted = Int(min(UInt64(buffer.count), byteSize - produced))
        guard wanted > 0 else {
            try verifyChecksum()
            return 0
        }

        let filled = entry.method == 0
            ? try readStored(into: base, count: wanted)
            : try inflate(into: base, count: wanted)

        crc.update(UnsafeRawBufferPointer(start: base, count: filled))
        produced += UInt64(filled)
        if produced == byteSize || filled < wanted { try verifyChecksum() }
        return filled
    }

    func close() {
        if let stream {
            if streamInitialized { compression_stream_destroy(stream) }
            stream.deallocate()
        }
        stream = nil
        streamInitialized = false
        input?.deallocate()
        input = nil
        if descriptor >= 0 { Darwin.close(descriptor) }
        descriptor = -1
    }

    private func readStored(into base: UnsafeMutableRawPointer, count: Int) throws -> Int {
        let limit = Int(min(UInt64(count), compressedRemaining))
        guard limit > 0 else { return 0 }
        let read = try POSIXIO.readFully(descriptor, base, limit)
        compressedRemaining -= UInt64(read)
        return read
    }

    private func inflate(into base: UnsafeMutableRawPointer, count: Int) throws -> Int {
        guard let stream, let input else { return 0 }
        var filled = 0

        while filled < count, !streamEnded {
            if stream.pointee.src_size == 0 && compressedRemaining > 0 {
                let wanted = min(inputCapacity, Int(compressedRemaining))
                let read = try POSIXIO.readFully(descriptor, input, wanted)
                guard read > 0 else { break }
                compressedRemaining -= UInt64(read)
                stream.pointee.src_ptr = UnsafePointer(input)
                stream.pointee.src_size = read
            }

            stream.pointee.dst_ptr = base.advanced(by: filled).assumingMemoryBound(to: UInt8.self)
            stream.pointee.dst_size = count - filled

            let flags = compressedRemaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(stream, flags)
            let before = filled
            filled = count - stream.pointee.dst_size

            switch status {
            case COMPRESSION_STATUS_OK:
                // The decoder emits at most 128 KB per call and keeps the rest
                // buffered, so a full destination is no reason to stop asking.
                // Only a call that makes no progress with no input left means
                // the archive was truncated.
                if filled == before, stream.pointee.src_size == 0, compressedRemaining == 0 {
                    return filled
                }
            case COMPRESSION_STATUS_END:
                streamEnded = true
            default:
                throw FlashError.corruptArchive
            }
        }
        return filled
    }

    private func verifyChecksum() throws {
        guard !checkedCRC else { return }
        checkedCRC = true
        guard produced == byteSize else { throw FlashError.corruptArchive }
        if entry.crc32 != 0 && crc.value != entry.crc32 { throw FlashError.corruptArchive }
    }

    // MARK: - Central directory

    /// Finds the disk image inside the archive: the largest `.img` / `.iso`
    /// entry, ignoring directories and macOS resource forks.
    static func findImageEntry(in url: URL) throws -> Entry {
        let descriptor = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY)
        }
        guard descriptor >= 0 else { throw FlashError.unreadableImage(errno) }
        defer { Darwin.close(descriptor) }

        let fileSize = UInt64(lseek(descriptor, 0, SEEK_END))
        guard fileSize > 22 else { throw FlashError.unreadableArchive("file is too small") }

        // End of central directory, possibly behind a trailing comment.
        let tailSize = Int(min(fileSize, 66_560))
        let tailOffset = fileSize - UInt64(tailSize)
        let tail = try POSIXIO.readAt(descriptor, offset: tailOffset, count: tailSize)
        guard let eocd = lastIndex(of: 0x0605_4b50, in: tail, minimumTrailing: 22) else {
            throw FlashError.unreadableArchive("not a zip archive")
        }

        var directoryOffset = UInt64(ByteReader.u32(tail, eocd + 16))
        var directorySize = UInt64(ByteReader.u32(tail, eocd + 12))

        // Zip64 — needed for archives holding images larger than 4 GB.
        if eocd >= 20, ByteReader.u32(tail, eocd - 20) == 0x0706_4b50 {
            let zip64Offset = ByteReader.u64(tail, eocd - 20 + 8)
            let record = try POSIXIO.readAt(descriptor, offset: zip64Offset, count: 56)
            if record.count == 56, ByteReader.u32(record, 0) == 0x0606_4b50 {
                directorySize = ByteReader.u64(record, 40)
                directoryOffset = ByteReader.u64(record, 48)
            }
        }

        guard directorySize > 0, directoryOffset + directorySize <= fileSize else {
            throw FlashError.unreadableArchive("damaged directory")
        }
        let directory = try POSIXIO.readAt(descriptor, offset: directoryOffset, count: Int(directorySize))

        var best: Entry?
        var index = 0
        while index + 46 <= directory.count, ByteReader.u32(directory, index) == 0x0201_4b50 {
            let nameLength = Int(ByteReader.u16(directory, index + 28))
            let extraLength = Int(ByteReader.u16(directory, index + 30))
            let commentLength = Int(ByteReader.u16(directory, index + 32))
            let nameStart = index + 46
            guard nameStart + nameLength + extraLength + commentLength <= directory.count else { break }

            let name = String(decoding: directory[nameStart..<(nameStart + nameLength)], as: UTF8.self)
            var entry = Entry(
                name: name,
                method: ByteReader.u16(directory, index + 10),
                crc32: ByteReader.u32(directory, index + 16),
                compressedSize: UInt64(ByteReader.u32(directory, index + 20)),
                uncompressedSize: UInt64(ByteReader.u32(directory, index + 24)),
                localHeaderOffset: UInt64(ByteReader.u32(directory, index + 42))
            )
            applyZip64(
                to: &entry,
                extra: Array(directory[(nameStart + nameLength)..<(nameStart + nameLength + extraLength)]),
                rawUncompressed: ByteReader.u32(directory, index + 24),
                rawCompressed: ByteReader.u32(directory, index + 20),
                rawOffset: ByteReader.u32(directory, index + 42)
            )

            if isImage(entry) && entry.uncompressedSize > (best?.uncompressedSize ?? 0) {
                best = entry
            }
            index = nameStart + nameLength + extraLength + commentLength
        }

        guard let best else { throw FlashError.noImageInArchive }
        guard best.method == 0 || best.method == 8 else {
            throw FlashError.unreadableArchive("unsupported compression method \(best.method)")
        }
        return best
    }

    private static func isImage(_ entry: Entry) -> Bool {
        let name = entry.name
        guard !name.hasSuffix("/"), !name.hasPrefix("__MACOSX/"), entry.uncompressedSize > 0 else { return false }
        let file = (name as NSString).lastPathComponent
        guard !file.hasPrefix("._") else { return false }
        let ext = (file as NSString).pathExtension.lowercased()
        return ext == "img" || ext == "iso" || ext == "raw"
    }

    private static func applyZip64(
        to entry: inout Entry, extra: [UInt8],
        rawUncompressed: UInt32, rawCompressed: UInt32, rawOffset: UInt32
    ) {
        var index = 0
        while index + 4 <= extra.count {
            let identifier = ByteReader.u16(extra, index)
            let size = Int(ByteReader.u16(extra, index + 2))
            let body = index + 4
            guard body + size <= extra.count else { return }
            if identifier == 0x0001 {
                var cursor = body
                if rawUncompressed == 0xFFFF_FFFF, cursor + 8 <= body + size {
                    entry.uncompressedSize = ByteReader.u64(extra, cursor); cursor += 8
                }
                if rawCompressed == 0xFFFF_FFFF, cursor + 8 <= body + size {
                    entry.compressedSize = ByteReader.u64(extra, cursor); cursor += 8
                }
                if rawOffset == 0xFFFF_FFFF, cursor + 8 <= body + size {
                    entry.localHeaderOffset = ByteReader.u64(extra, cursor)
                }
                return
            }
            index = body + size
        }
    }

    private static func lastIndex(of signature: UInt32, in bytes: [UInt8], minimumTrailing: Int) -> Int? {
        guard bytes.count >= minimumTrailing else { return nil }
        var index = bytes.count - minimumTrailing
        while index >= 0 {
            if ByteReader.u32(bytes, index) == signature { return index }
            index -= 1
        }
        return nil
    }
}

nonisolated enum ByteReader {
    static func u16(_ bytes: [UInt8], _ index: Int) -> UInt16 {
        guard index + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
    }

    static func u32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        guard index + 4 <= bytes.count else { return 0 }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[index + $1]) << (8 * UInt32($1)) }
    }

    static func u64(_ bytes: [UInt8], _ index: Int) -> UInt64 {
        guard index + 8 <= bytes.count else { return 0 }
        return (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[index + $1]) << (8 * UInt64($1)) }
    }
}

/// Standard zip CRC-32, so a damaged download is caught before it reaches a card.
nonisolated struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    private var state: UInt32 = 0xFFFF_FFFF
    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func update(_ buffer: UnsafeRawBufferPointer) {
        var state = self.state
        for byte in buffer {
            state = CRC32.table[Int((state ^ UInt32(byte)) & 0xFF)] ^ (state >> 8)
        }
        self.state = state
    }
}
