# Build LightShift from source

[简体中文](BUILD.md) · **English**

To use LightShift, [download the universal Mac build](https://github.com/pathakanshika144-afk/LightShift/releases/latest/download/LightShift-macOS.zip). Follow the steps below if you want to review the source or build the app yourself.

## Build the app

You’ll need macOS, a Swift 6 toolchain, and the macOS 14 SDK or later. LightShift uses system frameworks and requires no third-party Swift packages.

Run these commands from the repository root. By default, the script builds the app in your home folder’s Applications directory. It stops if the destination already exists to avoid overwriting an earlier build.

```sh
/bin/zsh ./构建.sh
open "$HOME/Applications/轻切.app"
```

To build a separate copy for testing, choose a new output path.

```sh
/bin/zsh ./构建.sh "$PWD/build/轻切.app"
```

The script generates the app icon from an SVG, compiles `本地化.swift` alongside the other sources for arm64 and x86_64, and combines both architectures into a universal binary. It copies the `.lproj` directories from `Resources` into the app’s `Contents/Resources` folder. It enables App Sandbox and the hardened runtime, applies an ad hoc signature, and verifies both architectures. It removes only the temporary files it created during the build. Ad hoc signing does not provide a Developer ID signature or Apple notarization.

Starting with 2.4.0, LightShift matches your macOS preferred languages in order against Simplified Chinese, Traditional Chinese, and English. If none match, it uses English. Quit and reopen the app after changing your language preferences. The English display name is LightShift, and the filename in the commands stays `轻切.app`. Switching between ABC and Simplified Pinyin is independent of the interface language.

## Check the test build

Make sure you’re out of any password field and release all modifier keys before running these commands. The self-test creates events and a welcome dialog in memory without sending keystrokes or scroll events to the active app.

```sh
app="$PWD/build/轻切.app"
codesign --verify --all-architectures --deep --strict --verbose=2 "$app"
lipo -archs "$app/Contents/MacOS/LightShift"
"$app/Contents/MacOS/LightShift" --self-test
"$app/Contents/MacOS/LightShift" --status
/bin/zsh ./Tests/语言检查.sh "$app"
```

The self-test checks single Shift taps, the order and timing of shortcut key releases, scroll animation curves, event filtering, and the welcome dialog. The `--status` command reports only login item status and feature preferences. To check actual permissions, open the ⇧ menu while LightShift is running.

The 2.5 checks also cover wheel speed, horizontal scrolling, gesture thresholds and cancellation, simulated Ctrl key states, and both settings windows. Gestures are off by default. The checks don’t exercise a physical mouse, switch desktops, or verify live Accessibility permission.

The language test uses `--check-localization` to build the welcome window and menu in memory. It checks the app name, permission text, controls, preferred language order and English fallback without changing your Mac’s language or registering a login item.

## Verify the download

Download the ZIP and its matching `.sha256` file from the same [GitHub release](https://github.com/pathakanshika144-afk/LightShift/releases/latest). Run this command in the folder containing both files.

```sh
shasum -a 256 -c LightShift-macOS.zip.sha256
```

An `OK` result confirms that the ZIP matches the published checksum. Also verify that the files came from the intended repository and release.
