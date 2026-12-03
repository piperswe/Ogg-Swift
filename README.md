# Ogg for Swift

A Swift port of Xiph.Org libogg 1.3.6 for reading and writing Ogg containers and packed bits. The root SwiftPM product, `Ogg`, has no external dependencies. It supports Linux, macOS 12, iOS and tvOS 15, watchOS 8, and visionOS 1 with Swift tools 6.1 or later. The optional dynamic library `OggC` exposes the original libogg C interface.

## Use the Swift library

Add `.package(path: "../Ogg-Swift")` to your package dependencies and `.product(name: "Ogg", package: "Ogg-Swift")` to your target. In Xcode, add the root directory as a local package and select the Ogg product.

This example writes two packets, then reads them back in seven-byte chunks. Pages and packets own their bytes and can be retained across subsequent calls.

```swift
import Ogg

let encoder = OggStreamEncoder(serialNumber: 42)
let inputs: [[UInt8]] = [[1, 2], [3, 4, 5]]
var stream: [UInt8] = []
for (index, bytes) in inputs.enumerated() {
    let packet = OggPacket(bytes, granulePosition: Int64(index), isEnd: index + 1 == inputs.count)
    guard encoder.submit(packet) else { fatalError("Packet buffering failed") }
    while let page = encoder.nextPage() { stream += page.bytes }
}

let sync = OggSync()
let decoder = OggStreamDecoder(serialNumber: 42)
var decoded: [[UInt8]] = []
for start in stride(from: 0, to: stream.count, by: 7) {
    guard sync.append(stream[start..<min(start + 7, stream.count)]) else { fatalError("Input buffering failed") }
    drain: while true {
        switch sync.nextPage() {
        case .needMoreData: break drain
        case .lostSync: continue
        case .page(let page):
            guard decoder.submit(page) else { fatalError("Unexpected logical stream or Ogg version") }
            packets: while true {
                switch decoder.nextPacket() {
                case .needMoreData: break packets
                case .gap: continue
                case .packet(let packet): decoded.append(packet.bytes)
                }
            }
        }
    }
}
precondition(decoded == inputs)
```

Use one encoder or decoder per logical stream serial number. For segmented input, submit the pieces of one packet with `submit(segments:granulePosition:isEnd:)`. To force an undersized page, call `nextPage(force: true)` until it returns `nil`. The default nominal fill is 4096 bytes. A packet can span multiple pages. In a decoded packet, granule position `-1` means the page did not give that packet a position.

`seekPage()` reports the exact skipped byte count. `nextPage()` reports one loss-of-sync event per damaged region. A missing page in a logical stream appears as a packet `.gap`. Both peeking and reading consume a gap marker. Use `OggSync(verifyChecksum: false)` to accept pages with mismatched CRCs. Encoding always writes checksums.

`OggBitWriter` and `OggBitReader` support `.leastSignificantFirst` (default) and `.mostSignificantFirst`. Read or write 0–32 bits at a time. Reads and lookahead return `UInt32?`, including `UInt32.max` for 32 set bits. A failed look preserves the cursor. A failed read moves it past the end until reset. Writers also support partial-byte copies, alignment, truncation, and reset.

## Use the C library

Add `.package(path: "../Ogg-Swift/Native")` and select `.product(name: "OggC", package: "Native")` in your C target. Include `<ogg/ogg.h>`. For an external build, run `swift build --package-path Native -c release --product OggC`, add `Native/Sources/OggC/include` to the header search path, and link `-lOggC` from the directory reported by `swift build --package-path Native -c release --show-bin-path`. The dynamic library requires the Swift runtime.

The C API follows libogg's ownership rules. Stream and sync operations return borrowed pointers into the caller's state buffers. Copy page headers, bodies, and packet data before operations that reuse those buffers. Use `*_clear` on caller-owned state, and `*_destroy` on state allocated with `malloc`. Use `ogg_packet_clear` only on packets whose payload you own. Build the native package with `--traits DisableCRC` for the upstream demuxer's unchecked mode.

## Verification

Run `swift test` or `swift test -c release` for the offline suite. It contains the original bitpacking vectors, copy sweeps, framing headers, and synchronization scenarios, plus Swift ownership and streaming tests.

Run `Tests/Integration/parity.sh` to build Xiph's pinned release and compare both C libraries. Pass a local copy of the original tarball to run offline. The check covers all 71 exported functions, both original self-test programs, and byte-for-byte consumer transcripts in both CRC modes. Run `Tests/Integration/downstream.sh` to build clean Swift and C clients. On macOS, `Tests/Integration/simulators.sh` cross-builds both products for the Apple simulators.

The bitpacking implementation and vectors derive from Xiph.Org Foundation code copyright 1994–2014. The framing implementation and vectors derive from Xiph.Org Foundation code copyright 1994–2018, including CRC work derived from Ross Williams’s public-domain code. The port and test vectors use the upstream BSD license. [License](LICENSE) · [Upstream release](https://github.com/xiph/ogg/releases/tag/v1.3.6)
