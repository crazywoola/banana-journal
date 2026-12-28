import Darwin
import Foundation
import zlib

/// A streaming, uncompressed ZIP writer for already-compressed video and image files.
/// Local sizes are known up front. Patch each CRC after a single pass over the source.
final class JournalZIP {
    private let output: FileHandle
    private var directory = Data()
    private var names = Set<String>()
    private let limit = UInt64(UInt32.max)

    init(url: URL) throws {
        let fd = open(url.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func add(_ data: Data, path: String) throws {
        let offset = try start(path, size: UInt64(data.count))
        try output.write(contentsOf: data)
        try end(path, size: UInt64(data.count), offset: offset, crc: checksum(data, seed: 0))
    }

    func add(file: URL, path: String, media: JournalMedia? = nil, requireOwnership: Bool = true,
             bytesWritten: (Int) -> Void = { _ in }) throws {
        var source = file.path
        guard file.isFileURL, !source.contains("\0"), !file.pathComponents.contains("..") else { throw JournalError.invalid }
        if source.hasPrefix("/var/") || source.hasPrefix("/tmp/") { source = "/private" + source }
        let fd = open(source, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw JournalError.invalid }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_size >= 0 else { throw JournalError.invalid }
        let size = UInt64(info.st_size)
        if media != nil && size == 0 { throw FolderSyncError.invalidMedia }
        if let media, requireOwnership, try !MediaOwnership.managed(media, file: fd) {
            throw FolderSyncError.unmanagedMedia
        }
        let offset = try start(path, size: size)
        var remaining = size
        var crc: UInt32 = 0
        while remaining > 0 {
            try Task.checkCancellation()
            try autoreleasepool {
                let amount = Int(min(remaining, 1_048_576))
                guard let chunk = try input.read(upToCount: amount), !chunk.isEmpty else {
                    throw JournalMarkdownError.changed
                }
                if remaining == size, let media, !media.accepts(chunk, extension: file.pathExtension.lowercased()) {
                    throw FolderSyncError.invalidMedia
                }
                try output.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
                crc = checksum(chunk, seed: crc)
                bytesWritten(chunk.count)
            }
        }
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == info.st_size, after.st_nlink == 1,
              after.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
              after.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else {
            throw JournalMarkdownError.changed
        }
        try end(path, size: size, offset: offset, crc: crc)
    }

    private func checksum(_ data: Data, seed: UInt32) -> UInt32 {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            var result = uLong(seed)
            var start = 0
            while start < bytes.count {
                let length = min(bytes.count - start, Int(UInt32.max))
                result = crc32(result, bytes.baseAddress?.advanced(by: start), UInt32(length))
                start += length
            }
            return UInt32(truncatingIfNeeded: result)
        }
    }

    private func start(_ path: String, size: UInt64) throws -> UInt64 {
        try Task.checkCancellation()
        guard !path.isEmpty, path.utf8.count <= Int(UInt16.max),
              path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({
                  !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\") && !$0.contains(":") && !$0.contains("\0")
              }), names.insert(path.lowercased()).inserted else { throw JournalError.invalid }
        let offset = try output.offset()
        let header = record(path, size: size, crc: 0, centralOffset: nil)
        try output.write(contentsOf: header)
        return offset
    }

    private func end(_ path: String, size: UInt64, offset: UInt64, crc: UInt32) throws {
        let end = try output.offset()
        try output.seek(toOffset: offset + 14)
        var checksum = Data()
        checksum.zip32(crc)
        try output.write(contentsOf: checksum)
        try output.seek(toOffset: end)
        directory.append(record(path, size: size, crc: crc, centralOffset: offset))
    }

    private func record(_ path: String, size: UInt64, crc: UInt32, centralOffset: UInt64?) -> Data {
        var extra = Data()
        if size >= limit { extra.zip64(size); extra.zip64(size) }
        if let centralOffset, centralOffset >= limit { extra.zip64(centralOffset) }
        var header = Data()
        if centralOffset != nil {
            header.zip32(0x02014b50)
            header.zip16(0x032d) // Unix, ZIP 4.5
        } else {
            header.zip32(0x04034b50)
        }
        header.zip16(extra.isEmpty ? 20 : 45)
        header.zip16(0x0800) // UTF-8
        header.zip16(0) // stored
        header.zip16(0); header.zip16(0x0021) // no original filesystem dates
        header.zip32(crc)
        header.zip32(UInt32(clamping: size)); header.zip32(UInt32(clamping: size))
        header.zip16(UInt16(path.utf8.count))
        header.zip16(extra.isEmpty ? 0 : UInt16(extra.count + 4))
        if let centralOffset {
            header.zip16(0); header.zip16(0); header.zip16(0)
            header.zip32(0o100600 << 16)
            header.zip32(UInt32(clamping: centralOffset))
        }
        header.append(contentsOf: path.utf8)
        if !extra.isEmpty {
            header.zip16(1); header.zip16(UInt16(extra.count))
            header.append(extra)
        }
        return header
    }

    func finish() throws {
        try Task.checkCancellation()
        let start = try output.offset()
        try output.write(contentsOf: directory)
        var end = Data()
        let length = UInt64(directory.count)
        let count = UInt64(names.count)
        if count >= UInt16.max || start >= limit || length >= limit {
            end.zip32(0x06064b50); end.zip64(44)
            end.zip16(0x032d); end.zip16(45)
            end.zip32(0); end.zip32(0)
            end.zip64(count); end.zip64(count)
            end.zip64(length); end.zip64(start)
            end.zip32(0x07064b50); end.zip32(0); end.zip64(start + length); end.zip32(1)
        }
        end.zip32(0x06054b50); end.zip16(0); end.zip16(0)
        end.zip16(UInt16(clamping: count)); end.zip16(UInt16(clamping: count))
        end.zip32(UInt32(clamping: length)); end.zip32(UInt32(clamping: start))
        end.zip16(0)
        try output.write(contentsOf: end)
        try output.close()
    }
}

private extension Data {
    mutating func zip16(_ value: UInt16) { zipInteger(value) }
    mutating func zip32(_ value: UInt32) { zipInteger(value) }
    mutating func zip64(_ value: UInt64) { zipInteger(value) }
    mutating func zipInteger<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
