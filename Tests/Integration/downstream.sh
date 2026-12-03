#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p Sources/SwiftClient Sources/CClient
cat > Package.swift <<'MANIFEST'
// swift-tools-version: 6.1
import Foundation
import PackageDescription
let checkout = ProcessInfo.processInfo.environment["OGG_CHECKOUT"]!
let package = Package(
    name: "Consumer",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    dependencies: [.package(name: "Core", path: checkout), .package(name: "Native", path: checkout + "/Native")],
    targets: [
        .executableTarget(name: "SwiftClient", dependencies: [.product(name: "Ogg", package: "Core")]),
        .executableTarget(name: "CClient", dependencies: [.product(name: "OggC", package: "Native")])
    ]
)
MANIFEST
export OGG_CHECKOUT="$root"
# Compile and run the example exactly as published.
awk '/^```swift$/{copy=1;next} /^```$/{copy=0} copy' "$root/README.md" > Sources/SwiftClient/main.swift
cp "$root/Tests/Integration/consumer.c" Sources/CClient/main.c
swift run -c release SwiftClient
swift run -c release CClient > /dev/null
