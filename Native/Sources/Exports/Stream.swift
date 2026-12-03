@_spi(Native) import Ogg
import OggC
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public typealias Stream = UnsafeMutablePointer<ogg_stream_state>
public typealias Page = UnsafeMutablePointer<ogg_page>
public typealias Packet = UnsafeMutablePointer<ogg_packet>

private func update<T>(_ p: Stream, _ operation: (inout StreamStorage) -> T) -> T {
    var storage = StreamStorage()
    storage.body = p.pointee.body_data
    storage.bodyCapacity = p.pointee.body_storage
    storage.bodyFill = p.pointee.body_fill
    storage.bodyReturned = p.pointee.body_returned
    storage.laces = p.pointee.lacing_vals
    storage.granules = p.pointee.granule_vals
    storage.laceCapacity = p.pointee.lacing_storage
    storage.laceFill = p.pointee.lacing_fill
    storage.lacePacket = p.pointee.lacing_packet
    storage.laceReturned = p.pointee.lacing_returned
    storage.headerFill = Int(p.pointee.header_fill)
    storage.bos = p.pointee.b_o_s != 0
    storage.eos = p.pointee.e_o_s != 0
    storage.serial = p.pointee.serialno
    storage.pageNumber = p.pointee.pageno
    storage.packetNumber = p.pointee.packetno
    storage.granule = p.pointee.granulepos
    let result = operation(&storage)
    p.pointee.body_data = storage.body
    p.pointee.body_storage = storage.bodyCapacity
    p.pointee.body_fill = storage.bodyFill
    p.pointee.body_returned = storage.bodyReturned
    p.pointee.lacing_vals = storage.laces
    p.pointee.granule_vals = storage.granules
    p.pointee.lacing_storage = storage.laceCapacity
    p.pointee.lacing_fill = storage.laceFill
    p.pointee.lacing_packet = storage.lacePacket
    p.pointee.lacing_returned = storage.laceReturned
    p.pointee.header_fill = Int32(storage.headerFill)
    p.pointee.b_o_s = storage.bos ? 1 : 0
    p.pointee.e_o_s = storage.eos ? 1 : 0
    p.pointee.serialno = storage.serial
    p.pointee.pageno = storage.pageNumber
    p.pointee.packetno = storage.packetNumber
    p.pointee.granulepos = storage.granule
    return result
}

@_cdecl("ogg_stream_init")
public func streamInit(_ p: Stream?, _ serial: Int32) -> Int32 {
    guard let p else { return -1 }
    p.pointee = ogg_stream_state()
    return update(p) { $0.initialize(serial: Int(serial)) ? 0 : -1 }
}

@_cdecl("ogg_stream_clear")
public func streamClear(_ p: Stream?) -> Int32 {
    if let p {
        update(p) { $0.clear() }
        p.pointee = ogg_stream_state()
    }
    return 0
}

@_cdecl("ogg_stream_destroy")
public func streamDestroy(_ p: Stream?) -> Int32 {
    _ = streamClear(p)
    free(p)
    return 0
}

@_cdecl("ogg_stream_check")
public func streamCheck(_ p: Stream?) -> Int32 { p?.pointee.body_data == nil ? -1 : 0 }

@_cdecl("ogg_stream_eos")
public func streamEOS(_ p: Stream?) -> Int32 { streamCheck(p) == 0 ? p!.pointee.e_o_s : 1 }

@_cdecl("ogg_stream_reset")
public func streamReset(_ p: Stream?) -> Int32 {
    guard let p, streamCheck(p) == 0 else { return -1 }
    update(p) { $0.reset() }
    return 0
}

@_cdecl("ogg_stream_reset_serialno")
public func streamResetSerial(_ p: Stream?, _ serial: Int32) -> Int32 {
    guard let p, streamReset(p) == 0 else { return -1 }
    p.pointee.serialno = Int(serial)
    return 0
}

@_cdecl("ogg_stream_iovecin")
public func vectorIn(_ p: Stream?, _ vectors: UnsafeMutablePointer<ogg_iovec_t>?, _ count: Int32,
                     _ end: Int, _ granule: Int64) -> Int32 {
    guard let p, streamCheck(p) == 0 else { return -1 }
    guard let vectors else { return 0 }
    let entries = UnsafeBufferPointer(start: vectors, count: max(0, Int(count)))
    var length = 0
    for item in entries {
        guard item.iov_len >= 0, item.iov_len <= Int.max - length else { return -1 }
        length += item.iov_len
    }
    return update(p) { storage in
        let ok = storage.submit(count: length, granulePosition: granule, end: end != 0) { destination in
            var offset = 0
            for item in entries where item.iov_len > 0 {
                memcpy(destination + offset, item.iov_base, item.iov_len)
                offset += item.iov_len
            }
        }
        return ok ? 0 : -1
    }
}

@_cdecl("ogg_stream_packetin")
public func packetIn(_ p: Stream?, _ packet: Packet) -> Int32 {
    var vector = ogg_iovec_t(iov_base: packet.pointee.packet.map(UnsafeMutableRawPointer.init), iov_len: packet.pointee.bytes)
    return vectorIn(p, &vector, 1, packet.pointee.e_o_s, packet.pointee.granulepos)
}

private func emit(_ p: Stream?, _ page: Page?, force: Bool, fill: Int32) -> Int32 {
    guard let p, let page, streamCheck(p) == 0 else { return 0 }
    // The result header lives inside the caller's struct for the entire borrow.
    let offset = MemoryLayout<ogg_stream_state>.offset(of: \.header)!
    let header = (UnsafeMutableRawPointer(p) + offset).assumingMemoryBound(to: UInt8.self)
    return update(p) { storage in
        guard let body = storage.emit(header: header, force: force, fill: Int(fill)) else { return 0 }
        page.pointee = ogg_page(header: header, header_len: storage.headerFill,
                                body: UnsafeMutablePointer(mutating: body.baseAddress), body_len: body.count)
        return 1
    }
}

@_cdecl("ogg_stream_pageout")
public func pageOut(_ p: Stream?, _ page: Page?) -> Int32 { emit(p, page, force: false, fill: 4096) }
@_cdecl("ogg_stream_flush")
public func flush(_ p: Stream?, _ page: Page?) -> Int32 { emit(p, page, force: true, fill: 4096) }
@_cdecl("ogg_stream_pageout_fill")
public func pageOutFill(_ p: Stream?, _ page: Page?, _ fill: Int32) -> Int32 { emit(p, page, force: false, fill: fill) }
@_cdecl("ogg_stream_flush_fill")
public func flushFill(_ p: Stream?, _ page: Page?, _ fill: Int32) -> Int32 { emit(p, page, force: true, fill: fill) }

@_cdecl("ogg_stream_pagein")
public func pageIn(_ p: Stream?, _ page: Page) -> Int32 {
    guard let p, page.pointee.header_len >= 0, page.pointee.body_len >= 0 else { return -1 }
    return update(p) {
        $0.ingest(header: .init(start: page.pointee.header, count: page.pointee.header_len),
                  payload: .init(start: page.pointee.body, count: page.pointee.body_len)) ? 0 : -1
    }
}

private func packetOut(_ p: Stream?, _ packet: Packet?, advance: Bool) -> Int32 {
    guard let p, streamCheck(p) == 0 else { return 0 }
    return update(p) { storage in
        guard let packet else { return storage.packet(advance: advance, receive: nil) }
        return storage.packet(advance: advance) { bytes, granule, number, begin, end in
            packet.pointee = ogg_packet(packet: UnsafeMutablePointer(mutating: bytes.baseAddress),
                                        bytes: bytes.count, b_o_s: begin, e_o_s: end, granulepos: granule, packetno: number)
        }
    }
}

@_cdecl("ogg_stream_packetout")
public func streamPacketOut(_ p: Stream?, _ packet: Packet?) -> Int32 { packetOut(p, packet, advance: true) }
@_cdecl("ogg_stream_packetpeek")
public func streamPacketPeek(_ p: Stream?, _ packet: Packet?) -> Int32 { packetOut(p, packet, advance: false) }

@_cdecl("ogg_packet_clear")
public func packetClear(_ p: Packet) {
    free(p.pointee.packet)
    p.pointee = ogg_packet()
}
