#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Xcode selects the simulator SDK for linking, including the visionOS dynamic library.
for platform in iOS tvOS watchOS visionOS; do
    echo "Building Ogg and OggC for $platform Simulator"
    options=(-quiet -configuration Release -destination "generic/platform=$platform Simulator" ARCHS=arm64)
    xcodebuild "${options[@]}" -scheme Ogg -derivedDataPath "$work/Ogg" build
    (cd Native && xcodebuild "${options[@]}" -scheme OggNative -derivedDataPath "$work/OggNative" build)
done
