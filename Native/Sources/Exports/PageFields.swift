// Ogg framing fields and CRC from libogg 1.3.6. See LICENSE.
enum PageFields {
    static func integer<T: FixedWidthInteger>(_ type: T.Type, _ header: UnsafePointer<UInt8>, at offset: Int) -> T {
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

    static func checksum(header: UnsafeBufferPointer<UInt8>, body: UnsafeBufferPointer<UInt8>) -> UInt32 {
        var crc: UInt32 = 0
        for i in header.indices {
            let byte: UInt8 = (22..<26).contains(i) ? 0 : header[i]
            crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)]
        }
        for byte in body { crc = (crc << 8) ^ table[Int(UInt8(truncatingIfNeeded: crc >> 24) ^ byte)] }
        return crc
    }

    static func packets(_ header: UnsafePointer<UInt8>) -> Int {
        (0..<Int(header[26])).reduce(0) { $0 + (header[27 + $1] < 255 ? 1 : 0) }
    }
}
