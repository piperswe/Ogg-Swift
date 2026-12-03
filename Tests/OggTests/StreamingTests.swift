import Ogg
import XCTest

final class StreamingTests: XCTestCase {
    func testSegmentedInputCustomFillAndForcedFlush() throws {
        let a = OggStreamEncoder(serialNumber: .max), b = OggStreamEncoder(serialNumber: .max)
        let chunk = [UInt8](repeating: 219, count: 255)
        for i in 0..<11 {
            let segments: [[UInt8]] = [[], chunk, [UInt8(i)], []]
            let packet = OggPacket(segments.flatMap { $0 }, granulePosition: Int64(i), isEnd: i == 10)
            XCTAssertTrue(a.submit(packet))
            XCTAssertTrue(b.submit(segments: segments, granulePosition: Int64(i), isEnd: i == 10))
            let page = a.nextPage(fill: 1)
            XCTAssertEqual(page, b.nextPage(fill: 1))
            switch i {
            case 0: XCTAssertTrue(try XCTUnwrap(page).isBeginning)
            case 5, 10: XCTAssertEqual(try XCTUnwrap(page).packetCount, 4)
            default: XCTAssertNil(page)
            }
            if i == 5 {
                let forced = try XCTUnwrap(a.nextPage(force: true, fill: 1))
                XCTAssertEqual(forced, b.nextPage(force: true, fill: 1))
                XCTAssertEqual(forced.packetCount, 1)
            }
        }
        XCTAssertTrue(try XCTUnwrap(a.nextPage()).isEnd)
    }

    func testInterleavedStreamsAndOwnedResults() throws {
        let serials: [UInt32] = [0x01234567, 0xfedcba98]
        let writers = serials.map(OggStreamEncoder.init)
        let readers = serials.map(OggStreamDecoder.init)
        let sync = OggSync()
        var pages: [OggPage] = [], packets: [OggPacket] = []
        for index in 0..<8 {
            let i = index % 2
            writers[i].submit(OggPacket([UInt8(index)], granulePosition: Int64(index), isEnd: index >= 6))
            let page = try XCTUnwrap(writers[i].nextPage(force: true))
            for byte in page.bytes { sync.append([byte]) }
            guard case .page(let recovered) = sync.nextPage() else { XCTFail(); return }
            pages.append(recovered)
            XCTAssertFalse(readers[1 - i].submit(recovered))
            XCTAssertTrue(readers[i].submit(recovered))
            guard case .packet(let packet) = readers[i].nextPacket() else { XCTFail(); return }
            packets.append(packet)
        }
        for i in 0..<2 {
            writers[i].reset(serialNumber: 42)
            readers[i].reset(serialNumber: 42)
        }
        sync.reset()
        for i in pages.indices {
            XCTAssertEqual(pages[i].serialNumber, serials[i % 2])
            XCTAssertEqual(pages[i].sequenceNumber, UInt32(i / 2))
            XCTAssertEqual(pages[i].body, [UInt8(i)])
            XCTAssertEqual(packets[i].bytes, [UInt8(i)])
            XCTAssertEqual(packets[i].number, Int64(i / 2))
        }
    }

    func testCRCPolicyAndExactSkipCounts() throws {
        let encoder = OggStreamEncoder(serialNumber: 99)
        encoder.submit(OggPacket([1, 2, 3], isEnd: true))
        let good = try XCTUnwrap(encoder.nextPage())
        var header = good.header
        header[22] ^= 128
        let bad = try XCTUnwrap(OggPage(header: header, body: good.body))
        for verify in [true, false] {
            let sync = OggSync(verifyChecksum: verify)
            sync.append(bad.bytes.dropLast())
            XCTAssertEqual(sync.seekPage(), .needMoreData)
            sync.append(bad.bytes.suffix(1))
            sync.append(good.bytes)
            XCTAssertEqual(sync.seekPage(), verify ? .skipped(bad.bytes.count) : .page(bad))
            XCTAssertEqual(sync.seekPage(), .page(good))
            XCTAssertEqual(sync.seekPage(), .needMoreData)
        }
        let sync = OggSync()
        sync.append([1, 2, 79, 1, 79] + good.bytes)
        XCTAssertEqual(sync.seekPage(), .skipped(2))
        XCTAssertEqual(sync.seekPage(), .skipped(2))
        XCTAssertEqual(sync.seekPage(), .skipped(1))
        XCTAssertEqual(sync.seekPage(), .page(good))
        XCTAssertNil(OggPage(header: good.header, body: []))
    }

    func testRecaptureAndLargeSegmentTablesAcrossVectorBoundaries() throws {
        var prefix = [UInt8](repeating: 0, count: 50)
        prefix[16] = 79
        prefix[33] = 79

        for segments in [63, 64, 65, 255] {
            let count = segments * 255 - (segments == 255 ? 0 : 1)
            let encoder = OggStreamEncoder(serialNumber: 7)
            XCTAssertTrue(encoder.submit(OggPacket([UInt8](repeating: 7, count: count), isEnd: true)))
            let page = try XCTUnwrap(encoder.nextPage())
            XCTAssertEqual(page.header.count, 27 + segments)
            XCTAssertEqual(page.body.count, count)
            XCTAssertEqual(OggPage(header: page.header, body: page.body), page)
            XCTAssertNil(OggPage(header: page.header, body: Array(page.body.dropLast())))

            let sync = OggSync()
            XCTAssertTrue(sync.append(prefix + page.bytes.dropLast()))
            XCTAssertEqual(sync.seekPage(), .skipped(16))
            XCTAssertEqual(sync.seekPage(), .skipped(17))
            XCTAssertEqual(sync.seekPage(), .skipped(17))
            XCTAssertEqual(sync.seekPage(), .needMoreData)
            XCTAssertTrue(sync.append(page.body.suffix(1)))
            XCTAssertEqual(sync.seekPage(), .page(page))
            XCTAssertEqual(sync.seekPage(), .needMoreData)
        }
    }

    func testDroppedMiddleOfPacketAndGapPeek() throws {
        let encoder = OggStreamEncoder(serialNumber: 8)
        let decoder = OggStreamDecoder(serialNumber: 8)
        encoder.submit(OggPacket([42]))
        XCTAssertTrue(decoder.submit(try XCTUnwrap(encoder.nextPage())))
        guard case .packet = decoder.nextPacket() else { XCTFail(); return }

        // Three pages carry the same packet. Losing the middle one requires
        // rolling back buffered bytes and discarding the orphaned continuation.
        encoder.submit(OggPacket(Array(repeating: 3, count: 2 * 65025 + 1)))
        encoder.submit(OggPacket([7], granulePosition: Int64.max, isEnd: true))
        let start = try XCTUnwrap(encoder.nextPage())
        let dropped = try XCTUnwrap(encoder.nextPage())
        let last = try XCTUnwrap(encoder.nextPage())
        XCTAssertEqual(start.packetCount, 0)
        XCTAssertTrue(dropped.isContinued)
        XCTAssertTrue(decoder.submit(start))
        XCTAssertEqual(decoder.peekPacket(), .needMoreData)
        XCTAssertTrue(decoder.submit(last))
        XCTAssertEqual(decoder.peekPacket(), .gap)
        let expected = OggPacket([7], granulePosition: .max, number: 2, isEnd: true)
        XCTAssertEqual(decoder.peekPacket(), .packet(expected))
        XCTAssertEqual(decoder.nextPacket(), .packet(expected))
        XCTAssertEqual(decoder.nextPacket(), .needMoreData)
    }

    func testFragmentedNoncontiguousInput() throws {
        struct Fragment: Collection {
            let bytes: ArraySlice<UInt8>
            var startIndex: Int { bytes.startIndex }
            var endIndex: Int { bytes.endIndex }
            func index(after i: Int) -> Int { bytes.index(after: i) }
            subscript(i: Int) -> UInt8 { bytes[i] }
        }

        let encoder = OggStreamEncoder(serialNumber: 42)
        XCTAssertTrue(encoder.submit(OggPacket([UInt8](repeating: 1, count: 512))))
        let first = try XCTUnwrap(encoder.nextPage())
        XCTAssertTrue(encoder.submit(OggPacket([UInt8](repeating: 2, count: 777), isEnd: true)))
        let second = try XCTUnwrap(encoder.nextPage())

        let input = [UInt8(0)] + first.bytes + second.bytes
        let secondStart = 1 + first.bytes.count
        let split = secondStart + second.header.count + 8
        let sync = OggSync()
        XCTAssertTrue(sync.append(Fragment(bytes: input[1..<split])))
        XCTAssertEqual(sync.seekPage(), .page(first))
        XCTAssertEqual(sync.seekPage(), .needMoreData)
        for start in stride(from: split, to: input.count, by: 7) {
            XCTAssertTrue(sync.append(Fragment(bytes: input[start..<min(start + 7, input.count)])))
        }
        XCTAssertEqual(sync.seekPage(), .page(second))
        XCTAssertEqual(sync.seekPage(), .needMoreData)
    }

    func testLongStreamAcrossBufferCompaction() {
        let encoder = OggStreamEncoder(serialNumber: 42)
        let decoder = OggStreamDecoder(serialNumber: 42)
        let lengths = [0, 255, 9, 1020, 65_026, 505, 0, 128]
        let inputs = (0..<96).map { index in
            [UInt8](repeating: UInt8(index), count: lengths[index % lengths.count])
        }
        var decoded: [OggPacket] = []

        func drainPackets(limit: Int) {
            for _ in 0..<limit {
                switch decoder.nextPacket() {
                case .packet(let packet): decoded.append(packet)
                case .needMoreData: return
                case .gap: XCTFail("Unexpected packet gap")
                }
            }
        }

        for batch in 0..<12 {
            for index in (batch * 8)..<((batch + 1) * 8) {
                XCTAssertTrue(encoder.submit(OggPacket(inputs[index], granulePosition: Int64(index),
                                                       isEnd: index == inputs.count - 1)))
            }
            for _ in 0..<3 {
                guard let page = encoder.nextPage(force: true, fill: 512) else { break }
                XCTAssertTrue(decoder.submit(page))
            }
            drainPackets(limit: 7)
        }
        while let page = encoder.nextPage(force: true, fill: 512) {
            XCTAssertTrue(decoder.submit(page))
            drainPackets(limit: inputs.count)
        }
        drainPackets(limit: inputs.count)
        XCTAssertEqual(decoded.map(\.bytes), inputs)
        XCTAssertEqual(decoded.map(\.number), inputs.indices.map(Int64.init))
        XCTAssertEqual(decoded.filter(\.isBeginning).count, 1)
        XCTAssertEqual(decoded.filter(\.isEnd).count, 1)
        XCTAssertEqual(decoded.last?.isEnd, true)
        XCTAssertEqual(decoded.last?.granulePosition, Int64(inputs.count - 1))
        XCTAssertTrue(decoder.isEnd)
        XCTAssertEqual(decoder.nextPacket(), .needMoreData)
    }
}
