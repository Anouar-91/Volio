#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
BUILD="$ROOT/.build"
PRODUCT="$BUILD/Volio.app"
mkdir -p "$BUILD" "$PRODUCT/Contents/"{MacOS,Resources}
mkdir -p "$BUILD/modules"
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$PRODUCT/Contents/Info.plist"
cp Resources/AppIcon.icns "$PRODUCT/Contents/Resources/AppIcon.icns"
swifts=( Sources/*.swift )
platforms=( x86_64 arm64 )
executables=()
for cpu in $platforms; do
    echo "Compilation pour $cpu…"
    target="$cpu-apple-macosx14.4"
    xcrun clang -target "$target" -std=c11 -O2 -Wall -Wextra -Werror -c Sources/AudioIO.c -o "$BUILD/audio-$cpu.o"
    xcrun swiftc -swift-version 5 -target "$target" -module-cache-path "$BUILD/modules" \
        -parse-as-library -O -whole-module-optimization -module-name Volio \
        -import-objc-header Sources/AudioIO.h $swifts "$BUILD/audio-$cpu.o" \
        -framework CoreAudio -framework AppKit -framework SwiftUI -framework ServiceManagement \
        -o "$BUILD/Volio-$cpu"
    executables+=("$BUILD/Volio-$cpu")
done
xcrun lipo -create $executables -output "$PRODUCT/Contents/MacOS/Volio"
chmod +x "$PRODUCT/Contents/MacOS/Volio"
codesign --force --sign - --timestamp=none "$PRODUCT"
codesign --verify --deep --strict --verbose=2 "$PRODUCT"
xcrun lipo -archs "$PRODUCT/Contents/MacOS/Volio"
echo "Compilation terminée. Application disponible dans $PRODUCT"
