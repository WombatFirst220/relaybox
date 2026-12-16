import RelayboxCore
import SwiftUI

/// A project's state as symbol, colour and sentence – the same in the sidebar and in the board's branch chip.
/// The sentence is the tooltip and what VoiceOver reads, so the state never depends on the colour alone.
func projectState(_ status: GitSync.ProjectGitStatus?) -> (symbol: String, color: Color, text: String) {
    guard let status else {
        return ("circle.dotted", .secondary, "Zustand wird geprüft …")
    }
    if !status.existsLocally {
        return ("arrow.down.circle", .secondary, "Liegt auf diesem Mac noch nicht vor")
    }
    switch status.dirtyCount {
    case 0: return ("checkmark.circle.fill", .green, "Keine offenen Änderungen")
    case 1: return ("pencil.circle.fill", .orange, "1 geänderte Datei noch nicht gesichert")
    case let n: return ("pencil.circle.fill", .orange, "\(n) geänderte Dateien noch nicht gesichert")
    }
}

/// „1 offenes Vorhaben“ / „n offene Vorhaben“ (nil for none) – for the count next to a project.
func openItemsText(_ count: Int) -> String? {
    switch count {
    case ..<1: return nil
    case 1: return "1 offenes Vorhaben"
    default: return "\(count) offene Vorhaben"
    }
}

/// The line under the heading of the board's „Stand von …“ popover: the branch and how many files are changed –
/// „Zweig main · 2 geänderte Dateien“ / „… · 1 geänderte Datei“ / „… · keine offenen Änderungen“.
/// Deliberately not „alles gesichert“ at 0: only files not yet recorded are counted, recorded but not yet saved
/// work would wrongly count as saved.
func syncPopoverLine(_ status: GitSync.ProjectGitStatus?) -> String {
    guard let status else { return "Zustand wird geprüft …" }
    guard status.existsLocally else { return "Liegt auf diesem Mac noch nicht vor" }
    let branch = "Zweig \(status.branch)"
    switch status.dirtyCount {
    case 0: return "\(branch) · keine offenen Änderungen"
    case 1: return "\(branch) · 1 geänderte Datei"
    case let n: return "\(branch) · \(n) geänderte Dateien"
    }
}
