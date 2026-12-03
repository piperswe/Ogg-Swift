// Port of the incremental synchronizer in libogg 1.3.6 framing.c. See LICENSE.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

@_spi(Native) public struct SyncStorage {
    public var data: UnsafeMutablePointer<UInt8>?
    public var capacity = 0, fill = 0, returned = 0
    public var unsynced = false
    public var headerBytes = 0, bodyBytes = 0
    public init() {}

    public mutating func clear() {
        free(data)
        self = Self()
    }
    public mutating func reset() {
        fill = 0
        returned = 0
        unsynced = false
        headerBytes = 0
        bodyBytes = 0
    }
    public mutating func reserve(_ count: Int) -> UnsafeMutablePointer<UInt8>? {
        guard capacity >= 0, count >= 0 else { return nil }
        if returned > 0, let data {
            fill -= returned
            memmove(data, data + returned, fill)
            returned = 0
        }
        if count > capacity - fill {
            guard count <= Int(Int32.max) - 4096 - fill,
                  let storage = realloc(data, fill + count + 4096) else { clear(); return nil }
            data = storage.assumingMemoryBound(to: UInt8.self)
            capacity = fill + count + 4096
        }
        return data?.advanced(by: fill)
    }

    public mutating func wrote(_ count: Int) -> Bool {
        guard capacity >= 0, count >= 0, count <= capacity - fill else { return false }
        fill += count
        return true
    }

    public mutating func seek(verifyChecksum: Bool, headerLength: inout Int) -> Int {
        guard capacity >= 0, let data else { return 0 }
        let page = data + returned
        let available = fill - returned
        guard available >= 27 else { return 0 }
        if headerBytes == 0 {
            guard page[0] == 79, page[1] == 103, page[2] == 103, page[3] == 83 else { return skip() }
            let length = 27 + Int(page[26])
            guard available >= length else { return 0 }
            headerBytes = length
            bodyBytes = (27..<length).reduce(0) { $0 + Int(page[$1]) }
        }
        let length = headerBytes + bodyBytes
        guard available >= length else { return 0 }
        if verifyChecksum {
            let crc = PageFields.checksum(header: .init(start: page, count: headerBytes),
                                          body: .init(start: page + headerBytes, count: bodyBytes))
            guard PageFields.integer(UInt32.self, page, at: 22) == crc else { return skip() }
        }
        headerLength = headerBytes
        returned += length
        unsynced = false
        headerBytes = 0
        bodyBytes = 0
        return length
    }

    private mutating func skip() -> Int {
        let start = returned
        returned += 1
        while returned < fill, data![returned] != 79 { returned += 1 }
        headerBytes = 0
        bodyBytes = 0
        return start - returned
    }

    public mutating func next(verifyChecksum: Bool, headerLength: inout Int) -> Int {
        while true {
            let result = seek(verifyChecksum: verifyChecksum, headerLength: &headerLength)
            if result >= 0 { return result }
            if !unsynced {
                unsynced = true
                return -1
            }
        }
    }
}

public enum OggPageSeekResult: Equatable, Sendable {
    case page(OggPage), skipped(Int), needMoreData
}
public enum OggPageResult: Equatable, Sendable {
    case page(OggPage), lostSync, needMoreData
}

public final class OggSync {
    private var storage = SyncStorage()
    public let verifyChecksum: Bool
    public init(verifyChecksum: Bool = true) { self.verifyChecksum = verifyChecksum }
    deinit { storage.clear() }
    public func reset() { storage.reset() }

    @discardableResult public func append<C: Collection>(_ bytes: C) -> Bool where C.Element == UInt8 {
        if bytes.isEmpty { return true }
        let count = bytes.count
        guard let destination = storage.reserve(count) else { return false }
        let copied = bytes.withContiguousStorageIfAvailable { buffer in
            destination.update(from: buffer.baseAddress!, count: count)
            return true
        }
        if copied == nil {
            for (index, byte) in bytes.enumerated() { destination[index] = byte }
        }
        return storage.wrote(count)
    }

    private func page(length: Int, header: Int) -> OggPage {
        let start = storage.data! + (storage.returned - length)
        return OggPage(validHeader: Array(UnsafeBufferPointer(start: start, count: header)),
                       body: Array(UnsafeBufferPointer(start: start + header, count: length - header)))
    }
    public func seekPage() -> OggPageSeekResult {
        var header = 0
        let length = storage.seek(verifyChecksum: verifyChecksum, headerLength: &header)
        if length > 0 { return .page(page(length: length, header: header)) }
        return length < 0 ? .skipped(-length) : .needMoreData
    }
    public func nextPage() -> OggPageResult {
        var header = 0
        let length = storage.next(verifyChecksum: verifyChecksum, headerLength: &header)
        if length > 0 { return .page(page(length: length, header: header)) }
        return length < 0 ? .lostSync : .needMoreData
    }
}
