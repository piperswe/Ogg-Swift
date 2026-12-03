// Swift port of the libogg 1.3.6 framing self-test. See LICENSE.
import Ogg
import XCTest

final class FramingTests: XCTestCase {
    private let serial: UInt32 = 0x04030201
    private let lengths = [0, 1, 1, 98, 4079, 1, 1, 2954, 2057, 76, 34, 912, 0, 234, 1000, 1000, 1000, 300]

    private func bytes(_ index: Int, _ length: Int) -> [UInt8] {
        (0..<length).map { UInt8(truncatingIfNeeded: index + $0) }
    }

    func testOriginalPacketAndPageVectors() {
        let encoder = OggStreamEncoder(serialNumber: serial)
        let decoder = OggStreamDecoder(serialNumber: serial)
        let sync = OggSync()
        for scenario in FramingVectors.scenarios {
            encoder.reset()
            decoder.reset()
            sync.reset()
            let packets = scenario.lengths.enumerated().map { bytes($0.offset, $0.element) }
            let allBytes = packets.flatMap { $0 }
            var offset = 0, pageIndex = 0, skipped = 0
            var decodedPage = scenario.skipPages, decodedPacket = scenario.skipPackets
            for (index, packet) in packets.enumerated() {
                XCTAssertTrue(encoder.submit(OggPacket(packet, granulePosition: Int64(7 + 1024 * index),
                                                       isEnd: index == packets.count - 1)))
                while let page = encoder.nextPage() {
                    guard pageIndex < scenario.headers.count else { XCTFail(scenario.name); return }
                    XCTAssertEqual(page.header, scenario.headers[pageIndex], scenario.name)
                    XCTAssertEqual(page.body, Array(allBytes.dropFirst(offset).prefix(page.body.count)), scenario.name)
                    offset += page.body.count
                    pageIndex += 1
                    // The original harness removes bytes from the end of each supplied
                    // piece until the requested skip count is exhausted.
                    for part in [page.header, page.body] {
                        let omit = min(scenario.skipBytes - skipped, part.count)
                        sync.append(part.dropLast(omit))
                        skipped += omit
                    }
                    drain: while true {
                        switch sync.nextPage() {
                        case .lostSync: continue
                        case .needMoreData: break drain
                        case .page(let received):
                            guard decodedPage < scenario.headers.count else { XCTFail(scenario.name); return }
                            XCTAssertEqual(received.header, scenario.headers[decodedPage], scenario.name)
                            XCTAssertEqual(received, page)
                            decodedPage += 1
                            XCTAssertTrue(decoder.submit(received))
                            while case .packet(let peeked) = decoder.peekPacket() {
                                guard case .packet(let actual) = decoder.nextPacket(), decodedPacket < packets.count
                                else { XCTFail(scenario.name); return }
                                XCTAssertEqual(actual, peeked)
                                XCTAssertEqual(actual.bytes, packets[decodedPacket], scenario.name)
                                XCTAssertEqual(actual.isBeginning, decodedPacket == 0)
                                XCTAssertEqual(actual.isEnd, decodedPacket == packets.count - 1)
                                decodedPacket += 1
                            }
                        }
                    }
                }
            }
            XCTAssertEqual(pageIndex, scenario.headers.count)
            XCTAssertEqual(decodedPage, pageIndex)
            XCTAssertEqual(decodedPacket, packets.count)
            XCTAssertEqual(offset, allBytes.count)
        }
    }

    private func fivePages() throws -> [OggPage] {
        let encoder = OggStreamEncoder(serialNumber: serial)
        for (i, size) in lengths.enumerated() {
            encoder.submit(OggPacket(bytes(i, size), granulePosition: Int64((i + 1) * 1000), isEnd: i + 1 == lengths.count))
        }
        return try (0..<5).map { _ in try XCTUnwrap(encoder.nextPage()) }
    }

    func testPageLossWithAndWithoutRollback() throws {
        let pages = try fivePages()
        for missing in [2, 3] {
            let sync = OggSync()
            let decoder = OggStreamDecoder(serialNumber: serial)
            decoder.reset()
            for page in pages {
                sync.append(page.header)
                sync.append(page.body)
            }
            for index in 0...missing + 1 {
                guard case .page(let page) = sync.nextPage() else { XCTFail(); return }
                if index != missing { XCTAssertTrue(decoder.submit(page)) }
            }
            let first = missing == 2 ? Array(0...4) : Array(0...8)
            let last = missing == 2 ? [9, 10] : [17]
            func check(_ index: Int, _ number: Int) {
                guard case .packet(let packet) = decoder.nextPacket() else { XCTFail(); return }
                XCTAssertEqual(packet.bytes, bytes(index, lengths[index]))
                XCTAssertEqual(packet.number, Int64(number))
                let positions = [0: 0, 4: 5000, 8: 9000, 17: 18000]
                XCTAssertEqual(packet.granulePosition, Int64(positions[index] ?? -1))
            }
            for i in first { check(i, i) }
            XCTAssertEqual(decoder.nextPacket(), .gap)
            for (n, i) in last.enumerated() { check(i, first.count + 1 + n) }
        }
    }

    func testFractionalInputAndRecapture() throws {
        let pages = try fivePages()
        let sync = OggSync(), a = pages[1], b = pages[2], c = pages[3]
        for piece in [a.header[0..<3], a.header[3..<23], a.header[23..<28], a.header[28...], a.body[..<1000]] {
            sync.append(piece)
            XCTAssertEqual(sync.nextPage(), .needMoreData)
        }
        sync.append(a.body[1000...])
        XCTAssertEqual(sync.nextPage(), .page(a))

        sync.reset()
        sync.append(a.bytes)
        sync.append(a.header.prefix(20))
        XCTAssertEqual(sync.nextPage(), .page(a))
        XCTAssertEqual(sync.nextPage(), .needMoreData)
        sync.append(a.header.dropFirst(20))
        sync.append(a.body)
        XCTAssertEqual(sync.nextPage(), .page(a))

        sync.reset()
        sync.append(a.body)
        sync.append(a.bytes)
        sync.append(b.header.prefix(20))
        XCTAssertEqual(sync.nextPage(), .lostSync)
        XCTAssertEqual(sync.nextPage(), .page(a))
        XCTAssertEqual(sync.nextPage(), .needMoreData)
        sync.append(b.header.dropFirst(20))
        sync.append(b.body)
        XCTAssertEqual(sync.nextPage(), .page(b))

        sync.reset()
        sync.append(a.bytes)
        sync.append(b.header)
        sync.append(b.header)
        XCTAssertEqual(sync.nextPage(), .page(a))
        sync.append(b.body.dropLast(5))
        sync.append(c.bytes)
        XCTAssertEqual(sync.nextPage(), .lostSync)
        XCTAssertEqual(sync.nextPage(), .page(c))
    }
}
