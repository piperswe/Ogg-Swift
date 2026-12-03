#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
for entry in iphonesimulator:ios15.0 appletvsimulator:tvos15.0 watchsimulator:watchos9.0 xrsimulator:xros1.0; do
    sdk=$(xcrun --sdk "${entry%:*}" --show-sdk-path)
    triple="arm64-apple-${entry#*:}-simulator"
    swift build --target Ogg --triple "$triple" --sdk "$sdk" -c release
    swift build --package-path Native --product OggC --triple "$triple" --sdk "$sdk" -c release
done
