// Port of the logical stream machinery in libogg 1.3.6 framing.c. See LICENSE.

struct StreamStorage {
    private struct Lace {
        let size: UInt8
        var granulePosition: Int64 = -1
        var isBeginning = false
        var isEnd = false
        var isGap = false
    }

    private var body: [UInt8] = []
    private var laces: [Lace] = []
    private var bodyOffset = 0
    private var laceOffset = 0
    // Index just past the last completed packet or gap in the decode queue.
    private var completeThrough = 0
    private var hasEmittedPage = false
    private var pageNumber = 0
    private var packetNumber: Int64 = 0

    var serialNumber: UInt32
    private(set) var isEnd = false

    init(serialNumber: UInt32) { self.serialNumber = serialNumber }

    mutating func reset() {
        body.removeAll(keepingCapacity: true)
        laces.removeAll(keepingCapacity: true)
        bodyOffset = 0
        laceOffset = 0
        completeThrough = 0
        hasEmittedPage = false
        isEnd = false
        pageNumber = -1
        packetNumber = 0
    }

    private mutating func prepareToAppend(bytes: Int, entries: Int) -> Bool {
        let pendingBytes = body.count - bodyOffset
        let pendingLaces = laces.count - laceOffset
        guard bytes <= Int.max - pendingBytes, entries <= Int.max - pendingLaces else { return false }
        if bodyOffset > 0, bodyOffset >= pendingBytes || bytes > Int.max - body.count {
            body.removeFirst(bodyOffset)
            bodyOffset = 0
        }
        if laceOffset > 0, laceOffset >= pendingLaces || entries > Int.max - laces.count {
            laces.removeFirst(laceOffset)
            completeThrough = max(0, completeThrough - laceOffset)
            laceOffset = 0
        }
        return true
    }

    mutating func submit(segments: [[UInt8]], granulePosition: Int64, isEnd: Bool) -> Bool {
        var count = 0
        for segment in segments {
            guard segment.count <= Int.max - count else { return false }
            count += segment.count
        }
        let fullLaces = count / 255
        guard prepareToAppend(bytes: count, entries: fullLaces + 1) else { return false }

        for segment in segments { body.append(contentsOf: segment) }
        let first = laces.count
        laces.append(contentsOf: repeatElement(Lace(size: 255), count: fullLaces))
        laces.append(Lace(size: UInt8(count % 255), granulePosition: granulePosition))
        laces[first].isBeginning = true
        if isEnd { self.isEnd = true }
        return true
    }

    mutating func emit(force: Bool, fill: Int) -> OggPage? {
        let limit = min(255, laces.count - laceOffset)
        guard limit > 0 else { return nil }
        if !force && hasEmittedPage && !isEnd && limit < 255 && body.count - bodyOffset <= fill {
            return nil
        }
        var segments = 0, length = 0, completed = 0
        var position: Int64 = hasEmittedPage ? -1 : 0
        var flush = force || !hasEmittedPage || isEnd
        var atPacketEnd = false
        while segments < limit {
            if hasEmittedPage && length > fill && atPacketEnd && completed >= 4 {
                flush = true
                break
            }
            let lace = laces[laceOffset + segments]
            length += Int(lace.size)
            segments += 1
            atPacketEnd = lace.size < 255
            if atPacketEnd {
                if !hasEmittedPage { break }
                completed += 1
                position = lace.granulePosition
            }
        }
        guard flush || segments == 255 else { return nil }

        var header = [UInt8](repeating: 0, count: 27 + segments)
        header.replaceSubrange(0..<4, with: PageFields.capturePattern)
        if !laces[laceOffset].isBeginning { header[5] |= 1 }
        if !hasEmittedPage { header[5] |= 2 }
        if isEnd && laceOffset + segments == laces.count { header[5] |= 4 }
        hasEmittedPage = true
        if pageNumber == -1 { pageNumber = 0 }
        PageFields.store(position, in: &header, at: 6)
        PageFields.store(serialNumber, in: &header, at: 14)
        PageFields.store(UInt32(truncatingIfNeeded: pageNumber), in: &header, at: 18)
        pageNumber &+= 1
        header[26] = UInt8(segments)
        for i in 0..<segments { header[27 + i] = laces[laceOffset + i].size }

        let range = bodyOffset..<(bodyOffset + length)
        let checksum = PageFields.checksum(header: header, headerRange: header.indices, body: body, bodyRange: range)
        PageFields.store(checksum, in: &header, at: 22)
        let payload = Array(body[range])
        laceOffset += segments
        bodyOffset += length
        return OggPage(validHeader: header, body: payload)
    }

    mutating func ingest(_ page: OggPage) -> Bool {
        let segments = page.header.dropFirst(27)
        guard page.version == 0, page.serialNumber == serialNumber,
              prepareToAppend(bytes: page.body.count, entries: segments.count + 1) else { return false }

        let sequence = Int(truncatingIfNeeded: page.sequenceNumber)
        if sequence != pageNumber {
            let unfinished = laces[completeThrough...].reduce(0) { $0 + Int($1.size) }
            body.removeLast(unfinished)
            laces.removeLast(laces.count - completeThrough)
            if pageNumber != -1 {
                laces.append(Lace(size: 0, isGap: true))
                completeThrough = laces.count
            }
        }

        var begins = page.isBeginning
        var segmentStart = segments.startIndex
        var payloadOffset = 0
        if page.isContinued && (laceOffset == laces.count || laces.last?.size != 255) {
            begins = false
            while segmentStart < segments.endIndex {
                let size = segments[segmentStart]
                segmentStart += 1
                payloadOffset += Int(size)
                if size < 255 { break }
            }
        }
        body.append(contentsOf: page.body.dropFirst(payloadOffset))
        var lastEnd: Int?
        for size in segments[segmentStart...] {
            laces.append(Lace(size: size, isBeginning: begins))
            begins = false
            if size < 255 {
                lastEnd = laces.count - 1
                completeThrough = laces.count
            }
        }
        if let lastEnd { laces[lastEnd].granulePosition = page.granulePosition }
        if page.isEnd {
            isEnd = true
            if laces.count > laceOffset { laces[laces.count - 1].isEnd = true }
        }
        pageNumber = sequence &+ 1
        return true
    }

    mutating func packet(advance: Bool) -> OggPacketResult {
        guard laceOffset < completeThrough else { return .needMoreData }
        let first = laces[laceOffset]
        if first.isGap {
            laceOffset += 1
            packetNumber &+= 1
            return .gap
        }

        var index = laceOffset
        var length = 0
        var ended = false
        let last: Lace
        while true {
            let lace = laces[index]
            length += Int(lace.size)
            ended = ended || lace.isEnd
            index += 1
            if lace.size < 255 {
                last = lace
                break
            }
        }
        let payload = Array(body[bodyOffset..<(bodyOffset + length)])
        let result = OggPacket(payload, granulePosition: last.granulePosition, number: packetNumber,
                               isBeginning: first.isBeginning, isEnd: ended)
        if advance {
            bodyOffset += length
            laceOffset = index
            packetNumber &+= 1
        }
        return .packet(result)
    }
}
