public enum OggPacketResult: Equatable, Sendable {
    case packet(OggPacket), gap, needMoreData
}

public final class OggStreamEncoder {
    private var storage: StreamStorage
    public var serialNumber: UInt32 { storage.serialNumber }
    public var isEnd: Bool { storage.isEnd }

    public init(serialNumber: UInt32) { storage = StreamStorage(serialNumber: serialNumber) }

    public func reset(serialNumber: UInt32? = nil) {
        storage.reset()
        if let serialNumber { storage.serialNumber = serialNumber }
    }

    @discardableResult public func submit(_ packet: OggPacket) -> Bool {
        submit(segments: [packet.bytes], granulePosition: packet.granulePosition, isEnd: packet.isEnd)
    }

    @discardableResult public func submit(segments: [[UInt8]], granulePosition: Int64, isEnd: Bool = false) -> Bool {
        storage.submit(segments: segments, granulePosition: granulePosition, isEnd: isEnd)
    }

    public func nextPage(force: Bool = false, fill: Int = 4096) -> OggPage? {
        storage.emit(force: force, fill: fill)
    }
}

public final class OggStreamDecoder {
    private var storage: StreamStorage
    public var serialNumber: UInt32 { storage.serialNumber }
    public var isEnd: Bool { storage.isEnd }

    public init(serialNumber: UInt32) { storage = StreamStorage(serialNumber: serialNumber) }

    public func reset(serialNumber: UInt32? = nil) {
        storage.reset()
        if let serialNumber { storage.serialNumber = serialNumber }
    }

    @discardableResult public func submit(_ page: OggPage) -> Bool { storage.ingest(page) }
    public func nextPacket() -> OggPacketResult { storage.packet(advance: true) }

    /// Leaves a complete packet queued. As in libogg, observing a gap consumes its marker.
    public func peekPacket() -> OggPacketResult { storage.packet(advance: false) }
}
