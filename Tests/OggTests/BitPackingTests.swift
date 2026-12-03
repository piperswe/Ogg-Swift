// Swift port of the libogg 1.3.6 bitwise self-test. See LICENSE.
import Ogg
import XCTest

final class BitPackingTests: XCTestCase {
    func testOriginalPackingVectors() {
        for order in OggBitOrder.allCases {
            let lsb = order == .leastSignificantFirst
            let writer = OggBitWriter(order: order)
            func clip(_ input: [UInt32], _ bits: Int, _ expected: [UInt8]) {
                writer.reset()
                func width(_ value: UInt32) -> Int { bits == 0 ? 32 - value.leadingZeroBitCount : bits }
                for value in input { writer.write(value, bits: width(value)) }
                XCTAssertEqual(writer.bytes, expected)
                var reader = OggBitReader(expected, order: order)
                for value in input {
                    let count = width(value)
                    let masked = value & ~(UInt32.max << count)
                    XCTAssertEqual(reader.look(bits: count), masked)
                    XCTAssertEqual(reader.read(bits: count), masked)
                }
                XCTAssertEqual(reader.byteCount, expected.count)
            }
            typealias V = BitVectors
            clip(V.testbuffer1, 0, lsb ? V.one : V.oneB)
            clip(V.testbuffer3, 0, lsb ? V.two : V.twoB)
            clip(V.testbuffer2, 0, lsb ? V.three : V.threeB)
            clip(V.testbuffer1, 7, lsb ? V.four : V.fourB)
            clip(V.testbuffer2, 17, lsb ? V.five : V.fiveB)
            clip(V.testbuffer3, 1, lsb ? V.six : V.sixB)
            writer.reset()
            for value in V.large { writer.write(value, bits: 32) }
            var reader = OggBitReader(writer.bytes, order: order)
            for value in V.large {
                XCTAssertEqual(reader.look(bits: 32), value)
                XCTAssertTrue(reader.advance(bits: 32))
            }
            XCTAssertEqual(reader.byteCount, writer.byteCount)
        }
    }

    func testReadPastEnd() {
        for order in OggBitOrder.allCases {
            var r = OggBitReader(Array(repeating: 0, count: 8), order: order)
            for _ in 0..<64 { XCTAssertEqual(r.read(bits: 1), 0) }
            XCTAssertNil(r.look(bits: 1))
            XCTAssertNil(r.read(bits: 1))
            r.reset()
            XCTAssertEqual(r.read(bits: 30), 0)
            XCTAssertEqual(r.read(bits: 16), 0)
            for _ in 0..<2 {
                XCTAssertEqual(r.look(bits: 18), 0)
                XCTAssertNil(r.look(bits: 19))
                XCTAssertNil(r.look(bits: 32))
            }
        }
    }

    func testOriginalAlignedAndUnalignedCopySweeps() {
        // The upstream writer grows in 256-byte increments. Exercise every partial
        // byte on both sides of that boundary with all 40 prefix alignments.
        for order in OggBitOrder.allCases {
            for copy in Array(0..<71) + Array((256 * 8 - 71)..<(256 * 8 + 71)) {
                for prefill in 0..<40 {
                    let sourceWriter = OggBitWriter(order: order)
                    for i in 0..<((prefill + copy + 7) / 8) {
                        sourceWriter.write(UInt32((i ^ 0x5a) & 255), bits: 8)
                    }
                    let source = sourceWriter.bytes
                    let destination = OggBitWriter(order: order)
                    destination.copy(source, bits: prefill)
                    verifyCopy(destination, source, widths: [prefill], order: order)
                    destination.copy(source, bits: copy)
                    verifyCopy(destination, source, widths: [prefill, copy], order: order)
                }
            }
        }
    }

    func testBatchedCopyPreservesPartialWordSnapshot() {
        let source = (0..<24).map { UInt8($0 ^ 0xA5) }
        for order in OggBitOrder.allCases {
            let writer = OggBitWriter(order: order)
            XCTAssertTrue(writer.copy(source, bits: 63))
            let snapshot = writer.bytes

            XCTAssertTrue(writer.copy(source, bits: 149))
            verifyCopy(writer, source, widths: [63, 149], order: order)
            let mask: UInt8 = order == .leastSignificantFirst ? 0x7F : 0xFE
            XCTAssertEqual(snapshot, Array(source.prefix(7)) + [source[7] & mask])
        }
    }

    private func verifyCopy(_ writer: OggBitWriter, _ source: [UInt8], widths: [Int], order: OggBitOrder) {
        let total = widths.reduce(0, +)
        XCTAssertEqual(writer.byteCount, (total + 7) / 8)
        var destination = OggBitReader(writer.bytes, order: order)
        for width in widths {
            var original = OggBitReader(source, order: order)
            for bit in stride(from: 0, to: width, by: 8) {
                let count = min(8, width - bit)
                guard destination.read(bits: count) == original.read(bits: count) else {
                    XCTFail("Copy mismatch at bit \(bit), widths \(widths), order \(order)")
                    return
                }
            }
        }
        XCTAssertEqual(destination.read(bits: writer.byteCount * 8 - total), 0)
    }

    func testTruncateAlignAndAllOnes() {
        for order in OggBitOrder.allCases {
            let writer = OggBitWriter(order: order)
            writer.write(.max, bits: 32)
            var reader = OggBitReader(writer.bytes, order: order)
            XCTAssertEqual(reader.read(bits: 32), UInt32.max)
            XCTAssertEqual(reader.read(bits: 0), 0)
            XCTAssertNil(reader.read(bits: 1))
            XCTAssertNil(reader.read(bits: 0))
            XCTAssertTrue(writer.truncate(to: 11))
            writer.align()
            XCTAssertEqual(writer.bytes, order == .leastSignificantFirst ? [255, 7] : [255, 224])
            XCTAssertFalse(writer.truncate(to: 17))
            XCTAssertFalse(writer.copy([], bits: 1))
            XCTAssertFalse(writer.write(0, bits: 33))
            writer.reset()
            XCTAssertTrue(writer.isValid)
            XCTAssertEqual(writer.bytes, [])
        }
    }

    func testInvalidWriterRequiresReset() {
        for order in OggBitOrder.allCases {
            let writer = OggBitWriter(order: order)
            XCTAssertTrue(writer.write(0xA5, bits: 8))
            let snapshot = writer.bytes
            XCTAssertFalse(writer.write(0, bits: 33))
            XCTAssertFalse(writer.isValid)
            XCTAssertEqual(writer.bitCount, 0)
            XCTAssertEqual(writer.byteCount, 0)
            XCTAssertFalse(writer.write(0, bits: 0))
            XCTAssertFalse(writer.write(0xFF, bits: 8))
            XCTAssertFalse(writer.copy([0xFF], bits: 8))
            writer.align()
            XCTAssertFalse(writer.truncate(to: 0))
            XCTAssertEqual(writer.bytes, [])
            writer.reset()
            XCTAssertTrue(writer.write(0x5A, bits: 8))
            XCTAssertEqual(writer.bytes, [0x5A])
            XCTAssertEqual(snapshot, [0xA5])
        }
    }

    func testTruncateAcrossPackedWordsAndKeepSnapshot() {
        let input = (0..<24).map { UInt8($0 + 16) }
        for order in OggBitOrder.allCases {
            let writer = OggBitWriter(order: order)
            XCTAssertTrue(writer.copy(input, bits: input.count * 8))
            let snapshot = writer.bytes

            XCTAssertTrue(writer.truncate(to: 61))
            let truncated = writer.bytes
            XCTAssertTrue(writer.write(0x3F, bits: 6))
            let suffix: [UInt8] = order == .leastSignificantFirst
                ? [(input[7] & 0x1F) | 0xE0, 0x07]
                : [(input[7] & 0xF8) | 0x07, 0xE0]
            XCTAssertEqual(writer.bytes, Array(input.prefix(7)) + suffix)
            XCTAssertEqual(writer.bitCount, 67)
            let mask: UInt8 = order == .leastSignificantFirst ? 0x1F : 0xF8
            XCTAssertEqual(truncated, Array(input.prefix(7)) + [input[7] & mask])
            XCTAssertEqual(snapshot, input)
        }
    }

    func testReaderFailureAndReset() {
        for order in OggBitOrder.allCases {
            var reader = OggBitReader([0xFF], order: order)
            XCTAssertTrue(reader.advance(bits: 4))
            XCTAssertNil(reader.look(bits: 5))
            XCTAssertEqual(reader.bitCount, 4)
            XCTAssertEqual(reader.look(bits: 4), 0xF)
            XCTAssertNil(reader.read(bits: 5))
            XCTAssertEqual(reader.bitCount, 9)
            XCTAssertEqual(reader.byteCount, 2)
            XCTAssertFalse(reader.advance(bits: 0))
            XCTAssertNil(reader.look(bits: 0))
            reader.reset()
            XCTAssertFalse(reader.advance(bits: Int.max))
            XCTAssertEqual(reader.bitCount, 9)
            reader.reset()
            XCTAssertEqual(reader.read(bits: 8), 0xFF)
            XCTAssertEqual(reader.read(bits: 0), 0)
        }
    }
}
