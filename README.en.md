[简体中文](README.md)　**English**

![LightShift · Like your keyboard and mouse? Why spend $178?](Assets/Cover.en.svg)

# LightShift for Mac

**A new Mac shouldn’t mean relearning how to copy and paste.** LightShift helps you set up your Windows keyboard for the shortcuts you already know. It also gives your scroll wheel a second job. Press it down, move the mouse up, and let go to see all your windows.

Thinking of buying a [Magic Keyboard](https://www.apple.com/shop/product/mjlx4ll/a/magic-keyboard-usb-c-us-english) ($99) and a [Magic Mouse](https://www.apple.com/shop/product/mxk53am/a/magic-mouse-usb%E2%80%91c-white-multi-touch-surface) ($79)? **Try LightShift for free first.** If your current setup does what you need, you can skip both purchases.

**[Download LightShift 2.5 for Mac](https://github.com/pathakanshika144-afk/LightShift/releases/latest/download/LightShift-macOS.zip)**　[Setup](#setup)　[Release notes and checksum](https://github.com/pathakanshika144-afk/LightShift/releases/latest)

macOS 14 or later · Apple silicon and Intel · Works offline · No account required

Prices are from the US Apple Store, before tax, checked December 27, 2026.

## Find that one window under all the others

Click **⇧ → Scrolling & Gestures** in the menu bar and turn on **Middle-button gestures**. Press and hold the scroll wheel, move your mouse, then release.

| Move the mouse | What happens |
| :--- | :--- |
| ↑ Up | See all your windows in Mission Control. Click the one you want. |
| ↓ Down | See just the windows of the app you’re using. Handy when you have three spreadsheets open. |
| ← Left or → Right | Move to the next desktop or full-screen app in that direction. |

![Scroll speed, glide time and a practice area for mouse gestures](Assets/Mouse.en.png)

Try it in the blue practice area first. You can see what each gesture does without leaving the window. Gestures are off by default. Turning them on keeps a regular middle click but takes over middle-button drags. If you use those to pan a canvas, leave gestures off and keep smooth scrolling on.

## Scroll without losing your place

Losing your place every time the wheel clicks? Lower **Scroll speed** to move fewer lines at a time. If the page keeps moving after you stop, set **Glide time** to **Quick**. Hold **Shift** and scroll to move across a wide sheet. You can even reverse the wheel without changing your trackpad.

## Type in Chinese and English in the same sentence

我把　<kbd>Shift</kbd>　PDF　<kbd>Shift</kbd>　发你了

Tap either Shift key to switch from Simplified Pinyin to ABC. Tap again to go back. Hold Shift to type a capital letter or select text as usual.

## Copy with Ctrl+C again

Open **⇧ → Windows Keyboard Setup** and click **Check Ctrl**. Tap the key labeled Ctrl on your external keyboard. If your Mac sees Command, you’re all set. Otherwise, follow the guide to swap Control and Command in macOS for that keyboard alone. LightShift won’t remap any keys on its own.

![Check the Ctrl key, see the key swap and learn nine shortcuts](Assets/Keyboard.en.png)

Now Ctrl+C copies, Ctrl+V pastes and Ctrl+Z undoes. The swap affects every shortcut that uses either key on that keyboard. In Terminal, use **Win+C** to interrupt a command. To undo the swap, select the same keyboard and restore the two original settings.

## Setup

1. Unzip the download. Drag **LightShift** into Applications and open it. The filename on disk is `轻切.app`.
2. Click **Open Accessibility Settings** and turn on LightShift. If it’s missing, click **+** to add it. The **⇧** menu has your mouse settings, keyboard guide and the option to open at login.
3. To switch between English and Chinese, add ABC and Simplified Pinyin in macOS. Check that Control + Space switches between them. If you use more than two input sources, this shortcut switches back to the last one you used.

LightShift follows your Mac’s preferred languages in order. It supports English, Simplified Chinese and Traditional Chinese, and falls back to English. Quit and reopen LightShift after changing your language preferences.

## Troubleshooting

**Can’t verify the developer?** This build is ad hoc signed and hasn’t been notarized by Apple. Check the source and checksum first. If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445). Stop if macOS says the app is damaged or harmful.

**Scrolling stopped or the window flickers after an update?** Quit LightShift. In System Settings → Privacy & Security → Accessibility, remove the old entry and add the new copy. Reopen LightShift. If you see **Use System Shortcut** in the ⇧ menu, click it.

**Still on the same desktop?** Make sure there’s another desktop or full-screen app in that direction. Try Control + Left or Right Arrow. Control + Up Arrow opens Mission Control and Control + Down Arrow shows the current app’s windows. Check all four under Keyboard Shortcuts → Mission Control. Gestures need a clickable wheel and use these shortcuts. A regular mouse can’t sense multi-touch gestures.

## Privacy

LightShift works offline. It never reads what you type or what’s on your clipboard, and it doesn’t request Input Monitoring. To recognize a Shift tap, it checks modifier states and event counts. **Check Ctrl** listens for modifier changes only while the setup window has focus and stops after 10 seconds.

Accessibility grants broad control. LightShift uses it to smooth wheel scrolling and send Control + Space. Only when you opt in to gestures does it handle middle-button clicks and drags and send Control + Arrow shortcuts. Your preferences stay on your Mac. To stop using LightShift, turn off Open at Login, quit the app and revoke access in System Settings.

[Input switching](main.swift) · [Scrolling](平滑滚动.swift) · [Gestures](鼠标手势.swift) · [Keyboard check](键盘助手.swift) · [Sandbox](轻切.entitlements) · [Build from source](BUILD.en.md)
