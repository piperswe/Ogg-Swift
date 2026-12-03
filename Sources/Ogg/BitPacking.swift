// Port of Xiph.Org libogg 1.3.6 bitwise.c. See LICENSE.

public enum OggBitOrder: Sendable, CaseIterable {
    case leastSignificantFirst, mostSignificantFirst
}

public final class OggBitWriter {
    private struct WordBytes: RandomAccessCollection {
        let word: UInt64
        let endIndex: Int
        var startIndex: Int { 0 }

        subscript(index: Int) -> UInt8 {
            precondition(index >= 0 && index < endIndex)
            return UInt8(truncatingIfNeeded: word >> (index * 8))
        }
    }

    private struct WordPairBytes: RandomAccessCollection {
        let first: UInt64
        let second: UInt64
        var startIndex: Int { 0 }
        var endIndex: Int { 16 }

        subscript(index: Int) -> UInt8 {
            precondition(index >= 0 && index < 16)
            let word = index < 8 ? first : second
            return UInt8(truncatingIfNeeded: word >> ((index & 7) * 8))
        }
    }

    public let order: OggBitOrder
    // Storage holds complete words and may also hold the last snapshot's tail.
    // The pending word has the stream's bit order and is padded with zeros.
    private var storage: [UInt8] = []
    private var pending: UInt64 = 0
    private var snapshotBits = 0
    private var writtenBits = 0
    private var valid = true

    public init(order: OggBitOrder = .leastSignificantFirst) { self.order = order }
    public var bitCount: Int { writtenBits }
    public var byteCount: Int { writtenBits / 8 + (writtenBits & 7 == 0 ? 0 : 1) }
    public var isValid: Bool { valid }
    public var bytes: [UInt8] {
        let fullBytes = writtenBits / 64 * 8
        let tail = byteCount - fullBytes
        if tail > 0 && snapshotBits != writtenBits {
            let word = order == .leastSignificantFirst ? pending : pending.byteSwapped
            storage.replaceSubrange(fullBytes..., with: WordBytes(word: word, endIndex: tail))
            snapshotBits = writtenBits
        }
        return storage
    }

    private func invalidate() {
        storage.removeAll()
        pending = 0
        snapshotBits = 0
        writtenBits = 0
        valid = false
    }

    @inline(__always)
    private func writeBits(_ value: UInt32, width: Int) {
        guard width > 0 else { return }
        let bit = writtenBits & 63
        let end = bit + width
        let masked = UInt64(value) & ((1 << width) - 1)
        let lsb = order == .leastSignificantFirst
        if end < 64 {
            pending |= lsb ? masked << bit : masked << (64 - end)
        } else {
            let word: UInt64
            if lsb {
                word = pending | (masked << bit)
                pending = masked >> (64 - bit)
            } else {
                word = (pending | (masked >> (end - 64))).byteSwapped
                pending = masked << (128 - end)
            }
            let fullBytes = writtenBits / 64 * 8
            let bytes = WordBytes(word: word, endIndex: 8)
            if storage.count == fullBytes {
                storage.append(contentsOf: bytes)
            } else {
                storage.replaceSubrange(fullBytes..., with: bytes)
            }
        }
        writtenBits += width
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

    private static func loadLittleEndianWord(_ bytes: [UInt8], at start: Int) -> UInt64 {
        let low = UInt64(bytes[start])
            | UInt64(bytes[start &+ 1]) << 8
            | UInt64(bytes[start &+ 2]) << 16
            | UInt64(bytes[start &+ 3]) << 24
        let high = UInt64(bytes[start &+ 4])
            | UInt64(bytes[start &+ 5]) << 8
            | UInt64(bytes[start &+ 6]) << 16
            | UInt64(bytes[start &+ 7]) << 24
        return low | high << 32
    }

    private static func appendUnalignedWords(_ input: [UInt8], count: Int, bit: Int,
                                             order: OggBitOrder, pending: UInt64,
                                             to output: inout [UInt8]) -> UInt64 {
        var carry = pending
        var offset = 0
        let remainingBits = 64 - bit
        while offset < count {
            let first = loadLittleEndianWord(input, at: offset)
            let second = loadLittleEndianWord(input, at: offset &+ 8)
            if order == .leastSignificantFirst {
                let low = carry | (first << bit)
                let high = (first >> remainingBits) | (second << bit)
                output.append(contentsOf: WordPairBytes(first: low, second: high))
                carry = second >> remainingBits
            } else {
                let a = first.byteSwapped
                let b = second.byteSwapped
                let low = carry | (a >> bit)
                let high = (a << remainingBits) | (b >> bit)
                output.append(contentsOf: WordPairBytes(first: low.byteSwapped, second: high.byteSwapped))
                carry = b << remainingBits
            }
            offset &+= 16
        }
        return carry
    }

    @discardableResult public func copy(_ bytes: [UInt8], bits: Int) -> Bool {
        guard valid, bits >= 0,
              bits / 8 + (bits & 7 == 0 ? 0 : 1) <= bytes.count else { return false }
        guard bits <= Int.max - writtenBits else {
            invalidate()
            return false
        }

        let whole = bits / 8
        var consumed = 0
        if writtenBits & 7 == 0 {
            // Fill the partial word before copying whole words in byte order.
            let pendingBytes = (writtenBits & 63) / 8
            let leading = min(whole, (8 - pendingBytes) % 8)
            for byte in bytes.prefix(leading) { writeBits(UInt32(byte), width: 8) }
            let completeBytes = (whole - leading) / 8 * 8
            consumed = leading + completeBytes
            if completeBytes > 0 {
                storage.append(contentsOf: bytes[leading..<consumed])
                writtenBits += completeBytes * 8
            }
        } else if whole >= 16 {
            consumed = whole / 16 * 16
            let fullBytes = writtenBits / 64 * 8
            // A snapshot may have materialized the current partial word.
            if storage.count > fullBytes {
                storage.removeLast(storage.count - fullBytes)
            }
            if fullBytes == 0 { storage.reserveCapacity(consumed) }
            pending = Self.appendUnalignedWords(bytes, count: consumed, bit: writtenBits & 63,
                                                order: order, pending: pending, to: &storage)
            writtenBits += consumed * 8
        }
        for byte in bytes[consumed..<whole] { writeBits(UInt32(byte), width: 8) }
        let tail = bits & 7
        if tail > 0 {
            let shift = order == .mostSignificantFirst ? 8 - tail : 0
            writeBits(UInt32(bytes[whole]) >> shift, width: tail)
        }
        return true
    }

    public func align() { write(0, bits: (8 - (writtenBits & 7)) & 7) }

    @discardableResult public func truncate(to count: Int) -> Bool {
        guard valid, (0...writtenBits).contains(count) else { return false }
        let bit = count & 63
        let fullBytes = (count / 64) * 8
        let lsb = order == .leastSignificantFirst
        if fullBytes < writtenBits / 64 * 8 {
            var word: UInt64 = 0
            for i in 0..<((bit + 7) / 8) {
                word |= UInt64(storage[fullBytes + i]) << (i * 8)
            }
            pending = lsb ? word : word.byteSwapped
        }
        if fullBytes < storage.count {
            storage.removeLast(storage.count - fullBytes)
        }
        if bit == 0 {
            pending = 0
        } else {
            pending &= lsb ? UInt64.max >> (64 - bit) : UInt64.max << (64 - bit)
        }
        snapshotBits = 0
        writtenBits = count
        return true
    }

    public func reset() {
        storage.removeAll(keepingCapacity: true)
        pending = 0
        snapshotBits = 0
        writtenBits = 0
        valid = true
    }
}

public struct OggBitReader: Sendable {
    public let order: OggBitOrder
    @usableFromInline let bytes: [UInt8]
    @usableFromInline let bitLimit: Int
    @usableFromInline var failed = false
    @usableFromInline var position = 0
    public var bitCount: Int { position }
    public var byteCount: Int { (position >> 3) + ((position & 7) == 0 ? 0 : 1) }

    public init(_ bytes: [UInt8], order: OggBitOrder = .leastSignificantFirst) {
        self.bytes = bytes
        bitLimit = bytes.count <= Int.max / 8 ? bytes.count * 8 : Int.max
        self.order = order
    }

    @inlinable func endPosition(after width: Int) -> Int? {
        guard !failed, width >= 0 else { return nil }
        let (end, overflow) = position.addingReportingOverflow(width)
        return !overflow && end <= bitLimit ? end : nil
    }

    @inlinable func extract(bits: Int, through end: Int) -> UInt32 {
        guard bits > 0 else { return 0 }
        let first = (position >> 3)
        let extra = ((end - 1) >> 3) - first
        var word = UInt64(bytes[first])
        if extra > 0 { word |= UInt64(bytes[first + 1]) << 8 }
        if extra > 1 { word |= UInt64(bytes[first + 2]) << 16 }
        if extra > 2 { word |= UInt64(bytes[first + 3]) << 24 }
        if extra > 3 { word |= UInt64(bytes[first + 4]) << 32 }

        let bit = (position & 7)
        let value = order == .leastSignificantFirst
            ? word >> bit
            : word.byteSwapped >> (64 - bit - bits)
        return UInt32(truncatingIfNeeded: value & ((1 << bits) - 1))
    }

    @inlinable public func look(bits: Int) -> UInt32? {
        guard (0...32).contains(bits), let end = endPosition(after: bits) else { return nil }
        return extract(bits: bits, through: end)
    }

    @inlinable mutating func fail() {
        failed = true
        position = bytes.count <= (Int.max - 1) / 8 ? bytes.count * 8 + 1 : Int.max
    }

    @discardableResult public mutating func advance(bits: Int) -> Bool {
        guard let end = endPosition(after: bits) else {
            fail()
            return false
        }
        position = end
        return true
    }

    @inlinable public mutating func read(bits: Int) -> UInt32? {
        guard (0...32).contains(bits), let end = endPosition(after: bits) else {
            fail()
            return nil
        }
        let value = extract(bits: bits, through: end)
        position = end
        return value
    }

    public mutating func reset() {
        failed = false
        position = 0
    }
}
