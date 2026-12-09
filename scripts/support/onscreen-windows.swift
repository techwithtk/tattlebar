import CoreGraphics
import Foundation

// Prints one line per ordinary window (layer 0) that the given process has on screen:
//   <width> <height> <x> <y>
// With --all it lists every window of the process, panels included, and adds the layer:
//   <width> <height> <x> <y> layer <n>      (the dropdown under a menu-bar icon is layer 101)
// It asks the window server, so it reports what is really on screen, from outside the app.
// It reads no window titles and no pixels, so it needs no permission.

let arguments = CommandLine.arguments.dropFirst().filter { $0 != "--all" }
let everyLayer = CommandLine.arguments.contains("--all")
guard arguments.count == 1, let pid = Int(arguments[arguments.startIndex]) else {
    FileHandle.standardError.write(Data("usage: onscreen-windows PID [--all]\n".utf8))
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows {
    guard (window[kCGWindowOwnerPID as String] as? Int) == pid,
          let layer = window[kCGWindowLayer as String] as? Int, everyLayer || layer == 0,
          let bounds = window[kCGWindowBounds as String] as? [String: Any] else { continue }
    func number(_ key: String) -> Int { Int((bounds[key] as? Double) ?? 0) }
    print("\(number("Width")) \(number("Height")) \(number("X")) \(number("Y"))" + (everyLayer ? " layer \(layer)" : ""))
}
