import Foundation

// 交给 Bundle 按 macOS 的应用语言偏好选择资源，不跟随键盘输入源。
enum UIString: String, CaseIterable {
    case welcomeTitle
    case helpTitle
    case welcomeBody
    case openSettings
    case later
    case close
    case startAtLogin
    case pinyin
    case other
    case shortcutFailed
    case compatFocus
    case compatPermission
    case keepFocus
    case enableHotkey
    case useShortcut
    case checkHotkey
    case stateChanged
    case windowChanged
    case systemReports
    case tryCompat
    case cancelled
    case tryShortcut
    case closed
    case notConfirmed
    case tapHint
    case tooltip
    case tapTitle
    case axPaused
    case axActive
    case secure
    case paused
    case inputSource
    case resumeShift
    case pauseShift
    case switchTo
    case useSystem
    case useCompatibility
    case scrollState
    case pauseScroll
    case reconnect
    case enableScroll
    case quick
    case smooth
    case gentle
    case guide
    case quit
    case loginOn
    case loginPending
    case loginOff
    case loginMissing
    case loginRetry
    case loginHelp
    case needsAccess
    case waiting
    case framesSent
    case framesWaiting
    case wheelWaiting
    case statusLogin
    case statusPending
    case statusWheel
    case statusShift
    case statusCompat
    case statusSystem
    case statusNote
    case yes
    case no
    case testShortcut
    case reserved
    case testTaps
    case testFilter
    case testMotion
    case testWelcome
    case testAvailable
    case testStable
    case testSecure
    case testReadOnly
    case gestureUnavailable
    case mouseSettings
    case keyboardGuide
    case testGestures
    case gestureWaiting
}

func tr(_ key: UIString) -> String {
    Bundle.main.localizedString(forKey: key.rawValue, value: nil, table: nil)
}

func tr(_ key: UIString, _ value: String) -> String {
    tr(key).replacingOccurrences(of: "%@", with: value)
}

func localizedFlag(_ flag: Bool) -> String { tr(flag ? .yes : .no) }
