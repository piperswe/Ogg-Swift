public enum OggPacketResult: Equatable, Sendable {
    case packet(OggPacket), gap, needMoreData
}

public final class OggStreamEncoder {
    private var storage = StreamStorage()
    private var header = [UInt8](repeating: 0, count: 282)
    public var serialNumber: UInt32 { UInt32(truncatingIfNeeded: storage.serial) }
    public var isEnd: Bool { storage.eos }

    public init(serialNumber: UInt32) {
        guard storage.initialize(serial: Int(Int32(bitPattern: serialNumber))) else {
            fatalError("Could not allocate Ogg stream buffers")
        }
    }
    deinit { storage.clear() }

    public func reset(serialNumber: UInt32? = nil) {
        storage.reset()
        if let serialNumber { storage.serial = Int(Int32(bitPattern: serialNumber)) }
    }

    @discardableResult public func submit(_ packet: OggPacket) -> Bool {
        submit(segments: [packet.bytes], granulePosition: packet.granulePosition, isEnd: packet.isEnd)
    }

    @discardableResult public func submit(segments: [[UInt8]], granulePosition: Int64, isEnd: Bool = false) -> Bool {
        var count = 0
        for segment in segments {
            guard segment.count <= Int.max - count else { return false }
            count += segment.count
        }
        return storage.submit(count: count, granulePosition: granulePosition, end: isEnd) { destination in
            var offset = 0
            for segment in segments where !segment.isEmpty {
                segment.withUnsafeBufferPointer {
                    (destination + offset).update(from: $0.baseAddress!, count: $0.count)
                }
                offset += segment.count
            }
        }
    }

    public func nextPage(force: Bool = false, fill: Int = 4096) -> OggPage? {
        guard let body = storage.emit(header: &header, force: force, fill: fill) else { return nil }
        return OggPage(validHeader: Array(header.prefix(storage.headerFill)), body: Array(body))
    }
}

public final class OggStreamDecoder {
    private var storage = StreamStorage()
    public var serialNumber: UInt32 { UInt32(truncatingIfNeeded: storage.serial) }
    public var isEnd: Bool { storage.eos }

    public init(serialNumber: UInt32) {
        guard storage.initialize(serial: Int(Int32(bitPattern: serialNumber))) else {
            fatalError("Could not allocate Ogg stream buffers")
        }
    }
    deinit { storage.clear() }

    public func reset(serialNumber: UInt32? = nil) {
        storage.reset()
        if let serialNumber { storage.serial = Int(Int32(bitPattern: serialNumber)) }
    }

    @discardableResult public func submit(_ page: OggPage) -> Bool {
        page.header.withUnsafeBufferPointer { header in
            page.body.withUnsafeBufferPointer { storage.ingest(header: header, payload: $0) }
        }
    }
    private func retrieve(advance: Bool) -> OggPacketResult {
        var result = OggPacketResult.needMoreData
        let status = storage.packet(advance: advance) { bytes, position, number, begin, end in
            result = .packet(OggPacket(Array(bytes), granulePosition: position, number: number,
                                       isBeginning: begin != 0, isEnd: end != 0))
        }
        return status < 0 ? .gap : result
    }
    public func nextPacket() -> OggPacketResult { retrieve(advance: true) }

    /// Leaves a complete packet queued. As in libogg, observing a gap consumes its marker.
    public func peekPacket() -> OggPacketResult { retrieve(advance: false) }
}
