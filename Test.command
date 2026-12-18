#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
BUILD="$PWD/.build"
mkdir -p "$BUILD/modules"
xcrun clang -target "$(uname -m)-apple-macosx14.4" -std=c11 -O2 -Wall -Wextra -Werror -I Sources -c Sources/AudioIO.c -o "$BUILD/tests-io.o"
xcrun clang -target "$(uname -m)-apple-macosx14.4" -std=c11 -Wall -Wextra -Werror -I Sources "$BUILD/tests-io.o" Tests/AudioTests.c -framework CoreAudio -o "$BUILD/signal-tests"
"$BUILD/signal-tests"
files=( Sources/{Applications,Hardware,Mixer,Controls,Panel}.swift )
swiftflags=( -swift-version 5 -target "$(uname -m)-apple-macosx14.4" -module-cache-path "$BUILD/modules" -import-objc-header Sources/AudioIO.h )
xcrun swiftc $swiftflags $files Tests/ControlTests.swift "$BUILD/tests-io.o" -o "$BUILD/control-tests"
"$BUILD/control-tests"
if [[ "$*" == *--preview* ]]; then
    xcrun swiftc $swiftflags $files Tests/RenderUI.swift "$BUILD/tests-io.o" -o "$BUILD/render"
    "$BUILD/render" "$BUILD"
    "$BUILD/render" "$BUILD" --icon
    xcrun swiftc -module-cache-path "$BUILD/modules" Scripts/MakeIcon.swift -o "$BUILD/makeicon"
    "$BUILD/makeicon" "$BUILD/AppIcon.iconset" "$BUILD/AppIcon.icns"
    echo "Vues de démonstration et icône dans $BUILD"
fi
