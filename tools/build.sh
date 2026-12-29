#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")/.."
mkdir -p build
dest="build/staging/点麦.app"
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
cp Info.plist "$dest/Contents/"
if [ ! -s "$dest/Contents/Resources/MicGo.icns" ] || [ tools/Icon.swift -nt "$dest/Contents/Resources/MicGo.icns" ]; then
    swift tools/Icon.swift
    iconutil -c icns build/MicGo.iconset -o "$dest/Contents/Resources/MicGo.icns"
fi
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 -whole-module-optimization Sources/*.swift -o "$dest/Contents/MacOS/MicGo"
identity="$(security find-identity -v -p codesigning | awk '/"Apple Development:/{print $2; exit}')"
codesign --force --timestamp=none --sign "${identity:--}" "$dest"
codesign --verify --strict "$dest"
if [ "${1:-}" = "--install" ]; then
    final="/Applications/点麦.app"
    if test -e "$final"; then
        test "$(plutil -extract CFBundleIdentifier raw "$final/Contents/Info.plist")" = si.huxiang.MicGo
        if pgrep -f '^/Applications/点麦.app/Contents/MacOS/MicGo' >/dev/null; then echo "点麦还在使用中，请先退出"; exit 2; fi
        ditto -c -k --keepParent "$final" "build/previous-$(date +%Y%m%d-%H%M%S).zip"
        mv "$final" "build/replaced-$(date +%Y%m%d-%H%M%S).bundle"
    fi
    mv "$dest" "$final"
    codesign --verify --strict "$final"
    printf '%s\n' "$final"
fi
