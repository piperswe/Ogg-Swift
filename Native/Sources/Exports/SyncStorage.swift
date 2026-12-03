// Port of the incremental synchronizer in libogg 1.3.6 framing.c. See LICENSE.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

struct SyncStorage {
    var data: UnsafeMutablePointer<UInt8>?
    var capacity = 0, fill = 0, returned = 0
    var unsynced = false
    var headerBytes = 0, bodyBytes = 0
    init() {}

    mutating func clear() {
        free(data)
        self = Self()
    }
    mutating func reset() {
        fill = 0
        returned = 0
        unsynced = false
        headerBytes = 0
        bodyBytes = 0
    }
    mutating func reserve(_ count: Int) -> UnsafeMutablePointer<UInt8>? {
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

    mutating func wrote(_ count: Int) -> Bool {
        guard capacity >= 0, count >= 0, count <= capacity - fill else { return false }
        fill += count
        return true
    }

    mutating func seek(verifyChecksum: Bool, headerLength: inout Int) -> Int {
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

    mutating func next(verifyChecksum: Bool, headerLength: inout Int) -> Int {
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
