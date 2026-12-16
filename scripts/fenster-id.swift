// Prints the window ID (for `screencapture -l`) of an app's window on screen.
// Usage: swift scripts/fenster-id.swift <PID> [Titel …]
//   With titles: the window whose title contains one of them (case ignored), otherwise the largest window of the
//   process.
//   Only normal windows (level 0); exits with 1 when there is none. Reading window titles needs the
//   "Bildschirmaufnahme" permission for the terminal.
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 2, let pid = Int32(args[1]) else {
    FileHandle.standardError.write(Data("Nutzung: fenster-id.swift <PID> [Titel …]\n".utf8))
    exit(2)
}
let titles = args.dropFirst(2).map { $0.lowercased() }.filter { !$0.isEmpty }

let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let windows = list.filter {
    ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
}
func area(_ w: [String: Any]) -> Double {
    let r = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (r["Width"] ?? 0) * (r["Height"] ?? 0)
}
let candidates = titles.isEmpty ? windows : windows.filter { w in
    let name = ((w[kCGWindowName as String] as? String) ?? "").lowercased()
    return titles.contains { name.contains($0) }
}
guard let best = candidates.max(by: { area($0) < area($1) }),
      let id = best[kCGWindowNumber as String] as? Int else { exit(1) }
print(id)
