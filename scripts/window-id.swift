import CoreGraphics

// Prints the app's on-screen main window for `screencapture -l`.
let pid = Int32(CommandLine.arguments[1])!
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
let main = windows.first { window in
    let bounds = window[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
    return (window[kCGWindowOwnerPID as String] as? Int32) == pid && (window[kCGWindowLayer as String] as? Int) == 0
        && (bounds["Width"] ?? 0) >= 600 && (bounds["Height"] ?? 0) >= 400
}
if let main { print(main[kCGWindowNumber as String]!) }
