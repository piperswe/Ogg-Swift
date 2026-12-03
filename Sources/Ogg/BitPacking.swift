// Port of Xiph.Org libogg 1.3.6 bitwise.c. See LICENSE.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum OggBitOrder: Sendable, CaseIterable {
    case leastSignificantFirst, mostSignificantFirst
}

/// Borrowed libogg bit cursor. Writer storage uses the C allocator so C clients can own it.
@_spi(Native) public struct BitCursor {
    public var buffer: UnsafeMutablePointer<UInt8>?
    public var byte = 0
    public var bit = 0
    public var capacity = 0
    public var failed = false

    public init() {}
    public var bitCount: Int { byte * 8 + bit }
    public var byteCount: Int { byte + (bit + 7) / 8 }

    public mutating func initializeWriter() {
        self = BitCursor()
        buffer = malloc(256)?.assumingMemoryBound(to: UInt8.self)
        if let buffer {
            capacity = 256
            buffer[0] = 0
        }
    }

    public mutating func clearWriter() {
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

    public mutating func write(_ value: UInt32, _ width: Int, _ order: OggBitOrder) {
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

    public mutating func copy(_ source: UnsafePointer<UInt8>?, bits: Int, order: OggBitOrder) {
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

    public mutating func truncate(_ count: Int, _ order: OggBitOrder) {
        guard let buffer, count >= 0, count <= bitCount else { return }
        byte = count / 8
        bit = count % 8
        let mask = UInt8((1 << bit) - 1)
        buffer[byte] &= order == .leastSignificantFirst ? mask : mask << (8 - bit)
    }

    public func look(_ width: Int, _ order: OggBitOrder) -> UInt32? {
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

    public mutating func advance(_ width: Int) -> Bool {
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

public final class OggBitWriter {
    public let order: OggBitOrder
    private var cursor = BitCursor()
    public init(order: OggBitOrder = .leastSignificantFirst) {
        self.order = order
        cursor.initializeWriter()
    }
    deinit { cursor.clearWriter() }
    public var bitCount: Int { cursor.bitCount }
    public var byteCount: Int { cursor.byteCount }
    public var isValid: Bool { cursor.buffer != nil }
    public var bytes: [UInt8] { Array(UnsafeBufferPointer(start: cursor.buffer, count: byteCount)) }

    @discardableResult public func write(_ value: UInt32, bits: Int) -> Bool {
        cursor.write(value, bits, order)
        return isValid
    }

    @discardableResult public func copy(_ bytes: [UInt8], bits: Int) -> Bool {
        guard bits >= 0, bits / 8 + (bits % 8 == 0 ? 0 : 1) <= bytes.count else { return false }
        bytes.withUnsafeBufferPointer { cursor.copy($0.baseAddress, bits: bits, order: order) }
        return isValid
    }

    public func align() { cursor.write(0, (8 - cursor.bit) % 8, order) }
    @discardableResult public func truncate(to count: Int) -> Bool {
        guard isValid, (0...bitCount).contains(count) else { return false }
        cursor.truncate(count, order)
        return true
    }
    public func reset() {
        if isValid { cursor.truncate(0, order) } else { cursor.initializeWriter() }
    }
}

public struct OggBitReader: Sendable {
    public let order: OggBitOrder
    private let bytes: [UInt8]
    public private(set) var bitCount = 0
    public var byteCount: Int { (bitCount + 7) / 8 }

    public init(_ bytes: [UInt8], order: OggBitOrder = .leastSignificantFirst) {
        self.bytes = bytes
        self.order = order
    }

    private var cursor: BitCursor {
        var result = BitCursor()
        result.byte = bitCount / 8
        result.bit = bitCount % 8
        result.capacity = bytes.count
        return result
    }
    public func look(bits: Int) -> UInt32? {
        var cursor = self.cursor
        return bytes.withUnsafeBufferPointer {
            cursor.buffer = UnsafeMutablePointer(mutating: $0.baseAddress)
            return cursor.look(bits, order)
        }
    }
    @discardableResult public mutating func advance(bits: Int) -> Bool {
        var cursor = self.cursor
        let ok = cursor.advance(bits)
        bitCount = cursor.bitCount
        return ok
    }
    public mutating func read(bits: Int) -> UInt32? {
        let value = look(bits: bits)
        _ = advance(bits: value == nil ? -1 : bits)
        return value
    }
    public mutating func reset() { bitCount = 0 }
}
