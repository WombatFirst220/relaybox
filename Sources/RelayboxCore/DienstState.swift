import Foundation

/// What a marker `[dienst:<Ereignis>:<Dienst>] …` in an item's history says. The Relaybox-Dienst keeps its whole state
/// at an item in such notes – no new fields (older versions drop unknown fields when saving, notes survive saving and
/// merging). An event this version doesn't know (a newer version) makes the note free text (`NoteKind.plain`).
public enum DienstEvent: String, CaseIterable, Equatable, Sendable {
    /// `[dienst:freigabe:<Dienst>] Zum Bauen freigegeben` – a person released the item for this dienst (rb, app, web page).
    case freigabe
    /// `[dienst:zurueck:<Dienst>] Freigabe zurückgenommen` – the release was taken back.
    case zurueck
    /// `[dienst:stopp:<Dienst>] Abbruch angefordert` – a person asked the running build to stop.
    case stopp
    /// `[dienst:start:<Dienst>] Bau gestartet (<KI-Label>[, Modell <Name>])` – the dienst began building.
    case start
    /// `[dienst:fertig:<Dienst>] Zweig <Name> hochgeladen. Vorschlag zum Übernehmen: <Adresse>` – built, checked, uploaded.
    case fertig
    /// `[dienst:ausgeliefert:<Dienst>] …` – the deploy command of the server ran.
    case ausgeliefert
    /// `[dienst:ausliefern-fehler:<Dienst>] …` – the deploy command failed.
    case ausliefernFehler = "ausliefern-fehler"
    /// `[dienst:fehler:<Dienst>] <ein Satz>` – the run failed.
    case fehler
    /// `[dienst:pause:<Dienst>] Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.` – the daily limit is reached;
    /// the item stays released.
    case pause
    /// `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert.` – the build was stopped.
    case abgebrochen
}

/// The notes rb, the app, the web page and the dienst write – the one place where a `[dienst:…]` marker is put
/// together. The dienst's name is made safe first (`DienstMarker.validName`); callers check the configured name with it
/// beforehand (a name that is empty after cleaning falls back to „dienst“ so the marker stays readable).
public enum DienstMarker {
    /// The name as it stands in a marker: `RelayboxConfig.sanitizedMachineName` (letters, digits, `-_.`), and a safe
    /// pool path component (`PoolPath.isSafeComponent`) with at least one letter or digit; nil when nothing usable is
    /// left („..“ or „ “ is no name).
    public static func validName(_ raw: String) -> String? {
        let name = RelayboxConfig.sanitizedMachineName(raw)
        guard PoolPath.isSafeComponent(name),
              name.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else { return nil }
        return name
    }

    /// True for a name a marker may carry as written: already clean (`validName` gives it back unchanged).
    static func isValidName(_ name: String) -> Bool { validName(name) == name }

    /// `[dienst:<Ereignis>:<Dienst>] <text>` – the text on one line (line breaks become blanks).
    public static func text(_ event: DienstEvent, dienst: String, _ text: String) -> String {
        let oneLine = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return "[dienst:\(event.rawValue):\(validName(dienst) ?? "dienst")]" + (oneLine.isEmpty ? "" : " \(oneLine)")
    }

    public static func release(dienst: String) -> String { text(.freigabe, dienst: dienst, "Zum Bauen freigegeben") }
    public static func withdraw(dienst: String) -> String { text(.zurueck, dienst: dienst, "Freigabe zurückgenommen") }
    public static func stop(dienst: String) -> String { text(.stopp, dienst: dienst, "Abbruch angefordert") }

    /// `Bau gestartet (<KI-Label>)`, with the model handed to the AI `Bau gestartet (<KI-Label>, Modell <Name>)`.
    public static func start(dienst: String, drive: DriveKind, model: ModelName? = nil) -> String {
        let model = AIRunner.takesModel(drive) ? model : nil
        return text(.start, dienst: dienst, "Bau gestartet (\(drive.label)\(model.map { ", Modell \($0.value)" } ?? ""))")
    }

    /// `Zweig <Name> hochgeladen.` and, when a proposal was opened, `Vorschlag zum Übernehmen: <Adresse>`.
    public static func finished(dienst: String, branch: String, proposal: String?) -> String {
        var sentence = "Zweig \(branch) hochgeladen."
        if let proposal, !proposal.trimmingCharacters(in: .whitespaces).isEmpty {
            sentence += " \(proposalLabel) \(proposal.trimmingCharacters(in: .whitespaces))"
        }
        return text(.fertig, dienst: dienst, sentence)
    }

    /// What stands before the address of the proposal in a `fertig` note (`DienstState` reads the address after it).
    static let proposalLabel = "Vorschlag zum Übernehmen:"

    public static func delivered(dienst: String, _ sentence: String = "Ausgeliefert.") -> String {
        text(.ausgeliefert, dienst: dienst, sentence)
    }

    public static func deliveryFailed(dienst: String, reason: String) -> String {
        text(.ausliefernFehler, dienst: dienst, reason)
    }

    public static func failed(dienst: String, sentence: String) -> String { text(.fehler, dienst: dienst, sentence) }

    /// `[dienst:fehler:<Dienst>] Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem Server unter dem lokalen
    /// Zweig <Zweig> (nicht hochgeladen).` – the run kept an old state in a local branch and goes on building. A warning
    /// in the shape of a `fehler` note (so the plan's wording stays): `DienstState` keeps `.baut` after it.
    public static func rescuedLocally(dienst: String, branch: String) -> String {
        failed(dienst: dienst, sentence: "\(rescueLead) unter dem lokalen Zweig \(branch) (nicht hochgeladen).")
    }

    /// How a `rescuedLocally` note begins – the run went on after it.
    static let rescueLead = "Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem Server"

    /// `Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.` (one run: „Heute ist schon 1 Lauf gelaufen …“).
    public static func paused(dienst: String, runsToday: Int) -> String {
        let runs = runsToday == 1 ? "ist schon 1 Lauf" : "sind schon \(runsToday) Läufe"
        return text(.pause, dienst: dienst, "Heute \(runs) gelaufen – weiter geht es morgen.")
    }

    public static func cancelled(dienst: String) -> String {
        text(.abgebrochen, dienst: dienst, "Bauen abgebrochen. Der Zwischenstand ist gesichert.")
    }

    /// Parses `<Ereignis>:<Dienst>` (the part between `[dienst:` and `]`); nil for an unknown event or a name that isn't
    /// clean – such a note stays free text.
    static func parse(_ inner: String) -> (event: DienstEvent, dienst: String)? {
        guard let sep = inner.firstIndex(of: ":"),
              let event = DienstEvent(rawValue: String(inner[..<sep])) else { return nil }
        let name = String(inner[inner.index(after: sep)...])
        guard isValidName(name) else { return nil }
        return (event, name)
    }
}

/// Where the Relaybox-Dienst stands with an item, read from its `[dienst:…]` notes – a pure function, the same in rb,
/// the app and the dienst. The newest note that sets a state decides (`freigabe`, `zurueck`, `start`, `fertig`,
/// `fehler`, `abgebrochen`); `stopp`, `pause`, `ausgeliefert` and `ausliefern-fehler` of the same dienst after it only
/// add to it, and so does the `fehler` note of a local rescue (`DienstMarker.rescuedLocally`) during a build. The stage of the item is no part of it (the dienst sets „Bauen“ itself when it starts).
public struct DienstState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// No dienst marker, or the release was taken back.
        case keine
        /// Released for this dienst, not yet started.
        case freigegeben(String)
        /// The dienst is building.
        case baut(String)
        /// Built and uploaded; `adresse` is the proposal to take it over (nil: only a branch was uploaded).
        case fertig(String, adresse: String?)
        /// The run failed with this sentence.
        case fehler(String, text: String)
        /// The build was stopped.
        case abgebrochen(String)
    }

    public var phase: Phase
    /// A stop was asked for after the release or the start (the dienst ends the build, or doesn't begin it).
    public var stopRequested: Bool
    /// The newest „Heute sind schon <n> Läufe gelaufen“ note after the release – the item waits until tomorrow.
    public var pausedNote: ItemNote?

    public init(phase: Phase, stopRequested: Bool = false, pausedNote: ItemNote? = nil) {
        self.phase = phase
        self.stopRequested = stopRequested
        self.pausedNote = pausedNote
    }

    /// The dienst the state is about; nil for `.keine`.
    public var dienst: String? {
        switch phase {
        case .keine: nil
        case .freigegeben(let d), .baut(let d), .fertig(let d, _), .fehler(let d, _), .abgebrochen(let d): d
        }
    }

    public static func of(_ item: WorkItem) -> DienstState {
        var state = DienstState(phase: .keine)
        for note in item.notes {
            guard case .dienst(let event, let dienst) = note.kind else { continue }
            let rest = note.marker.rest
            switch event {
            case .freigabe: state = DienstState(phase: .freigegeben(dienst))
            case .zurueck: state = DienstState(phase: .keine)
            case .start: state = DienstState(phase: .baut(dienst))
            case .fertig: state = DienstState(phase: .fertig(dienst, adresse: proposalAddress(rest)))
            case .fehler:
                // the local rescue of an old state doesn't end the build that goes on after it
                if state.phase == .baut(dienst), rest.hasPrefix(DienstMarker.rescueLead) { continue }
                state = DienstState(phase: .fehler(dienst, text: rest))
            case .abgebrochen: state = DienstState(phase: .abgebrochen(dienst))
            case .stopp:
                switch state.phase {
                case .freigegeben(dienst), .baut(dienst): state.stopRequested = true
                default: break
                }
            case .pause:
                if state.phase == .freigegeben(dienst) { state.pausedNote = note }
            case .ausgeliefert, .ausliefernFehler:
                break
            }
        }
        return state
    }

    /// The address after „Vorschlag zum Übernehmen:“ in a `fertig` note; nil without one.
    static func proposalAddress(_ rest: String) -> String? {
        guard let range = rest.range(of: DienstMarker.proposalLabel) else { return nil }
        let address = rest[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return address.isEmpty ? nil : address
    }
}
