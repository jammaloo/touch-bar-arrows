#!/bin/sh
set -eu
cd "$(dirname "$0")"

app='build/Touch Bar Arrows.app'
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"

xcrun --sdk macosx clang -mmacosx-version-min=11.0 -fobjc-arc -O2 -Wall -Wextra \
    -framework AppKit -framework CoreGraphics -framework ServiceManagement \
    Sources/main.m -o "$app/Contents/MacOS/TouchBarArrows"

authority=${CODE_SIGN_IDENTITY:--}
codesign --force --sign "$authority" "$app"
codesign --verify --strict "$app"
printf 'Built %s\n' "$app"
