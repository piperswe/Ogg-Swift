@_spi(Native) import Ogg
import OggC

public typealias ReadPage = UnsafePointer<ogg_page>

@_cdecl("ogg_page_checksum_set")
public func checksumSet(_ page: Page?) {
    guard let page, let header = page.pointee.header, page.pointee.header_len >= 26 else { return }
    let crc = PageFields.checksum(header: .init(start: header, count: page.pointee.header_len),
                                  body: .init(start: page.pointee.body, count: page.pointee.body_len))
    for i in 0..<4 { header[22 + i] = UInt8(truncatingIfNeeded: crc >> (8 * i)) }
}

@_cdecl("ogg_page_version")
public func c_page_version(_ p: ReadPage) -> Int32 {
    Int32(p.pointee.header[4])
}

@_cdecl("ogg_page_bos")
public func c_page_bos(_ p: ReadPage) -> Int32 {
    Int32(p.pointee.header[5] & 2)
}

@_cdecl("ogg_page_eos")
public func c_page_eos(_ p: ReadPage) -> Int32 {
    Int32(p.pointee.header[5] & 4)
}

@_cdecl("ogg_page_continued")
public func c_page_continued(_ p: ReadPage) -> Int32 {
    Int32(p.pointee.header[5] & 1)
}

@_cdecl("ogg_page_granulepos")
public func c_page_granulepos(_ p: ReadPage) -> Int64 {
    PageFields.integer(Int64.self, p.pointee.header, at: 6)
}

@_cdecl("ogg_page_serialno")
public func c_page_serialno(_ p: ReadPage) -> Int32 {
    PageFields.integer(Int32.self, p.pointee.header, at: 14)
}

@_cdecl("ogg_page_pageno")
public func c_page_pageno(_ p: ReadPage) -> Int {
    Int(truncatingIfNeeded: PageFields.integer(UInt32.self, p.pointee.header, at: 18))
}

@_cdecl("ogg_page_packets")
public func c_page_packets(_ p: ReadPage) -> Int32 {
    Int32(PageFields.packets(p.pointee.header))
}
