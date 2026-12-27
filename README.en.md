[简体中文](README.md) · **English**

![LightShift · Buying a Magic Keyboard and Magic Mouse? You could save $178.](Assets/Cover.en.svg)

# LightShift · 轻切

New Mac, same keyboard and mouse. Now tapping Shift won’t switch between Chinese and English, and every notch of the scroll wheel makes you lose your place.

**Try LightShift before you buy replacements.** It’s free. If your gear already works with your Mac, you can keep it and get both one-key input switching and smooth scrolling.

| What’s in your cart | What you’d spend |
| :--- | ---: |
| [Magic Keyboard (USB-C, US English)](https://www.apple.com/shop/product/mjlx4ll/a/magic-keyboard-usb-c-us-english) | $99 |
| [Magic Mouse (USB-C, white)](https://www.apple.com/shop/product/mxk53am/a/magic-mouse-usb%E2%80%91c-white-multi-touch-surface) | $79 |
| **Buy both** | **$178** |
| **Keep your keyboard and mouse and install LightShift** | **$0** |

If you were about to buy both, keeping your gear saves **$178**. If you only planned to replace the mouse, that’s **$79**. Prices are from Apple’s US store, before tax, checked December 27, 2026.

**[Download LightShift for Mac — free](https://github.com/pathakanshika144-afk/LightShift/releases/latest/download/LightShift-macOS.zip)**　[Setup](#setup)　[Release notes and checksum](https://github.com/pathakanshika144-afk/LightShift/releases/latest)

macOS 14 or later. One download for Apple silicon and Intel. No account needed.

LightShift 2.4.0 follows your macOS language preferences. It uses the first supported language on your list (Simplified Chinese, Traditional Chinese, or English) and defaults to English if none match. Quit and reopen LightShift after changing your preferences. Pressing Shift to switch between ABC and Simplified Pinyin keeps the interface language the same.

## Switch languages without learning a new shortcut

Even a short message like “我把 PDF 发你了” can mean switching languages twice.

我把　<kbd>Shift</kbd>　PDF　<kbd>Shift</kbd>　发你了

Tap either Shift key to switch to English. Tap again to go back to Simplified Pinyin. Hold Shift to type a capital letter or select text as usual.

## Keep your place as you scroll

When the page jumps several lines at once, you have to stop and find the sentence you were reading. LightShift turns each notch of a regular mouse wheel into a short, smooth movement so you can follow the text with your eyes.

Choose **Quick** for a crisp stop, **Smooth** for the default feel, or **Gentle** for a longer glide. Your scroll direction and trackpad behavior stay the same.

## Setup

1. [Download the ZIP](https://github.com/pathakanshika144-afk/LightShift/releases/latest/download/LightShift-macOS.zip), unzip it, and drag the app into Applications. Open it from there. The English display name is **LightShift**. The filename on disk is `轻切.app`.
2. Click **Open Accessibility Settings** in the welcome window. Turn on **LightShift** under Accessibility. If it’s missing, click **+** and select it from Applications.
3. Click **⇧** in the menu bar to adjust scrolling, pause either feature, or change whether LightShift opens at login.

**Mac can’t verify the developer?** This build is ad hoc signed and hasn’t been notarized by Apple. Check the download source and checksum first. If you trust the app, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **Open Anyway** under System Settings → Privacy & Security. Stop if macOS says the app is damaged or will harm your computer.

## Troubleshooting

**Shift switches to the wrong language.** Add ABC and Simplified Pinyin to your Mac’s input sources. Test Control + Space first. LightShift uses this shortcut to return to the last input source you used. If you have more than two, the result depends on what you used last. Rapid taps can occasionally be missed.

**Scrolling still jumps or the window flickers.** Check the ⇧ menu. Without Accessibility permission, scrolling stays unchanged and the fallback switching method can briefly move focus away from the window. After granting access, click **Check Access and Reconnect…** or restart LightShift. If you see **Use System Shortcut**, select it to keep the text field focused.

**An update stopped working even though permission is on.** Quit LightShift. In System Settings → Privacy & Security → Accessibility, remove the old entry, add the updated copy of **LightShift**, then open it again.

**What still requires hardware?** LightShift can’t repair a broken wheel or receiver, fix Bluetooth dropouts, or add a Multi-Touch surface to a regular mouse. It also leaves Control and Command in their original positions.

## Can LightShift see what I type?

No. It checks the state of modifier keys and counts events to tell a Shift tap from a key combination. It doesn’t read your text or clipboard, request Input Monitoring, or connect to the internet. Preferences stay on your Mac.

Accessibility is a broad system permission. LightShift uses it to send the fixed Control + Space shortcut and smooth vertical wheel movement. To stop using it, turn off launch at login, quit from the ⇧ menu, and revoke Accessibility access.

[Input switching](main.swift)　[Scrolling](平滑滚动.swift)　[Sandbox entitlements](轻切.entitlements)　[Build from source](BUILD.en.md)
