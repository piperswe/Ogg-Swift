// Ogg framing fields and CRC from libogg 1.3.6. See LICENSE.
public struct OggPacket: Equatable, Sendable {
    public var bytes: [UInt8]
    public var granulePosition: Int64
    public var number: Int64
    public var isBeginning: Bool
    public var isEnd: Bool

    public init(_ bytes: [UInt8], granulePosition: Int64 = -1, number: Int64 = 0,
                isBeginning: Bool = false, isEnd: Bool = false) {
        self.bytes = bytes
        self.granulePosition = granulePosition
        self.number = number
        self.isBeginning = isBeginning
        self.isEnd = isEnd
    }
}

enum PageFields {
    static let capturePattern: [UInt8] = [0x4F, 0x67, 0x67, 0x53] // OggS

    static func hasCapturePattern(_ bytes: [UInt8], at start: Int) -> Bool {
        bytes[start] == 0x4F && bytes[start + 1] == 0x67
            && bytes[start + 2] == 0x67 && bytes[start + 3] == 0x53
    }

    @inline(__always)
    static func bodyLength(_ bytes: [UInt8], segments: Range<Int>) -> Int {
        if segments.count >= 64 {
            return sumLongSegmentTable(bytes, segments: segments)
        }
        return bytes[segments].reduce(0) { $0 + Int($1) }
    }

    private static func sumLongSegmentTable(_ bytes: [UInt8], segments: Range<Int>) -> Int {
        // At most 255 lacing values of 255 bytes fit in the UInt16 sum.
        var totals = SIMD8<UInt16>(repeating: 0)
        var index = segments.lowerBound
        let end = segments.upperBound
        while index <= end - 8 {
            totals &+= SIMD8(
                UInt16(bytes[index]), UInt16(bytes[index &+ 1]),
                UInt16(bytes[index &+ 2]), UInt16(bytes[index &+ 3]),
                UInt16(bytes[index &+ 4]), UInt16(bytes[index &+ 5]),
                UInt16(bytes[index &+ 6]), UInt16(bytes[index &+ 7])
            )
            index &+= 8
        }
        return Int(totals.wrappedSum()) + bytes[index..<end].reduce(0) { $0 + Int($1) }
    }

    static func integer<T: FixedWidthInteger>(_ type: T.Type, _ header: ArraySlice<UInt8>, at offset: Int) -> T {
        let start = header.startIndex + offset
        var value: T = 0
        for i in 0..<(T.bitWidth / 8) {
            value |= T(truncatingIfNeeded: header[start + i]) << (8 * i)
        }
        return value
    }

    static func store<T: FixedWidthInteger>(_ value: T, in header: inout [UInt8], at offset: Int) {
        for i in 0..<(T.bitWidth / 8) {
            header[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i))
        }
    }

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 16 * 256)
        for byte in 0..<256 {
            var crc = UInt32(byte) << 24
            for _ in 0..<8 {
                crc = (crc << 1) ^ (crc >> 31 == 1 ? 0x04C11DB7 : 0)
            }
            table[byte] = crc
        }
        // Each successive slice advances the previous slice by one zero byte.
        for base in stride(from: 256, to: table.count, by: 256) {
            for byte in 0..<256 {
                let crc = table[base - 256 + byte]
                table[base + byte] = (crc << 8) ^ table[Int(crc >> 24)]
            }
        }
        return table
    }()

    private static func updateCRC(_ initial: UInt32, with bytes: [UInt8], in range: Range<Int>,
                                  table: [UInt32]) -> UInt32 {
        var crc = initial
        var index = range.lowerBound
        let end = range.upperBound
        // Keep the lookups independent until the final XOR. The loop bounds
        // guarantee every indexed byte exists and the index advances without overflow.
        while index <= end - 16 {
            let part3 = table[3 * 256 + Int(bytes[index &+ 12])]
                ^ table[2 * 256 + Int(bytes[index &+ 13])]
                ^ table[1 * 256 + Int(bytes[index &+ 14])]
                ^ table[Int(bytes[index &+ 15])]
            let part2 = table[7 * 256 + Int(bytes[index &+ 8])]
                ^ table[6 * 256 + Int(bytes[index &+ 9])]
                ^ table[5 * 256 + Int(bytes[index &+ 10])]
                ^ table[4 * 256 + Int(bytes[index &+ 11])]
            let part1 = table[11 * 256 + Int(bytes[index &+ 4])]
                ^ table[10 * 256 + Int(bytes[index &+ 5])]
                ^ table[9 * 256 + Int(bytes[index &+ 6])]
                ^ table[8 * 256 + Int(bytes[index &+ 7])]
            let part0 = table[15 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 24) ^ bytes[index])]
                ^ table[14 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 16) ^ bytes[index &+ 1])]
                ^ table[13 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 8) ^ bytes[index &+ 2])]
                ^ table[12 * 256 + Int(UInt8(truncatingIfNeeded: crc) ^ bytes[index &+ 3])]
            crc = part3 ^ part2 ^ part1 ^ part0
            index &+= 16
        }
        if index <= end - 8 {
            crc = table[7 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 24) ^ bytes[index])]
                ^ table[6 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 16) ^ bytes[index &+ 1])]
                ^ table[5 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 8) ^ bytes[index &+ 2])]
                ^ table[4 * 256 + Int(UInt8(truncatingIfNeeded: crc) ^ bytes[index &+ 3])]
                ^ table[3 * 256 + Int(bytes[index &+ 4])]
                ^ table[2 * 256 + Int(bytes[index &+ 5])]
                ^ table[256 + Int(bytes[index &+ 6])]
                ^ table[Int(bytes[index &+ 7])]
            index &+= 8
        }
        while index < end {
            crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ bytes[index])]
            index &+= 1
        }
        return crc
    }

    static func checksum(header: [UInt8], headerRange: Range<Int>,
                         body: [UInt8], bodyRange: Range<Int>) -> UInt32 {
        let table = crcTable
        let start = headerRange.lowerBound
        let crc = updateCRC(0, with: header, in: start..<(start + 22), table: table)
        // The four checksum bytes are treated as zero on both read and write.
        let zeroed = table[3 * 256 + Int(crc >> 24)]
            ^ table[2 * 256 + Int(UInt8(truncatingIfNeeded: crc >> 16))]
            ^ table[256 + Int(UInt8(truncatingIfNeeded: crc >> 8))]
            ^ table[Int(UInt8(truncatingIfNeeded: crc))]
        let headerCRC = updateCRC(zeroed, with: header, in: (start + 26)..<headerRange.upperBound, table: table)
        return updateCRC(headerCRC, with: body, in: bodyRange, table: table)
    }
}

public struct OggPage: Equatable, Sendable {
    public let header: [UInt8]
    public let body: [UInt8]
    public var bytes: [UInt8] { header + body }
    public var version: UInt8 { header[4] }
    public var isContinued: Bool { header[5] & 1 != 0 }
    public var isBeginning: Bool { header[5] & 2 != 0 }
    public var isEnd: Bool { header[5] & 4 != 0 }
    public var granulePosition: Int64 { PageFields.integer(Int64.self, header[...], at: 6) }
    public var serialNumber: UInt32 { PageFields.integer(UInt32.self, header[...], at: 14) }
    public var sequenceNumber: UInt32 { PageFields.integer(UInt32.self, header[...], at: 18) }
    public var checksum: UInt32 { PageFields.integer(UInt32.self, header[...], at: 22) }
    public var packetCount: Int { header.dropFirst(27).reduce(0) { $0 + ($1 < 255 ? 1 : 0) } }

    /// Checks the capture pattern, segment table and body length. CRC policy belongs to the synchronizer.
    public init?(header: [UInt8], body: [UInt8]) {
        guard header.count >= 27, PageFields.hasCapturePattern(header, at: 0),
              header.count == 27 + Int(header[26]),
              PageFields.bodyLength(header, segments: 27..<header.count) == body.count else { return nil }
        self.init(validHeader: header, body: body)
    }

    init(validHeader: [UInt8], body: [UInt8]) {
        self.header = validHeader
        self.body = body
    }
}
