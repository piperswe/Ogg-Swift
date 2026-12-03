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

@_spi(Native) public enum PageFields {
    public static func integer<T: FixedWidthInteger>(_ type: T.Type, _ header: UnsafePointer<UInt8>, at offset: Int) -> T {
        UnsafeRawPointer(header + offset).loadUnaligned(as: T.self).littleEndian
    }

    static func store<T: FixedWidthInteger>(_ value: T, in buffer: UnsafeMutablePointer<UInt8>, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { bytes in
            UnsafeMutableRawPointer(buffer + offset).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
        }
    }

    private static let table: [UInt32] = (0..<256).map { byte in
        var crc = UInt32(byte) << 24
        for _ in 0..<8 {
            crc = (crc << 1) ^ (crc >> 31 == 1 ? 0x04C11DB7 : 0)
        }
        return crc
    }

    public static func checksum(header: UnsafeBufferPointer<UInt8>, body: UnsafeBufferPointer<UInt8>) -> UInt32 {
        var crc: UInt32 = 0
        for i in header.indices {
            let byte: UInt8 = (22..<26).contains(i) ? 0 : header[i]
            crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)]
        }
        for byte in body { crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)] }
        return crc
    }

    public static func packets(_ header: UnsafePointer<UInt8>) -> Int {
        (0..<Int(header[26])).reduce(0) { $0 + (header[27 + $1] < 255 ? 1 : 0) }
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
    public var granulePosition: Int64 { PageFields.integer(Int64.self, header, at: 6) }
    public var serialNumber: UInt32 { PageFields.integer(UInt32.self, header, at: 14) }
    public var sequenceNumber: UInt32 { PageFields.integer(UInt32.self, header, at: 18) }
    public var checksum: UInt32 { PageFields.integer(UInt32.self, header, at: 22) }
    public var packetCount: Int { PageFields.packets(header) }

    /// Checks the capture pattern, segment table and body length. CRC policy belongs to the synchronizer.
    public init?(header: [UInt8], body: [UInt8]) {
        guard header.count >= 27, header.starts(with: [79, 103, 103, 83]),
              header.count == 27 + Int(header[26]),
              header.dropFirst(27).reduce(0, { $0 + Int($1) }) == body.count else { return nil }
        self.init(validHeader: header, body: body)
    }

    init(validHeader: [UInt8], body: [UInt8]) {
        self.header = validHeader
        self.body = body
    }
}
