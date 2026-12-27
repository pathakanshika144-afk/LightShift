#!/bin/zsh
set -eu -o pipefail
umask 022
output="${1:-$HOME/Applications/轻切.app}"
output="${output:a}"
cd "${0:A:h}"
if [[ -e "$output" || -L "$output" ]]; then
    print -u2 "目标已存在，未覆盖。可传入新的应用完整路径。"
    exit 1
fi
mkdir -p "${output:h}"
/usr/bin/plutil -lint Info.plist 轻切.entitlements Resources/*.lproj/*.strings
# 两套架构分别编译，临时目录只存放本次生成的中间文件。
stage="$(/usr/bin/mktemp -d "${output:h}/.lightshift-build.XXXXXXXX")"
trap '/bin/rm -rf -- "$stage"' EXIT
resources="$stage/轻切.app/Contents/Resources"
macos="$stage/轻切.app/Contents/MacOS"
/bin/mkdir -p "$resources" "$macos"
/usr/bin/install -m 644 Info.plist "$stage/轻切.app/Contents/Info.plist"
for language in en zh-Hans zh-Hant; do
    target="$resources/$language.lproj"
    /bin/mkdir "$target"
    for table in InfoPlist Localizable Keyboard Mouse; do
        /usr/bin/install -m 644 "Resources/$language.lproj/$table.strings" "$target/$table.strings"
    done
done
/usr/bin/swift Assets/图标.swift Assets/AppIcon.svg "$resources/LightShift.icns"
for cpu in arm64 x86_64; do
    /usr/bin/swiftc -O -swift-version 6 -target "$cpu-apple-macos14.0" \
        -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." -module-name LightShift \
        main.swift 平滑滚动.swift 欢迎.swift 本地化.swift 鼠标手势.swift 鼠标设置.swift 键盘助手.swift -o "$stage/$cpu"
done
/usr/bin/lipo -create "$stage/arm64" "$stage/x86_64" -output "$macos/LightShift"
for cpu in arm64 x86_64; do
    /usr/bin/lipo "$macos/LightShift" -verify_arch "$cpu"
done
/usr/bin/codesign --force --sign - --options runtime --timestamp=none --entitlements 轻切.entitlements "$stage/轻切.app"
/usr/bin/codesign --verify --all-architectures --deep --strict --verbose=2 "$stage/轻切.app"
/bin/mv -n "$stage/轻切.app" "$output"
[[ ! -e "$stage/轻切.app" ]] || { print -u2 "目标已存在，未覆盖。"; exit 1; }
echo "已构建 $output"
