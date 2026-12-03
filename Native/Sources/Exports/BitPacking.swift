// C entry points for both libogg bit orders.
@_spi(Native) import Ogg
import OggC

public typealias Pack = UnsafeMutablePointer<oggpack_buffer>

private func load(_ b: Pack) -> BitCursor {
    var state = BitCursor()
    state.buffer = b.pointee.buffer
    state.capacity = b.pointee.storage
    state.byte = b.pointee.endbyte
    state.bit = Int(b.pointee.endbit)
    state.failed = b.pointee.ptr == nil
    return state
}

private func save(_ state: BitCursor, _ b: Pack) {
    b.pointee.buffer = state.buffer
    b.pointee.storage = state.capacity
    b.pointee.endbyte = state.byte
    b.pointee.endbit = Int32(state.bit)
    b.pointee.ptr = state.failed ? nil : state.buffer?.advanced(by: state.byte)
}

private func update(_ buffer: Pack, _ operation: (inout BitCursor) -> Void) {
    var state = load(buffer)
    operation(&state)
    save(state, buffer)
}

private func read(_ buffer: Pack, bits: Int, order: OggBitOrder) -> Int {
    var state = load(buffer)
    let value = state.look(bits, order)
    _ = state.advance(value == nil ? -1 : bits)
    save(state, buffer)
    return value.map { Int(truncatingIfNeeded: $0) } ?? -1
}

@_cdecl("oggpack_writeinit")
public func c_oggpack_writeinit(_ b: Pack) {
    var state = BitCursor()
    state.initializeWriter()
    save(state, b)
}

@_cdecl("oggpack_writecheck")
public func c_oggpack_writecheck(_ b: Pack) -> Int32 {
    b.pointee.ptr != nil && b.pointee.storage != 0 ? 0 : -1
}

@_cdecl("oggpack_writeclear")
public func c_oggpack_writeclear(_ b: Pack) {
    update(b) { $0.clearWriter() }
}

@_cdecl("oggpack_writetrunc")
public func c_oggpack_writetrunc(_ b: Pack, _ bits: Int) {
    update(b) { $0.truncate(bits, .leastSignificantFirst) }
}

@_cdecl("oggpack_writealign")
public func c_oggpack_writealign(_ b: Pack) {
    if b.pointee.endbit != 0 { update(b) { $0.write(0, 8 - $0.bit, .leastSignificantFirst) } }
}

@_cdecl("oggpack_writecopy")
public func c_oggpack_writecopy(_ b: Pack, _ source: UnsafeMutableRawPointer?, _ bits: Int) {
    update(b) { $0.copy(source?.assumingMemoryBound(to: UInt8.self), bits: bits, order: .leastSignificantFirst) }
}

@_cdecl("oggpack_reset")
public func c_oggpack_reset(_ b: Pack) {
    guard b.pointee.ptr != nil else { return }
    update(b) { $0.truncate(0, .leastSignificantFirst) }
}

@_cdecl("oggpack_readinit")
public func c_oggpack_readinit(_ b: Pack, _ data: UnsafeMutablePointer<UInt8>?, _ size: Int32) {
    b.pointee = oggpack_buffer()
    b.pointee.buffer = data
    b.pointee.ptr = data
    b.pointee.storage = Int(size)
}

@_cdecl("oggpack_write")
public func c_oggpack_write(_ b: Pack, _ value: UInt, _ width: Int32) {
    update(b) { $0.write(UInt32(truncatingIfNeeded: value), Int(width), .leastSignificantFirst) }
}

@_cdecl("oggpack_look")
public func c_oggpack_look(_ b: Pack, _ width: Int32) -> Int {
    load(b).look(Int(width), .leastSignificantFirst).map { Int(truncatingIfNeeded: $0) } ?? -1
}

@_cdecl("oggpack_look1")
public func c_oggpack_look1(_ b: Pack) -> Int {
    load(b).look(1, .leastSignificantFirst).map(Int.init) ?? -1
}

@_cdecl("oggpack_adv")
public func c_oggpack_adv(_ b: Pack, _ width: Int32) {
    update(b) { _ = $0.advance(Int(width)) }
}

@_cdecl("oggpack_adv1")
public func c_oggpack_adv1(_ b: Pack) {
    b.pointee.endbit += 1
    if b.pointee.endbit == 8 {
        b.pointee.endbit = 0
        b.pointee.endbyte += 1
        b.pointee.ptr = b.pointee.ptr?.advanced(by: 1)
    }
}

@_cdecl("oggpack_read")
public func c_oggpack_read(_ b: Pack, _ width: Int32) -> Int {
    read(b, bits: Int(width), order: .leastSignificantFirst)
}

@_cdecl("oggpack_read1")
public func c_oggpack_read1(_ b: Pack) -> Int {
    read(b, bits: 1, order: .leastSignificantFirst)
}

@_cdecl("oggpack_bytes")
public func c_oggpack_bytes(_ b: Pack) -> Int {
    load(b).byteCount
}

@_cdecl("oggpack_bits")
public func c_oggpack_bits(_ b: Pack) -> Int {
    load(b).bitCount
}

@_cdecl("oggpack_get_buffer")
public func c_oggpack_get_buffer(_ b: Pack) -> UnsafeMutablePointer<UInt8>? {
    b.pointee.buffer
}

@_cdecl("oggpackB_writeinit")
public func c_oggpackB_writeinit(_ b: Pack) {
    c_oggpack_writeinit(b)
}

@_cdecl("oggpackB_writecheck")
public func c_oggpackB_writecheck(_ b: Pack) -> Int32 {
    c_oggpack_writecheck(b)
}

@_cdecl("oggpackB_writeclear")
public func c_oggpackB_writeclear(_ b: Pack) {
    c_oggpack_writeclear(b)
}

@_cdecl("oggpackB_writetrunc")
public func c_oggpackB_writetrunc(_ b: Pack, _ bits: Int) {
    update(b) { $0.truncate(bits, .mostSignificantFirst) }
}

@_cdecl("oggpackB_writealign")
public func c_oggpackB_writealign(_ b: Pack) {
    if b.pointee.endbit != 0 { update(b) { $0.write(0, 8 - $0.bit, .mostSignificantFirst) } }
}

@_cdecl("oggpackB_writecopy")
public func c_oggpackB_writecopy(_ b: Pack, _ source: UnsafeMutableRawPointer?, _ bits: Int) {
    update(b) { $0.copy(source?.assumingMemoryBound(to: UInt8.self), bits: bits, order: .mostSignificantFirst) }
}

@_cdecl("oggpackB_reset")
public func c_oggpackB_reset(_ b: Pack) {
    c_oggpack_reset(b)
}

@_cdecl("oggpackB_readinit")
public func c_oggpackB_readinit(_ b: Pack, _ data: UnsafeMutablePointer<UInt8>?, _ size: Int32) {
    c_oggpack_readinit(b, data, size)
}

@_cdecl("oggpackB_write")
public func c_oggpackB_write(_ b: Pack, _ value: UInt, _ width: Int32) {
    update(b) { $0.write(UInt32(truncatingIfNeeded: value), Int(width), .mostSignificantFirst) }
}

@_cdecl("oggpackB_look")
public func c_oggpackB_look(_ b: Pack, _ width: Int32) -> Int {
    load(b).look(Int(width), .mostSignificantFirst).map { Int(truncatingIfNeeded: $0) } ?? -1
}

@_cdecl("oggpackB_look1")
public func c_oggpackB_look1(_ b: Pack) -> Int {
    load(b).look(1, .mostSignificantFirst).map(Int.init) ?? -1
}

@_cdecl("oggpackB_adv")
public func c_oggpackB_adv(_ b: Pack, _ width: Int32) {
    c_oggpack_adv(b, width)
}

@_cdecl("oggpackB_adv1")
public func c_oggpackB_adv1(_ b: Pack) {
    c_oggpack_adv1(b)
}

@_cdecl("oggpackB_read")
public func c_oggpackB_read(_ b: Pack, _ width: Int32) -> Int {
    read(b, bits: Int(width), order: .mostSignificantFirst)
}

@_cdecl("oggpackB_read1")
public func c_oggpackB_read1(_ b: Pack) -> Int {
    read(b, bits: 1, order: .mostSignificantFirst)
}

@_cdecl("oggpackB_bytes")
public func c_oggpackB_bytes(_ b: Pack) -> Int {
    c_oggpack_bytes(b)
}

@_cdecl("oggpackB_bits")
public func c_oggpackB_bits(_ b: Pack) -> Int {
    c_oggpack_bits(b)
}

@_cdecl("oggpackB_get_buffer")
public func c_oggpackB_get_buffer(_ b: Pack) -> UnsafeMutablePointer<UInt8>? {
    c_oggpack_get_buffer(b)
}
