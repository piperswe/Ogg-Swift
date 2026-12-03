// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "OggNative",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [.library(name: "OggC", type: .dynamic, targets: ["OggC", "Exports"])],
    traits: [.trait(name: "DisableCRC", description: "Accept pages with invalid checksums in the C demuxer.")],
    dependencies: [.package(name: "Core", path: "..")],
    targets: [
        .target(name: "OggC"),
        .target(name: "Exports", dependencies: ["OggC", .product(name: "Ogg", package: "Core")])
    ]
)
