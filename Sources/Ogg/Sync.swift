// Port of the incremental synchronizer in libogg 1.3.6 framing.c. See LICENSE.

public enum OggPageSeekResult: Equatable, Sendable {
    case page(OggPage), skipped(Int), needMoreData
}
public enum OggPageResult: Equatable, Sendable {
    case page(OggPage), lostSync, needMoreData
}

public final class OggSync {
    private var data: [UInt8] = []
    private var readOffset = 0
    private var bufferLimit = 0
    private var unsynced = false
    private var headerBytes = 0
    private var bodyBytes = 0

    public let verifyChecksum: Bool
    public init(verifyChecksum: Bool = true) { self.verifyChecksum = verifyChecksum }

    public func reset() {
        data.removeAll(keepingCapacity: true)
        readOffset = 0
        unsynced = false
        headerBytes = 0
        bodyBytes = 0
    }

    @discardableResult public func append(_ bytes: [UInt8]) -> Bool {
        guard !bytes.isEmpty else { return true }
        guard prepareToAppend(count: bytes.count) else { return false }
        data.append(contentsOf: bytes)
        return true
    }

    @discardableResult public func append<C: Collection>(_ bytes: C) -> Bool where C.Element == UInt8 {
        guard !bytes.isEmpty else { return true }
        guard prepareToAppend(count: bytes.count) else { return false }
        data.append(contentsOf: bytes)
        return true
    }

    private func prepareToAppend(count: Int) -> Bool {
        let pending = data.count - readOffset
        // Preserve libogg's signed 32-bit buffer size and its growth allowance.
        if count > bufferLimit - pending {
            guard count <= Int(Int32.max) - 4096 - pending else {
                reset()
                data = []
                bufferLimit = 0
                return false
            }
            bufferLimit = pending + count + 4096
        }
        if readOffset > 0, readOffset >= pending || count > Int.max - data.count {
            data.removeFirst(readOffset)
            readOffset = 0
        }
        return true
    }

    private static func firstCaptureByte(in bytes: [UInt8], from start: Int) -> Int {
        let captureByte = PageFields.capturePattern[0]
        var index = start
        let end = bytes.count
        if end - index >= 32 {
            let needle = SIMD16<UInt8>(repeating: captureByte)
            while index <= end - 16 {
                let block = SIMD16(
                    bytes[index], bytes[index &+ 1], bytes[index &+ 2], bytes[index &+ 3],
                    bytes[index &+ 4], bytes[index &+ 5], bytes[index &+ 6], bytes[index &+ 7],
                    bytes[index &+ 8], bytes[index &+ 9], bytes[index &+ 10], bytes[index &+ 11],
                    bytes[index &+ 12], bytes[index &+ 13], bytes[index &+ 14], bytes[index &+ 15]
                )
                if any(block .== needle) { break }
                index &+= 16
            }
        }
        return bytes[index...].firstIndex(of: captureByte) ?? end
    }

    private func skip() -> OggPageSeekResult {
        let start = readOffset
        readOffset = Self.firstCaptureByte(in: data, from: start + 1)
        headerBytes = 0
        bodyBytes = 0
        return .skipped(readOffset - start)
    }

    public func seekPage() -> OggPageSeekResult {
        let data = data
        let available = data.count - readOffset
        guard available >= 27 else { return .needMoreData }
        if headerBytes == 0 {
            guard PageFields.hasCapturePattern(data, at: readOffset) else { return skip() }
            let length = 27 + Int(data[readOffset + 26])
            guard available >= length else { return .needMoreData }
            headerBytes = length
            bodyBytes = PageFields.bodyLength(data, segments: (readOffset + 27)..<(readOffset + length))
        }

        let length = headerBytes + bodyBytes
        guard available >= length else { return .needMoreData }
        let bodyStart = readOffset + headerBytes
        let end = readOffset + length
        let header = data[readOffset..<bodyStart]
        let body = data[bodyStart..<end]
        if verifyChecksum {
            let crc = PageFields.checksum(header: data, headerRange: readOffset..<bodyStart,
                                          body: data, bodyRange: bodyStart..<end)
            guard PageFields.integer(UInt32.self, header, at: 22) == crc else { return skip() }
        }
        readOffset = end
        unsynced = false
        headerBytes = 0
        bodyBytes = 0
        return .page(OggPage(validHeader: Array(header), body: Array(body)))
    }

    public func nextPage() -> OggPageResult {
        while true {
            switch seekPage() {
            case .page(let page): return .page(page)
            case .needMoreData: return .needMoreData
            case .skipped:
                if !unsynced {
                    unsynced = true
                    return .lostSync
                }
            }
        }
    }
}
