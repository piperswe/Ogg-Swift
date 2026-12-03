@_spi(Native) import Ogg
import OggC
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public typealias Sync = UnsafeMutablePointer<ogg_sync_state>

private func update<T>(_ p: Sync, _ operation: (inout SyncStorage) -> T) -> T {
    var storage = SyncStorage()
    storage.data = p.pointee.data
    storage.capacity = Int(p.pointee.storage)
    storage.fill = Int(p.pointee.fill)
    storage.returned = Int(p.pointee.returned)
    storage.unsynced = p.pointee.unsynced != 0
    storage.headerBytes = Int(p.pointee.headerbytes)
    storage.bodyBytes = Int(p.pointee.bodybytes)
    let result = operation(&storage)
    p.pointee.data = storage.data
    p.pointee.storage = Int32(storage.capacity)
    p.pointee.fill = Int32(storage.fill)
    p.pointee.returned = Int32(storage.returned)
    p.pointee.unsynced = storage.unsynced ? 1 : 0
    p.pointee.headerbytes = Int32(storage.headerBytes)
    p.pointee.bodybytes = Int32(storage.bodyBytes)
    return result
}

@_cdecl("ogg_sync_init")
public func syncInit(_ p: Sync?) -> Int32 {
    p?.pointee = ogg_sync_state()
    return 0
}
@_cdecl("ogg_sync_check")
public func syncCheck(_ p: Sync) -> Int32 { p.pointee.storage < 0 ? -1 : 0 }

@_cdecl("ogg_sync_clear")
public func syncClear(_ p: Sync?) -> Int32 {
    if let p { update(p) { $0.clear() } }
    return 0
}
@_cdecl("ogg_sync_destroy")
public func syncDestroy(_ p: Sync?) -> Int32 {
    _ = syncClear(p)
    free(p)
    return 0
}
@_cdecl("ogg_sync_reset")
public func syncReset(_ p: Sync) -> Int32 {
    guard syncCheck(p) == 0 else { return -1 }
    update(p) { $0.reset() }
    return 0
}
@_cdecl("ogg_sync_buffer")
public func syncBuffer(_ p: Sync, _ size: Int) -> UnsafeMutablePointer<CChar>? {
    update(p) { $0.reserve(size).map { UnsafeMutableRawPointer($0).assumingMemoryBound(to: CChar.self) } }
}
@_cdecl("ogg_sync_wrote")
public func syncWrote(_ p: Sync, _ bytes: Int) -> Int32 { update(p) { $0.wrote(bytes) ? 0 : -1 } }

private func getPage(_ p: Sync, _ page: Page?, seek: Bool) -> Int {
    #if DisableCRC
    let verify = false
    #else
    let verify = true
    #endif
    return update(p) { storage in
        var header = 0
        let length = seek ? storage.seek(verifyChecksum: verify, headerLength: &header)
                          : storage.next(verifyChecksum: verify, headerLength: &header)
        if length > 0, let page {
            let start = storage.data! + (storage.returned - length)
            page.pointee = ogg_page(header: start, header_len: header, body: start + header, body_len: length - header)
        }
        return length
    }
}
@_cdecl("ogg_sync_pageseek")
public func syncSeek(_ p: Sync, _ page: Page?) -> Int { getPage(p, page, seek: true) }

@_cdecl("ogg_sync_pageout")
public func syncPage(_ p: Sync, _ page: Page?) -> Int32 { Int32(getPage(p, page, seek: false).signum()) }
