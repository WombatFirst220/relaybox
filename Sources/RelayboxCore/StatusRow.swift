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

    public init(project: String, existsLocally: Bool, branch: String, dirtyCount: Int, aheadCount: Int, behindCount: Int,
                hasUpstream: Bool, openItems: Int) {
        self.project = TerminalText.fit(project, to: Self.projectWidth)
        self.existsLocally = existsLocally
        self.branch = existsLocally ? TerminalText.fit(branch, to: Self.branchWidth) : "–"
        self.files = dirtyCount > 0 ? "\(dirtyCount) geändert" : "unverändert"
        self.filesChanged = existsLocally && dirtyCount > 0
        self.state = TerminalText.fit(Self.stateText(ahead: aheadCount, behind: behindCount, hasUpstream: hasUpstream), to: Self.stateWidth)
        self.stateNeedsAttention = existsLocally && hasUpstream && (aheadCount > 0 || behindCount > 0)
        self.items = "\(openItems) offen"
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

    /// The column titles, padded like the rows.
    public static let headerCells = ["Projekt", "Branch", "Dateien", "Stand", "Vorhaben"]
}

extension TerminalText {
    /// Cuts plain text (no colour codes) to at most `width` columns: longer text ends with „…“.
    public static func fit(_ s: String, to width: Int) -> String {
        guard width > 0 else { return "" }
        guard self.width(s) > width else { return s }
        return prefix(s, width: width - 1) + "…"
    }
}
