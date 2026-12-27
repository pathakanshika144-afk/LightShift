#!/bin/zsh
set -eu -o pipefail
app="${1:-$PWD/build/轻切.app}"
bin="$app/Contents/MacOS/LightShift"
[[ -x "$bin" ]] || { print -u2 "Missing executable: $bin"; exit 1; }

# AppleLanguages applies to this process only. Never change system preferences.
check_language() {
    local actual
    actual="$("$bin" --check-localization -AppleLanguages "$1")" || {
        print -u2 "Interface check failed for $1"
        return 1
    }
    actual="${actual##*$'\n'}"
    [[ "$actual" == "$2" ]] || {
        print -u2 "Unexpected language for $1: $actual"
        return 1
    }
    print -r -- "$1 → ${actual%% |*}"
}

en='en | LightShift | Keep your keyboard and mouse | Open Accessibility Settings | Smooth   ·   155 ms | Quit LightShift'
hans='zh-Hans | 轻切 | 用惯的键盘鼠标，接着用 | 前往辅助功能 | 顺滑   ·   155 毫秒 | 退出轻切'
hant='zh-Hant | 輕切 | 習慣的鍵盤滑鼠，繼續用 | 前往輔助使用 | 順暢   ·   155 毫秒 | 結束輕切'
check_language '(en-US)' "$en"
check_language '(zh-Hans)' "$hans"
check_language '(zh-CN)' "$hans"
check_language '(zh-SG)' "$hans"
check_language '(zh-Hant)' "$hant"
check_language '(zh-TW)' "$hant"
check_language '(zh-HK)' "$hant"
check_language '(zh-MO)' "$hant"
check_language '(en-GB,zh-Hant)' "$en"
check_language '(ja-JP,zh-Hans,en)' "$hans"
check_language '(fr-FR,zh-Hant,en)' "$hant"
check_language '(fr-FR)' "$en"
