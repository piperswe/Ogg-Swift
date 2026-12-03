// Port of the logical stream machinery in libogg 1.3.6 framing.c. See LICENSE.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Non-owning view of the fields in a libogg stream. The Swift and C owners both run
/// these transitions directly on their backing buffers, including across reallocations.
@_spi(Native) public struct StreamStorage {
    public var body: UnsafeMutablePointer<UInt8>?
    public var bodyCapacity = 0, bodyFill = 0, bodyReturned = 0
    public var laces: UnsafeMutablePointer<Int32>?
    public var granules: UnsafeMutablePointer<Int64>?
    public var laceCapacity = 0, laceFill = 0, lacePacket = 0, laceReturned = 0
    public var headerFill = 0
    public var bos = false, eos = false
    public var serial = 0, pageNumber = 0
    public var packetNumber: Int64 = 0, granule: Int64 = 0
    public init() {}

    public mutating func initialize(serial: Int) -> Bool {
        self = Self()
        self.serial = serial
        bodyCapacity = 16384
        laceCapacity = 1024
        body = malloc(bodyCapacity)?.assumingMemoryBound(to: UInt8.self)
        laces = malloc(laceCapacity * 4)?.assumingMemoryBound(to: Int32.self)
        granules = malloc(laceCapacity * 8)?.assumingMemoryBound(to: Int64.self)
        guard body != nil, laces != nil, granules != nil else { clear(); return false }
        return true
    }

    public mutating func clear() {
        free(body)
        free(laces)
        free(granules)
        self = Self()
    }

    public mutating func reset() {
        bodyFill = 0
        bodyReturned = 0
        laceFill = 0
        lacePacket = 0
        laceReturned = 0
        headerFill = 0
        bos = false
        eos = false
        pageNumber = -1
        packetNumber = 0
        granule = 0
    }

    private mutating func reserveBody(_ needed: Int) -> Bool {
        if needed < bodyCapacity - bodyFill { return true }
        guard needed <= Int.max - bodyCapacity else { clear(); return false }
        var capacity = bodyCapacity + needed
        if capacity < Int.max - 1024 { capacity += 1024 }
        guard let next = realloc(body, capacity) else { clear(); return false }
        body = next.assumingMemoryBound(to: UInt8.self)
        bodyCapacity = capacity
        return true
    }

    private mutating func reserveLaces(_ needed: Int) -> Bool {
        if needed < laceCapacity - laceFill { return true }
        guard needed <= Int.max / 8 - laceCapacity - 32 else { clear(); return false }
        let capacity = laceCapacity + needed + 32
        guard let next = realloc(laces, capacity * 4) else { clear(); return false }
        laces = next.assumingMemoryBound(to: Int32.self)
        guard let positions = realloc(granules, capacity * 8) else { clear(); return false }
        granules = positions.assumingMemoryBound(to: Int64.self)
        laceCapacity = capacity
        return true
    }

    private mutating func compactBody() {
        if bodyReturned > 0 {
            bodyFill -= bodyReturned
            memmove(body!, body! + bodyReturned, bodyFill)
            bodyReturned = 0
        }
    }
    private mutating func removeLaces(_ count: Int) {
        laceFill -= count
        memmove(laces!, laces! + count, laceFill * 4)
        memmove(granules!, granules! + count, laceFill * 8)
    }

    public mutating func submit(count: Int, granulePosition: Int64, end: Bool,
                                copy: (UnsafeMutablePointer<UInt8>) -> Void) -> Bool {
        guard body != nil, count >= 0 else { return false }
        compactBody()
        let segments = count / 255 + 1
        guard reserveBody(count), reserveLaces(segments) else { return false }
        copy(body! + bodyFill)
        bodyFill += count
        let last = laceFill + segments - 1
        for i in laceFill..<last {
            laces![i] = 255
            granules![i] = granule
        }
        laces![last] = Int32(count % 255)
        granules![last] = granulePosition
        granule = granulePosition
        laces![laceFill] |= 0x100
        laceFill += segments
        packetNumber &+= 1
        if end { eos = true }
        return true
    }

    /// Writes into the caller's 282-byte header and returns the borrowed body of one page.
    public mutating func emit(header: UnsafeMutablePointer<UInt8>, force: Bool, fill: Int) -> UnsafeBufferPointer<UInt8>? {
        let limit = min(255, laceFill)
        guard limit > 0, let laces, let granules, let body else { return nil }
        var segments = 0, length = 0, completed = 0
        var position: Int64 = bos ? -1 : 0
        var flush = force || !bos || eos
        var atPacketEnd = false
        while segments < limit {
            if bos && length > fill && atPacketEnd && completed >= 4 {
                flush = true
                break
            }
            let size = Int(laces[segments] & 255)
            length += size
            segments += 1
            atPacketEnd = size < 255
            if atPacketEnd {
                if !bos { break }
                completed += 1
                position = granules[segments - 1]
            }
        }
        guard flush || segments == 255 else { return nil }

        header[0] = 79
        header[1] = 103
        header[2] = 103
        header[3] = 83
        header[4] = 0
        header[5] = laces[0] & 0x100 == 0 ? 1 : 0
        if !bos { header[5] |= 2 }
        if eos && segments == laceFill { header[5] |= 4 }
        bos = true
        if pageNumber == -1 { pageNumber = 0 }
        PageFields.store(position, in: header, at: 6)
        PageFields.store(UInt32(truncatingIfNeeded: serial), in: header, at: 14)
        PageFields.store(UInt32(truncatingIfNeeded: pageNumber), in: header, at: 18)
        pageNumber &+= 1
        header[26] = UInt8(segments)
        for i in 0..<segments { header[27 + i] = UInt8(truncatingIfNeeded: laces[i]) }
        headerFill = 27 + segments
        let data = UnsafeBufferPointer(start: body + bodyReturned, count: length)
        let checksum = PageFields.checksum(header: .init(start: header, count: headerFill), body: data)
        PageFields.store(checksum, in: header, at: 22)
        removeLaces(segments)
        bodyReturned += length
        return data
    }

    public mutating func ingest(header: UnsafeBufferPointer<UInt8>, payload: UnsafeBufferPointer<UInt8>) -> Bool {
        guard body != nil, header.count >= 27, let h = header.baseAddress else { return false }
        compactBody()
        if laceReturned > 0 {
            removeLaces(laceReturned)
            lacePacket -= laceReturned
            laceReturned = 0
        }
        let segments = Int(h[26])
        guard h[4] == 0, PageFields.integer(Int32.self, h, at: 14) == Int32(truncatingIfNeeded: serial),
              header.count >= 27 + segments,
              (0..<segments).reduce(0, { $0 + Int(h[27 + $1]) }) == payload.count,
              reserveLaces(segments + 1) else { return false }

        let sequence = Int(truncatingIfNeeded: PageFields.integer(UInt32.self, h, at: 18))
        if sequence != pageNumber {
            for index in lacePacket..<laceFill { bodyFill -= Int(laces![index] & 255) }
            laceFill = lacePacket
            if pageNumber != -1 {
                laces![laceFill] = 0x400
                laceFill += 1
                lacePacket += 1
            }
        }
        var begin = h[5] & 2 != 0
        var index = 0, offset = 0
        if h[5] & 1 != 0 && (laceFill == 0 || (laces![laceFill - 1] & 255) < 255) {
            begin = false
            while index < segments {
                let size = Int(h[27 + index])
                index += 1
                offset += size
                if size < 255 { break }
            }
        }
        let remaining = payload.count - offset
        if remaining > 0 {
            guard reserveBody(remaining) else { return false }
            (body! + bodyFill).update(from: payload.baseAddress! + offset, count: remaining)
            bodyFill += remaining
        }
        var lastEnd: Int?
        for i in index..<segments {
            let size = h[27 + i]
            laces![laceFill] = Int32(size) | (begin ? 0x100 : 0)
            begin = false
            granules![laceFill] = -1
            laceFill += 1
            if size < 255 {
                lastEnd = laceFill - 1
                lacePacket = laceFill
            }
        }
        if let lastEnd { granules![lastEnd] = PageFields.integer(Int64.self, h, at: 6) }
        if h[5] & 4 != 0 {
            eos = true
            if laceFill > 0 { laces![laceFill - 1] |= 0x200 }
        }
        pageNumber = sequence &+ 1
        return true
    }

    public mutating func packet(advance: Bool, receive: ((UnsafeBufferPointer<UInt8>, Int64, Int64, Int, Int) -> Void)?) -> Int32 {
        var index = laceReturned
        guard let laces, index < lacePacket else { return 0 }
        if laces[index] & 0x400 != 0 {
            laceReturned += 1
            packetNumber &+= 1
            return -1
        }
        if !advance && receive == nil { return 1 }
        let begin = Int(laces[index] & 0x100)
        var end = 0, length = 0
        while true {
            let lace = Int(laces[index])
            end |= lace & 0x200
            length += lace & 255
            index += 1
            if lace & 255 < 255 { break }
        }
        receive?(.init(start: body! + bodyReturned, count: length), granules![index - 1], packetNumber, begin, end)
        if advance {
            bodyReturned += length
            laceReturned = index
            packetNumber &+= 1
        }
        return 1
    }
}
