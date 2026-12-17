import Foundation

/// One line of `rb status`: the cells as plain text (no colours), already cut to their column.
public struct StatusRow: Equatable, Sendable {
    public static let projectWidth = 24
    public static let branchWidth = 24
    public static let filesWidth = 16
    public static let stateWidth = 20

    /// Project name, cut to `projectWidth`.
    public let project: String
    /// Branch without brackets, cut to `branchWidth`; „–“ when the project isn't on this machine.
    public let branch: String
    public let existsLocally: Bool
    /// „unverändert“ / „N geändert“ (only meaningful when `existsLocally`).
    public let files: String
    public let filesChanged: Bool
    /// „aktuell“, „N voraus“, „N zurück“, „N voraus, M zurück“ – or „–“ without an upstream branch.
    public let state: String
    /// True for anything but „aktuell“ and „–“: work to upload or fetch.
    public let stateNeedsAttention: Bool
    /// „N offen“.
    public let items: String
    /// „N nur online“: item files of the project the sync service keeps only online (not opened, not counted in
    /// `items`) – nil when there are none.
    public let notLocal: String?
    /// „gemeinsam“, „gemeinsam, 2 warten“ … for a shared backlog (`BacklogStatus.statusWords`) – nil for a private one.
    public let shared: String?

    public init(project: String, existsLocally: Bool, branch: String, dirtyCount: Int, aheadCount: Int, behindCount: Int,
                hasUpstream: Bool, openItems: Int, notLocalItems: Int = 0, backlog: BacklogStatus = .private) {
        self.project = TerminalText.fit(project, width: Self.projectWidth, fill: nil)
        self.existsLocally = existsLocally
        self.branch = existsLocally ? TerminalText.fit(branch, width: Self.branchWidth, fill: nil) : "–"
        self.files = dirtyCount > 0 ? "\(dirtyCount) geändert" : "unverändert"
        self.filesChanged = existsLocally && dirtyCount > 0
        self.state = TerminalText.fit(Self.stateText(ahead: aheadCount, behind: behindCount, hasUpstream: hasUpstream), width: Self.stateWidth, fill: nil)
        self.stateNeedsAttention = existsLocally && hasUpstream && (aheadCount > 0 || behindCount > 0)
        self.items = "\(openItems) offen"
        self.notLocal = notLocalItems > 0 ? "\(notLocalItems) nur online" : nil
        self.shared = backlog.statusWords
    }

    /// How the branch stands against its upstream (as of the last fetch – `rb status` never asks the server).
    public static func stateText(ahead: Int, behind: Int, hasUpstream: Bool) -> String {
        guard hasUpstream else { return "–" }
        switch (ahead, behind) {
        case (0, 0): return "aktuell"
        case (_, 0): return "\(ahead) voraus"
        case (0, _): return "\(behind) zurück"
        default: return "\(ahead) voraus, \(behind) zurück"
        }
    }

    /// What the Relaybox-Dienst does with the open items of a project: „Dienst baut“, „2 freigegeben“, „1 Fehler beim
    /// Bauen“ (joined with „, “); nil when nothing.
    public static func dienstWords(_ items: [WorkItem]) -> String? {
        var building = 0, released = 0, failed = 0
        for item in items where !item.isDiscarded && item.stage != .done {
            switch DienstState.of(item).badge {
            case .building: building += 1
            case .released: released += 1
            case .failed: failed += 1
            case nil: break
            }
        }
        var parts: [String] = []
        if building > 0 { parts.append(building == 1 ? "Dienst baut" : "Dienst baut \(building)") }
        if released > 0 { parts.append("\(released) freigegeben") }
        if failed > 0 { parts.append("\(failed) Fehler beim Bauen") }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The column titles, padded like the rows.
    public static let headerCells = ["Projekt", "Branch", "Dateien", "Stand", "Vorhaben"]
}
