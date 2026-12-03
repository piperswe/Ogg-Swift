// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "Ogg",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [.library(name: "Ogg", targets: ["Ogg"])],
    targets: [.target(name: "Ogg"), .testTarget(name: "OggTests", dependencies: ["Ogg"])]
)
