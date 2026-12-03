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
    static let capturePattern: [UInt8] = [79, 103, 103, 83]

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

    private static let table: [UInt32] = (0..<256).map { byte in
        var crc = UInt32(byte) << 24
        for _ in 0..<8 {
            crc = (crc << 1) ^ (crc >> 31 == 1 ? 0x04C11DB7 : 0)
        }
        return crc
    }

    static func checksum(header: ArraySlice<UInt8>, body: ArraySlice<UInt8>) -> UInt32 {
        var crc: UInt32 = 0
        for (offset, value) in header.enumerated() {
            let byte: UInt8 = (22..<26).contains(offset) ? 0 : value
            crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)]
        }
        for byte in body { crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)] }
        return crc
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
        guard header.count >= 27, header.starts(with: PageFields.capturePattern),
              header.count == 27 + Int(header[26]),
              header.dropFirst(27).reduce(0, { $0 + Int($1) }) == body.count else { return nil }
        self.init(validHeader: header, body: body)
    }

    init(validHeader: [UInt8], body: [UInt8]) {
        self.header = validHeader
        self.body = body
    }
}
