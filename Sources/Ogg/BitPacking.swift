// Port of Xiph.Org libogg 1.3.6 bitwise.c. See LICENSE.

public enum OggBitOrder: Sendable, CaseIterable {
    case leastSignificantFirst, mostSignificantFirst
}

public final class OggBitWriter {
    public let order: OggBitOrder
    private var storage: [UInt8] = []
    private var writtenBits = 0
    private var valid = true

    public init(order: OggBitOrder = .leastSignificantFirst) { self.order = order }
    public var bitCount: Int { writtenBits }
    public var byteCount: Int { storage.count }
    public var isValid: Bool { valid }
    public var bytes: [UInt8] { storage }

    private func invalidate() {
        storage.removeAll()
        writtenBits = 0
        valid = false
    }

    private func writeBits(_ value: UInt32, width: Int) {
        var remaining = width
        while remaining > 0 {
            let bit = writtenBits % 8
            if bit == 0 { storage.append(0) }
            let take = min(8 - bit, remaining)
            let lsb = order == .leastSignificantFirst
            let shift = lsb ? width - remaining : remaining - take
            let part = UInt8(truncatingIfNeeded: value >> shift) & UInt8((1 << take) - 1)
            storage[writtenBits / 8] |= part << (lsb ? bit : 8 - bit - take)
            remaining -= take
            writtenBits += take
        }
    }

    @discardableResult public func write(_ value: UInt32, bits: Int) -> Bool {
        guard valid else { return false }
        guard (0...32).contains(bits), bits <= Int.max - writtenBits else {
            invalidate()
            return false
        }
        writeBits(value, width: bits)
        return true
    }

    @discardableResult public func copy(_ bytes: [UInt8], bits: Int) -> Bool {
        guard valid, bits >= 0,
              bits / 8 + (bits % 8 == 0 ? 0 : 1) <= bytes.count else { return false }
        guard bits <= Int.max - writtenBits else {
            invalidate()
            return false
        }

        let whole = bits / 8
        if writtenBits % 8 == 0 {
            storage.append(contentsOf: bytes.prefix(whole))
            writtenBits += whole * 8
        } else {
            for byte in bytes.prefix(whole) { writeBits(UInt32(byte), width: 8) }
        }
        let tail = bits % 8
        if tail > 0 {
            let shift = order == .mostSignificantFirst ? 8 - tail : 0
            writeBits(UInt32(bytes[whole]) >> shift, width: tail)
        }
        return true
    }

    public func align() { write(0, bits: (8 - writtenBits % 8) % 8) }

    @discardableResult public func truncate(to count: Int) -> Bool {
        guard valid, (0...writtenBits).contains(count) else { return false }
        let bit = count % 8
        let bytes = count / 8 + (bit == 0 ? 0 : 1)
        if bytes < storage.count { storage.removeLast(storage.count - bytes) }
        if bit > 0 {
            let mask = UInt8((1 << bit) - 1)
            storage[bytes - 1] &= order == .leastSignificantFirst ? mask : mask << (8 - bit)
        }
        writtenBits = count
        return true
    }

    public func reset() {
        storage.removeAll(keepingCapacity: true)
        writtenBits = 0
        valid = true
    }
}

public struct OggBitReader: Sendable {
    public let order: OggBitOrder
    private let bytes: [UInt8]
    private var failed = false
    public private(set) var bitCount = 0
    public var byteCount: Int { bitCount / 8 + (bitCount % 8 == 0 ? 0 : 1) }

    public init(_ bytes: [UInt8], order: OggBitOrder = .leastSignificantFirst) {
        self.bytes = bytes
        self.order = order
    }

    private func endPosition(after width: Int) -> Int? {
        guard !failed, width >= 0, width <= Int.max - bitCount else { return nil }
        let end = bitCount + width
        let endByte = end / 8 + (end % 8 == 0 ? 0 : 1)
        return endByte <= bytes.count ? end : nil
    }

    public func look(bits: Int) -> UInt32? {
        guard (0...32).contains(bits), endPosition(after: bits) != nil else { return nil }
        var result: UInt32 = 0
        var consumed = 0
        while consumed < bits {
            let offset = bitCount + consumed
            let inByte = offset % 8
            let take = min(8 - inByte, bits - consumed)
            let lsb = order == .leastSignificantFirst
            let part = bytes[offset / 8] >> (lsb ? inByte : 8 - inByte - take)
            result |= UInt32(part & UInt8((1 << take) - 1)) << (lsb ? consumed : bits - consumed - take)
            consumed += take
        }
        return result
    }

    @discardableResult public mutating func advance(bits: Int) -> Bool {
        guard let end = endPosition(after: bits) else {
            failed = true
            bitCount = bytes.count <= (Int.max - 1) / 8 ? bytes.count * 8 + 1 : Int.max
            return false
        }
        bitCount = end
        return true
    }

    public mutating func read(bits: Int) -> UInt32? {
        let value = look(bits: bits)
        advance(bits: value == nil ? -1 : bits)
        return value
    }

    public mutating func reset() {
        failed = false
        bitCount = 0
    }
}
