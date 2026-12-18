import Foundation

// What rb, the cockpit and the app show and do about the Relaybox-Dienst (RF-63, RF-64) – pure functions and the few
// writes a person makes (release, take back, stop). rb and the app only write permission and markers and show the
// state; they never start a build.

/// The short mark of an item the Relaybox-Dienst works on, in lists (`rb ideen`, cockpit, app cards).
public enum DienstBadge: Equatable, Sendable {
    /// Released for this dienst, not started yet.
    case released(dienst: String)
    /// The dienst builds it.
    case building(dienst: String)
    /// The dienst's run failed.
    case failed(dienst: String)

    public var dienst: String {
        switch self {
        case .released(let d), .building(let d), .failed(let d): d
        }
    }

    /// In the terminal: „freigegeben“, „Dienst baut“, „Dienst: Fehler“.
    public var text: String {
        switch self {
        case .released: "freigegeben"
        case .building: "Dienst baut"
        case .failed: "Dienst: Fehler"
        }
    }

    /// On a card of the app: „Zum Bauen freigegeben“, „Wird von „bauserver“ gebaut“, „Fehler beim Bauen“.
    public var label: String {
        switch self {
        case .released: "Zum Bauen freigegeben"
        case .building(let d): "Wird von „\(d)“ gebaut"
        case .failed: "Fehler beim Bauen"
        }
    }

    /// What VoiceOver says: the label with the dienst where the label doesn't name it.
    public var accessibilityLabel: String {
        switch self {
        case .released(let d): "Zum Bauen freigegeben für „\(d)“"
        case .building: label
        case .failed(let d): "Fehler beim Bauen auf „\(d)“"
        }
    }
}

public extension DienstState {
    /// The mark of the item in lists; nil when nothing is to be marked (no dienst, built and uploaded – the review
    /// mark says the rest –, stopped).
    var badge: DienstBadge? {
        switch phase {
        case .freigegeben(let d): .released(dienst: d)
        case .baut(let d): .building(dienst: d)
        case .fehler(let d, _): .failed(dienst: d)
        case .keine, .fertig, .abgebrochen: nil
        }
    }

    /// One sentence for the detail views (`rb show`, cockpit, app): „Zum Bauen freigegeben für „bauserver““, „Wird von
    /// „bauserver“ gebaut – Abbruch angefordert“, „Fertig gebaut von „bauserver“ – Vorschlag zum Übernehmen: <Adresse>“
    /// …; nil without a dienst.
    public var summary: String? {
        switch phase {
        case .keine:
            return nil
        case .freigegeben(let d):
            var text = "Zum Bauen freigegeben für „\(d)“"
            if stopRequested { text += " – Abbruch angefordert" } else if pausedNote != nil { text += " – heute nicht mehr (Tagesgrenze)" }
            return text
        case .baut(let d):
            return "Wird von „\(d)“ gebaut" + (stopRequested ? " – Abbruch angefordert" : "")
        case .fertig(let d, let address):
            return "Fertig gebaut von „\(d)“" + (address.map { " – Vorschlag zum Übernehmen: \($0)" } ?? " – Zweig hochgeladen")
        case .fehler(let d, let text):
            return "Fehler beim Bauen auf „\(d)“" + (text.isEmpty ? "" : ": \(text)")
        case .abgebrochen(let d):
            return "Bauen auf „\(d)“ abgebrochen – der Zwischenstand ist gesichert"
        }
    }

    /// Before a person starts an AI on an item the dienst builds: „V-12 wird gerade von „bauserver“ gebaut. Trotzdem
    /// hier starten?“; nil when the dienst doesn't build it.
    func startAnywayQuestion(tag: String) -> String? {
        guard case .baut(let d) = phase else { return nil }
        return "\(tag) wird gerade von „\(d)“ gebaut. \(Self.startAnywayAsk)"
    }

    /// The end of `startAnywayQuestion` (it stays whole in a narrow bottom line).
    static let startAnywayAsk = "Trotzdem hier starten?"
}

// MARK: - The list of `rb dienst`

public extension DienstRunRecord {
    /// „baut seit 12 Minuten“, „wird geprüft“, „wird dokumentiert“, „wird vorbereitet“, „wird hochgeladen“, „wird ausgeliefert“, „beginnt
    /// gleich“ – the phase in everyday words (`rb dienst`, the web page).
    func phaseText(now: Date) -> String {
        switch phase {
        case .wartet: return "beginnt gleich"
        case .vorbereiten: return "wird vorbereitet"
        case .bauen:
            guard let since else { return "baut" }
            return "baut " + DienstStatus.sinceText(since, now: now)
        case .pruefen: return "wird geprüft"
        case .dokumentieren: return "wird dokumentiert"
        case .hochladen: return "wird hochgeladen"
        case .ausliefern: return "wird ausgeliefert"
        case nil: return "läuft"
        }
    }
}

public extension DienstStatus {
    /// Under the list of `rb dienst`: a dienst without a pool (RF-66) writes no sign of life anyone else could read.
    static let withoutPoolHint = "Dienste ohne Pool erscheinen hier nicht – ihren Zustand zeigt das Vorhaben."

    /// „seit weniger als einer Minute“, „seit 1 Minute“, „seit 12 Minuten“.
    static func sinceText(_ since: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(since) / 60))
        switch minutes {
        case 0: return "seit weniger als einer Minute"
        case 1: return "seit 1 Minute"
        default: return "seit \(minutes) Minuten"
        }
    }

    /// „heute 3 von 10 Läufen“ / „heute 3 Läufe (keine Grenze)“; nil when the file doesn't name the limit.
    var runsText: String? {
        guard let limit = runsPerDay else { return nil }
        if limit == 0 { return "heute \(runsToday) \(runsToday == 1 ? "Lauf" : "Läufe") (keine Grenze)" }
        return "heute \(runsToday) von \(limit) Läufen"
    }

    /// „20:15“ for a sign of life today, „15.12. 20:15“ for an older one.
    static func timeText(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = calendar.isDate(date, inSameDayAs: now) ? "HH:mm" : "dd.MM. HH:mm"
        return f.string(from: date)
    }

    /// One line of `rb dienst`: „bauserver · baut V-12 (wetterstation) seit 12 Minuten · heute 3 von 10 Läufen“,
    /// „bauserver · bereit“, „bauserver · meldet sich nicht mehr (zuletzt 20:15)“. `itemTag` is the V-Nr of the item it
    /// builds (nil: the id as written), `phaseSince` when its run file says how long the phase runs.
    func line(now: Date, itemTag: String? = nil, phaseSince: Date? = nil, calendar: Calendar = .current) -> String {
        var parts = [name]
        if let readProblem {
            parts.append("Status nicht lesbar (\(readProblem))")
            return parts.joined(separator: " · ")
        }
        if !isAlive(now: now) {
            parts.append(heartbeat.map { "meldet sich nicht mehr (zuletzt \(Self.timeText($0, now: now, calendar: calendar)))" }
                ?? "hat sich noch nicht gemeldet")
            return parts.joined(separator: " · ")
        }
        if let running {
            let what = "\(itemTag ?? running.item) (\(running.project))"
            switch DienstRunRecord.Phase(rawValue: running.phase) {
            case .bauen: parts.append("baut \(what)" + (phaseSince.map { " " + Self.sinceText($0, now: now) } ?? ""))
            case .vorbereiten: parts.append("bereitet \(what) vor")
            case .pruefen: parts.append("prüft \(what)")
            case .dokumentieren: parts.append("dokumentiert \(what)")
            case .hochladen: parts.append("lädt \(what) hoch")
            case .ausliefern: parts.append("liefert \(what) aus")
            case .wartet: parts.append("beginnt gleich mit \(what)")
            case nil: parts.append("arbeitet an \(what)")
            }
        } else {
            parts.append("bereit")
        }
        if let runs = runsText { parts.append(runs) }
        return parts.joined(separator: " · ")
    }

    /// „„bauserver“ meldet sich nicht mehr (zuletzt 20:15).“ for the app and the hint after a release; nil while it is
    /// alive.
    func silentNotice(now: Date, calendar: Calendar = .current) -> String? {
        guard !isAlive(now: now) else { return nil }
        if let heartbeat {
            return "„\(name)“ meldet sich nicht mehr (zuletzt \(Self.timeText(heartbeat, now: now, calendar: calendar)))."
        }
        return "„\(name)“ hat sich noch nicht gemeldet."
    }
}

// MARK: - Releasing, taking back, stopping

/// What a person asks of the dienst at an item.
public enum DienstItemAction: Equatable, Sendable {
    /// Release for this dienst (`[dienst:freigabe:<Dienst>]`).
    case release(dienst: String)
    /// Take the release back (`[dienst:zurueck:<Dienst>]`, the dienst it was released for).
    case withdraw
    /// Ask the running build to stop (`[dienst:stopp:<Dienst>]`, the dienst that builds).
    case stop
}

public enum DienstActions {
    /// Whether `item` may be released now: open (not done, not deleted) and neither released nor being built.
    public static func canRelease(_ item: WorkItem) -> Bool {
        guard !item.isDiscarded, item.stage != .done else { return false }
        switch DienstState.of(item).phase {
        case .keine, .fertig, .fehler, .abgebrochen: return true
        case .freigegeben, .baut: return false
        }
    }

    /// `Für <Projekt> ist kein Relaybox-Dienst erlaubt.`
    public static func noneAllowed(project: String) -> String {
        "Für \(project) ist kein Relaybox-Dienst erlaubt."
    }

    /// The dienst a release goes to: the one named (it must be allowed), else the only allowed one. Several allowed and
    /// none named: the sentence says to name one (`rb` asks with `--dienst`, the cockpit and the app with a choice).
    public static func target(permission: DienstPermission, named: String?, project: String,
                              tag: String) -> Result<String, DienstSentence> {
        let allowed = permission.allowedServices
        if let named {
            let name = named.trimmingCharacters(in: .whitespaces)
            guard allowed.contains(name) else {
                return .failure(DienstSentence("Für \(project) ist „\(name)“ nicht erlaubt. Erlauben: rb dienst erlauben \(name)"))
            }
            return .success(name)
        }
        switch allowed.count {
        case 0:
            return .failure(DienstSentence(noneAllowed(project: project) + " Erlauben: rb dienst erlauben <Name>"))
        case 1:
            return .success(allowed[0])
        default:
            return .failure(DienstSentence("Für \(project) sind mehrere Dienste erlaubt (\(allowed.joined(separator: ", "))). "
                + "Bitte einen nennen: rb freigeben \(tag) --dienst <Name>"))
        }
    }

    /// Why `action` doesn't fit `item` as it is now; nil when it does. `machine`-independent – the same check runs
    /// again on the item as it is read for the change. `onlyFor`: the change must be about this dienst (the web page of
    /// a dienst takes back and stops only its own); `commands` false leaves out the hints at `rb` commands.
    public static func problem(_ action: DienstItemAction, item: WorkItem, onlyFor dienst: String? = nil,
                               commands: Bool = true) -> String? {
        let state = DienstState.of(item)
        switch action {
        case .release:
            if item.stage == .done { return "\(item.tag) ist schon fertig." }
            if item.isDiscarded { return "\(item.tag) ist gelöscht." }
            switch state.phase {
            case .freigegeben(let d): return "\(item.tag) ist schon zum Bauen freigegeben für „\(d)“."
            case .baut(let d): return "\(item.tag) wird gerade von „\(d)“ gebaut."
            default: return nil
            }
        case .withdraw:
            switch state.phase {
            case .freigegeben(let d) where dienst != nil && d != dienst:
                return "\(item.tag) ist für „\(d)“ zum Bauen freigegeben, nicht für „\(dienst ?? "")“."
            case .freigegeben: return nil
            case .baut: return "\(item.tag) wird schon gebaut" + (commands ? " – abbrechen: rb dienst abbrechen \(item.tag)" : ".")
            default: return "\(item.tag) ist nicht zum Bauen freigegeben."
            }
        case .stop:
            switch state.phase {
            case .baut(let d) where dienst != nil && d != dienst:
                return "\(item.tag) wird von „\(d)“ gebaut, nicht von „\(dienst ?? "")“."
            case .baut where state.stopRequested: return "Der Abbruch von \(item.tag) ist schon angefordert."
            case .baut: return nil
            case .freigegeben:
                return "\(item.tag) wird noch nicht gebaut" + (commands ? " – Freigabe zurücknehmen: rb freigeben \(item.tag) --zurueck" : ".")
            default: return "\(item.tag) wird gerade nicht vom Relaybox-Dienst gebaut."
            }
        }
    }

    /// The note `action` writes at `item` (checked with `problem` first): the marker names the dienst it is about.
    public static func note(_ action: DienstItemAction, item: WorkItem, machine: String, date: Date = Date()) -> ItemNote? {
        let text: String
        switch (action, DienstState.of(item).phase) {
        case (.release(let d), _): text = DienstMarker.release(dienst: d)
        case (.withdraw, .freigegeben(let d)): text = DienstMarker.withdraw(dienst: d)
        case (.stop, .baut(let d)): text = DienstMarker.stop(dienst: d)
        default: return nil
        }
        return ItemNote(date: date, machine: machine, text: text)
    }

    /// The sentence after the change: „V-12 ist zum Bauen freigegeben für „bauserver“.“, „Die Freigabe von V-12 ist
    /// zurückgenommen.“, „Abbruch von V-12 ist angefordert – „bauserver“ sichert den Zwischenstand.“
    public static func doneText(_ action: DienstItemAction, tag: String, dienst: String) -> String {
        switch action {
        case .release: "\(tag) ist zum Bauen freigegeben für „\(dienst)“."
        case .withdraw: "Die Freigabe von \(tag) ist zurückgenommen."
        case .stop: "Abbruch von \(tag) ist angefordert – „\(dienst)“ sichert den Zwischenstand."
        }
    }
}

public extension TaskPool {
    /// Writes the note of `action` at the item `id` of `project` – checked again on the item as it is read for the
    /// change (a list may be old). Returns the item afterwards and the dienst the note names; nil when the item is
    /// gone. Throws `DienstSentence` when the action doesn't fit any more, and the pool's errors. The stage never
    /// changes (the dienst sets „Bauen“ when it starts).
    /// `onlyFor` and `commands` as in `DienstActions.problem` (the web page of a dienst).
    @discardableResult
    func applyDienstAction(_ action: DienstItemAction, id: String, project: String, machine: String,
                           date: Date = Date(), onlyFor only: String? = nil,
                           commands: Bool = true) throws -> (item: WorkItem, dienst: String)? {
        var dienst = ""
        let updated = try update(id: id, project: project) { current in
            if let problem = DienstActions.problem(action, item: current, onlyFor: only, commands: commands) {
                throw DienstSentence(problem)
            }
            guard let note = DienstActions.note(action, item: current, machine: machine, date: date),
                  case .dienst(_, let name) = note.kind else { throw DienstSentence("\(current.tag) lässt sich gerade nicht ändern.") }
            dienst = name
            current.notes.append(note)
        }
        return updated.map { ($0, dienst) }
    }
}
