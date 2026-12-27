#!/bin/zsh
set -eu -o pipefail
umask 077
cd "${0:A:h}"
output="${1:-$HOME/Applications/轻切.app}"
if [[ -e "$output" || -L "$output" ]]; then
    print -u2 "目标已存在，未覆盖。可传入新的应用完整路径。"
    exit 1
fi
/usr/bin/plutil -lint Info.plist 轻切.entitlements
/usr/bin/swiftc -typecheck -swift-version 6 -target arm64-apple-macos14.0 main.swift 平滑滚动.swift
mkdir "$output" "$output/Contents" "$output/Contents/MacOS"
/usr/bin/install -m 600 Info.plist "$output/Contents/Info.plist"
/usr/bin/swiftc -O -swift-version 6 -target arm64-apple-macos14.0 main.swift 平滑滚动.swift -o "$output/Contents/MacOS/LightShift"
/usr/bin/codesign --sign - --options runtime --timestamp=none --entitlements 轻切.entitlements "$output"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$output"
echo "已构建 $output"
