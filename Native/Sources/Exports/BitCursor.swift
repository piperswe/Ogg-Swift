// Port of Xiph.Org libogg 1.3.6 bitwise.c. See LICENSE.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

import Ogg

/// Borrowed libogg bit cursor. Writer storage uses the C allocator so C clients can own it.
struct BitCursor {
    var buffer: UnsafeMutablePointer<UInt8>?
    var byte = 0
    var bit = 0
    var capacity = 0
    var failed = false

    init() {}
    var bitCount: Int { byte * 8 + bit }
    var byteCount: Int { byte + (bit + 7) / 8 }

    mutating func initializeWriter() {
        self = BitCursor()
        buffer = malloc(256)?.assumingMemoryBound(to: UInt8.self)
        if let buffer {
            capacity = 256
            buffer[0] = 0
        }
    }

    mutating func clearWriter() {
        free(buffer)
        self = BitCursor()
    }

    private mutating func resize(_ size: Int) -> Bool {
        guard let buffer, let next = realloc(buffer, size) else {
            clearWriter()
            return false
        }
        self.buffer = next.assumingMemoryBound(to: UInt8.self)
        capacity = size
        return true
    }

    mutating func write(_ value: UInt32, _ width: Int, _ order: OggBitOrder) {
        guard (0...32).contains(width) else { clearWriter(); return }
        if byte >= capacity - 4 {
            guard capacity <= Int.max - 256 else { clearWriter(); return }
            guard resize(capacity + 256) else { return }
        }
        guard let buffer else { return }
        var remaining = width
        while remaining > 0 {
            let take = min(8 - bit, remaining)
            let lsb = order == .leastSignificantFirst
            let shift = lsb ? width - remaining : remaining - take
            let part = UInt8(truncatingIfNeeded: value >> shift) & UInt8((1 << take) - 1)
            buffer[byte] |= part << (lsb ? bit : 8 - bit - take)
            remaining -= take
            bit += take
            if bit == 8 {
                byte += 1
                bit = 0
                buffer[byte] = 0
            }
        }
    }

    mutating func copy(_ source: UnsafePointer<UInt8>?, bits: Int, order: OggBitOrder) {
        guard bits >= 0, bits <= Int.max - bit, bits == 0 || source != nil else { clearWriter(); return }
        let advance = (bit + bits) / 8
        guard advance <= Int.max - byte - 256 else { clearWriter(); return }
        if byte + advance >= capacity, !resize(byte + advance + 256) { return }
        guard let source, let buffer else { return }
        let whole = bits / 8
        if bit == 0 {
            memmove(buffer + byte, source, whole)
            byte += whole
            buffer[byte] = 0
        } else {
            for i in 0..<whole { write(UInt32(source[i]), 8, order) }
        }
        let tail = bits % 8
        if tail > 0 {
            let value = source[whole] >> (order == .mostSignificantFirst ? 8 - tail : 0)
            write(UInt32(value), tail, order)
        }
    }

    mutating func truncate(_ count: Int, _ order: OggBitOrder) {
        guard let buffer, count >= 0, count <= bitCount else { return }
        byte = count / 8
        bit = count % 8
        let mask = UInt8((1 << bit) - 1)
        buffer[byte] &= order == .leastSignificantFirst ? mask : mask << (8 - bit)
    }

    func look(_ width: Int, _ order: OggBitOrder) -> UInt32? {
        guard (0...32).contains(width), byte <= capacity - (bit + width + 7) / 8 else { return nil }
        if width == 0 { return 0 }
        guard let buffer else { return nil }
        var result: UInt32 = 0
        var consumed = 0
        while consumed < width {
            let offset = bit + consumed
            let inByte = offset % 8
            let take = min(8 - inByte, width - consumed)
            let lsb = order == .leastSignificantFirst
            let part = buffer[byte + offset / 8] >> (lsb ? inByte : 8 - inByte - take)
            result |= UInt32(part & UInt8((1 << take) - 1)) << (lsb ? consumed : width - consumed - take)
            consumed += take
        }
        return result
    }

    mutating func advance(_ width: Int) -> Bool {
        let whole = width / 8
        let remainder = bit + width % 8
        guard width >= 0, byte <= capacity - whole - (remainder + 7) / 8 else {
            byte = capacity
            bit = 1
            failed = true
            return false
        }
        byte += whole + remainder / 8
        bit = remainder % 8
        return true
    }
}
