import Foundation

/// The prompt that sends an AI to build an item, and the reading of its answer – one place for `rb start` (a session
/// in the terminal) and the Relaybox-Dienst (a run without anyone watching, RF-58).
public enum BuildPrompt {
    /// Where the whole backlog of the project stands; added to every prompt of `rb start`.
    public static let backlogHint = "Das vollständige Projekt-Backlog findest du in `.relaybox/backlog.md` (oder per `rb ideen`)."

    /// What a run without anyone watching adds: no questions, commit locally, never push, and the lines it answers with.
    public static let unattendedRules = "Arbeite ohne Rückfragen. Committe lokal, pushe nicht. Antworte am Ende mit `ORDNER: <absoluter Pfad des Arbeitsordners>` und `FERTIG: <Zusammenfassung>` oder `OFFEN: <was fehlt>`."

    /// The prompt for building `item`: its tag and title, description, acceptance criteria and how to work.
    /// `unattended` (the dienst) adds `unattendedRules`; `reviewFeedback` (a rework after the review gave the result
    /// back) says why, so the AI fixes exactly that. The project is the item's own (`item.project`).
    public static func text(item: WorkItem, unattended: Bool, reviewFeedback: String? = nil) -> String {
        var lines = ["Bearbeite Vorhaben \(item.tag): \(item.title)"]
        if !item.details.isEmpty { lines.append("\nBeschreibung:\n\(item.details)") }
        if !item.criteria.isEmpty {
            lines.append("\nAbnahmekriterien:\n" + item.criteria.map { "- \($0.text)" }.joined(separator: "\n"))
        }
        if let reason = feedbackReason(reviewFeedback) {
            lines.append("\nDie Prüfung hat das Ergebnis zurückgegeben: \(reason). Behebe das.")
        }
        if let handover = item.handoverText {
            lines.append("\nÜbergabe aus der letzten Sitzung:\n\(handover)")
        }
        var rules = "\nArbeitsweise:\n- Committe deine fertige Umsetzung lokal (z. B. `\(item.tag): \(item.title)`), ohne zu pushen und ohne nach PR/Merge zu fragen – Prüfung und Übernahme steuert Relaybox danach."
        if !unattended { rules += "\n" + handoverRule(tag: item.tag) }
        lines.append(rules)
        lines.append("\n\(backlogHint)")
        if unattended { lines.append("\n\(unattendedRules)") }
        return lines.joined(separator: "\n")
    }

    /// The line that asks a session in the terminal to leave a handover for the next one (`rb uebergabe`).
    public static func handoverRule(tag: String) -> String {
        "- Bevor du aufhörst (oder wenn ich die Sitzung beenden will): halte den Stand für die nächste Sitzung fest – "
            + "`rb uebergabe \(tag) \"<Stand · offen · nächste Schritte>\"` (kurz, ohne Geheimnisse)."
    }

    /// A free task of `rb start` (no item): the text as typed, then where the backlog stands.
    public static func freeText(_ task: String) -> String {
        "\(task)\n\n\(backlogHint)"
    }

    /// The review's reason without blanks around it and without a closing full stop (the sentence adds its own);
    /// nil when there is none.
    static func feedbackReason(_ feedback: String?) -> String? {
        guard var reason = feedback?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else { return nil }
        while reason.hasSuffix(".") { reason.removeLast() }
        reason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? nil : reason
    }

    // MARK: The answer

    /// What a run without anyone watching answered: the folder it says it worked in, and either what it finished or
    /// what is still missing. Each is the rest of the *last* line with that word (Markdown marks at the start of a line
    /// don't count), nil when there is none or it is empty – an echoed instruction earlier in the output never wins.
    /// The caller decides: `open` set means not finished, even when `done` is set too.
    public struct Result: Equatable, Sendable {
        public var folder: String?
        public var done: String?
        public var open: String?

        public init(folder: String? = nil, done: String? = nil, open: String? = nil) {
            self.folder = folder
            self.done = done
            self.open = open
        }
    }

    public static func parseResult(_ output: String) -> Result {
        let marks = CharacterSet(charactersIn: "*`_#>- \t")
        let lines = output.components(separatedBy: .newlines)
            .map { String($0.unicodeScalars.drop { marks.contains($0) }) }
        func rest(after word: String) -> String? {
            guard let line = lines.last(where: { $0.uppercased().hasPrefix(word) }) else { return nil }
            let text = line.dropFirst(word.count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "*` \t"))
            return text.isEmpty ? nil : text
        }
        return Result(folder: ReviewVerdict.parseWorkFolder(output), done: rest(after: "FERTIG:"), open: rest(after: "OFFEN:"))
    }
}
