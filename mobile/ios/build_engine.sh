#!/bin/sh
set -eu

# Xcode does not always inherit Homebrew's bin directories.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v cmake >/dev/null 2>&1; then
    echo "error: CMake 3.22 or later is required to build the Osmium iOS engine."
    exit 1
fi

build="$TARGET_TEMP_DIR/osmium-engine"
architectures="$ARCHS"
set --
if [ "$PLATFORM_NAME" = iphoneos ]; then
    architectures=arm64
    target="arm64-apple-ios$IPHONEOS_DEPLOYMENT_TARGET"
    set -- -DCMAKE_SYSTEM_PROCESSOR=arm64 \
        "-DCMAKE_C_COMPILER_TARGET=$target" \
        "-DCMAKE_CXX_COMPILER_TARGET=$target" \
        "-DCMAKE_OBJCXX_COMPILER_TARGET=$target"
fi
archs=$(printf '%s' "$architectures" | tr ' ' ';')
cmake -S "$SRCROOT/../native" -B "$build" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS \
    -DCMAKE_OSX_SYSROOT="$(xcrun --sdk "$PLATFORM_NAME" --show-sdk-path)" \
    -DCMAKE_OSX_ARCHITECTURES:STRING="$archs" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IPHONEOS_DEPLOYMENT_TARGET" \
    "$@"
cmake --build "$build" --target osmium_ios_engine --parallel
export CARGO_TARGET_DIR="$TARGET_TEMP_DIR/osmium-h3"
python3 "$SRCROOT/../../native/osmium-h3/build.py" "$PLATFORM_NAME" "$architectures" "$build/libosmium_h3.a"
set -- "$build/libosmium_h3.a" "$build/lib/libosmium_ios_engine.a" "$build/lib/libmbedx509.a" \
    "$build/lib/libmbedcrypto.a" "$build/lib/libopus.a"
for library in "$@"; do
    for architecture in $architectures; do
        xcrun lipo "$library" -verify_arch "$architecture"
    done
done
xcrun libtool -static -o "$SCRIPT_OUTPUT_FILE_0" "$@"
