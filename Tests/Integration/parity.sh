#!/usr/bin/env bash
# Build the reference and run identical C clients against each implementation.
set -eo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
archive=${1:-"$work/libogg-1.3.6.tar.gz"}
if [[ $# == 0 ]]; then
    curl -fsSL https://github.com/xiph/ogg/releases/download/v1.3.6/libogg-1.3.6.tar.gz -o "$archive"
fi
printf '%s  %s\n' 83e6704730683d004d20e21b8f7f55dcb3383cdf84c0daedf30bde175f774638 "$archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$work"
src="$work/libogg-1.3.6"
for mode in default unchecked; do
    mkdir "$work/$mode"
    cd "$work/$mode"
    configure=()
    traits=()
    defines=()
    if [[ $mode == unchecked ]]; then
        configure+=(--disable-crc)
        traits+=(--traits DisableCRC)
        defines+=(-DDISABLE_CRC)
    fi
    CC=clang "$src/configure" --disable-dependency-tracking --disable-shared "${configure[@]}" > configure.log || {
        result=$?
        cat configure.log config.log >&2
        exit "$result"
    }
    flags=(-I"$src/include" -I"$PWD/include" -I"$PWD" -DHAVE_CONFIG_H -O2)
    for suite in bitwise framing; do
        clang "${flags[@]}" -c "$src/src/$suite.c" -o "$suite.o"
        clang "${flags[@]}" -D_V_SELFTEST "$src/src/$suite.c" -o "original-$suite"
        "./original-$suite" > "original-$suite.log" 2>&1 || { cat "original-$suite.log"; exit 1; }
    done
    ar rcs libogg.a bitwise.o framing.o
    build=(--package-path "$root/Native" --scratch-path "$work/build-$mode" -c release)
    swift build "${build[@]}" "${traits[@]}" --product OggC
    bin=$(swift build "${build[@]}" --show-bin-path)
    if [[ $(uname) == Darwin ]]; then
        lib="$bin/libOggC.dylib"
        nm -gU "$lib" > exports
    else
        lib="$bin/libOggC.so"
        nm -D --defined-only "$lib" > exports
    fi
    sed -En 's/^extern[[:space:]].*[* ](ogg[a-zA-Z0-9_]+)\(.*/\1/p' "$src/include/ogg/ogg.h" | sort -u > expected
    awk '{print $NF}' exports | sed -En 's/^_?(ogg[a-zA-Z0-9_]+)$/\1/p' | sort -u > actual
    test "$(wc -l < expected)" -eq 71
    diff -u expected actual
    clang "${flags[@]}" "$root/Tests/Integration/consumer.c" libogg.a -o reference
    clang "${flags[@]}" "$root/Tests/Integration/consumer.c" "$lib" -Wl,-rpath,"$bin" -o port
    ./reference > expected.trace
    ./port > actual.trace
    cmp expected.trace actual.trace
    # Compile just the original test program, leaving its ogg_* calls external.
    for suite in bitwise framing; do
        {
            printf '#include <stdlib.h>\n#include <string.h>\n#include <ogg/ogg.h>\n'
            if [[ $suite == bitwise ]]; then
                sed -n '/^#define BUFFER_INCREMENT/,/^static const unsigned int mask8B/{ /^static const unsigned int mask8B/!p; }' "$src/src/bitwise.c"
            fi
            sed -n '/^#ifdef _V_SELFTEST/,$p' "$src/src/$suite.c"
        } > "$suite.c"
        clang "${flags[@]}" -D_V_SELFTEST "${defines[@]}" "$suite.c" "$lib" -Wl,-rpath,"$bin" -o "$suite"
        "./$suite" > "$suite.log" 2>&1 || { cat "$suite.log"; exit 1; }
    done
    echo "$mode: 71 C exports, identical consumer output, both original self-tests passed"
done
