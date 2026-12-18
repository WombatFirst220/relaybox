import RelayboxCore
import SwiftUI

/// The field „Modell“ of one role: shows the stored name (empty: placeholder „Standard der KI“), saves on Return or when
/// the field is left. A name of the wrong form gets a red frame and the sentence of `ModelName.problem` – nothing is
/// saved then, the stored value stays. Give it `.id(<AI>)`, so a new AI of the role shows the model entered for it.
/// Beside it the menu „Vorschläge“ (`ModelSuggestions`, a help – never the only choice): a chosen name is put into the
/// field and saved; below the names, in grey, where the AI shows its names. The app never runs `agy models`.
struct ModelField: View {
    let title: String
    /// What VoiceOver calls the field.
    let accessibilityName: String
    /// The AI the model is for (in the tooltip).
    let driveLabel: String
    /// The stored name (`""` without one).
    let stored: String
    /// The suggestions for the AI (`ModelSuggestions.list`) and the grey line under them (`ModelSuggestions.hint`).
    var suggestions: [String] = []
    var hint: String?
    /// Saves the trimmed text (`""`: remove the entry); returns why it wasn't saved.
    let save: (String) async -> String?

    @State private var draft = ""
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                TextField(title, text: $draft, prompt: Text(DriveOverview.standardModel))
                    .focused($focused)
                    .onSubmit { commit() }
                    .onChange(of: focused) { _, now in if !now { commit() } }
                    .help("Das Modell, mit dem \(driveLabel) für diese Rolle startet. Leer: das Modell, das in \(driveLabel) selbst eingestellt ist.")
                    .accessibilityLabel(accessibilityName)
                    .overlay {
                        if problem != nil {
                            RoundedRectangle(cornerRadius: 5).stroke(Color.red, lineWidth: 1.5).allowsHitTesting(false)
                        }
                    }
                if !suggestions.isEmpty || hint != nil {
                    Menu("Vorschläge") {
                        ForEach(suggestions, id: \.self) { name in
                            Button(name) {
                                draft = name
                                commit()
                            }
                        }
                        if let hint {
                            if !suggestions.isEmpty { Divider() }
                            // a Text in a menu shows grey and can't be chosen
                            Text(hint)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Vorschläge für Modelle von \(driveLabel) – jeder andere Name in der richtigen Form geht auch.")
                    .accessibilityLabel("Vorschläge für Modelle von \(driveLabel)")
                }
            }
            if let problem {
                Text(problem)
                    .font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { show(stored) }
        .onChange(of: stored) { _, new in if !focused { show(new) } }
    }

    /// A name stored by hand or by another version may be of the wrong form: shown as it is, with the sentence.
    private func show(_ value: String) {
        draft = value
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = text.isEmpty ? nil : ModelName.problem(text)
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, let sentence = ModelName.problem(text) {
            problem = sentence
            return
        }
        problem = nil
        guard text != stored.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        Task { if let error = await save(text) { problem = error } }
    }
}

/// „KI und Modelle für dieses Projekt …“ (context menu of a project): per role the AI and its model where the project
/// deviates from the settings for all projects – like `rb antriebe setzen … -p` and `rb antriebe modell … -p`. Only for
/// the person who sets it (the pool), not for the team.
struct ProjectDrivesSheet: View {
    @Environment(RelayboxStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let project: String
    /// The height of the main window's content: the sheet stays inside the window (its list scrolls instead).
    var windowHeight: CGFloat = 760

    /// Why the last change wasn't saved (red, above the buttons).
    @State private var error: String?
    /// The reviewer was switched when „Bauen“ was set (orange, under „Prüfen“).
    @State private var reviewerNote: String?
    /// Roles where „Eigenes Modell:“ was chosen and no name is saved yet.
    @State private var customRoles: Set<DriveRole> = []
    @State private var confirmReset = false

    /// 680 pt at most, else what the window leaves below its toolbar (72 pt), but at least 400 pt.
    static func height(windowHeight: CGFloat) -> CGFloat {
        min(680, max(400, windowHeight - 72))
    }

    /// The selection „Bitte wählen“ of an entered AI that can't be used.
    private static let invalidTag = "\u{1}ungueltig"

    var body: some View {
        let drives = store.drives(for: project)
        let global = store.globalDrives
        VStack(alignment: .leading, spacing: 12) {
            Text("KI und Modelle für „\(project)“").font(.title3.bold())
            Text("Hier weicht dieses Projekt von den Einstellungen für alle Projekte ab – bei der KI je Rolle und bei ihrem Modell. Das gilt nur für dich, nicht für andere im Team.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                ForEach(DriveRole.allCases, id: \.self) { role in
                    Section(role.label) { rows(role, drives: drives, global: global) }
                }
            }
            .formStyle(.grouped)
            if let error {
                Text(error)
                    .font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Alle zurücksetzen") { confirmReset = true }
                    .disabled(!store.organization.hasOwnDrivesOrModels(project))
                Spacer()
                Button("Fertig") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        // as tall as the five roles need, but never taller than the window below its toolbar: at 680 pt it reached
        // 32 pt past the bottom of a 1100 × 700 window (seen in the window)
        .frame(width: 580, height: Self.height(windowHeight: windowHeight))
        .confirmationDialog("KI und Modelle von „\(project)“ wieder wie in allen Projekten?", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("Zurücksetzen", role: .destructive) {
                Task {
                    error = await store.resetProjectDrives(project: project)
                    if error == nil { reviewerNote = nil; customRoles = [] }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    // MARK: one role

    @ViewBuilder private func rows(_ role: DriveRole, drives: EffectiveDrives, global: EffectiveDrives) -> some View {
        let options = driveOptions(role, drives: drives, global: global)
        Picker("KI", selection: Binding(
            get: { selectedDrive(role, drives: drives) },
            set: { setDrive(role, to: $0, drives: drives) }
        )) {
            ForEach(options, id: \.tag) { Text($0.label).tag($0.tag) }
        }
        .accessibilityLabel("KI für \(role.label) in \(project)")

        if case .invalid(let stored)? = drives.sources[role] {
            Text("Hier ist eine KI eingetragen, die diese Fassung nicht kennt oder die für diese Rolle nicht erlaubt ist („\(stored)“) – bitte neu wählen.")
                .font(.caption).foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            modelRows(role, drives: drives)
        }

        if role == .pruefen {
            if let reviewerNote {
                Text(reviewerNote)
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if case .adjusted(let from)? = drives.sources[.pruefen] {
                Text("Angepasst: \(DriveName.label(ofSlug: from)) ist vom selben Hersteller wie die Bau-KI dieses Projekts.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if role == .doku, drives.problem(.doku) == nil, let problem = drives.documentProblem {
            Text(problem)
                .font(.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// „Wie in allen Projekten (…)“ / „Standard der KI“ / „Eigenes Modell:“ – always for the AI the row has now.
    @ViewBuilder private func modelRows(_ role: DriveRole, drives: EffectiveDrives) -> some View {
        let drive = DriveName.of(role, in: drives.config)
        let stored = store.organization.models.perProject[project]?[role]?[drive.slug]
        let globalModel = ModelChoice.resolve(role: role, drive: drive.slug, project: nil, explicit: nil,
                                              settings: store.organization.models)
        let inherited: String = {
            if case .invalid = globalModel.source { return DriveOverview.invalidModel }
            return globalModel.model?.value ?? DriveOverview.standardModel
        }()
        let mode = customRoles.contains(role) ? "eigen" : Self.modelMode(stored)
        Picker("Modell", selection: Binding(
            get: { mode },
            set: { setModelMode(role, to: $0, drive: drive.slug) }
        )) {
            Text("Wie in allen Projekten (\(inherited))").tag("alle")
            Text(DriveOverview.standardModel).tag("standard")
            Text("Eigenes Modell:").tag("eigen")
        }
        .accessibilityLabel("Modell für \(role.label) in \(project)")
        .onChange(of: stored) { _, _ in storedModelChanged(role) }
        if mode == "eigen" {
            ModelField(title: "Eigenes Modell", accessibilityName: "Eigenes Modell für \(role.label) in \(project)",
                       driveLabel: drive.label, stored: Self.modelMode(stored) == "eigen" ? stored ?? "" : "",
                       suggestions: ModelSuggestions.list(for: drive.slug, settings: store.organization.models),
                       hint: ModelSuggestions.hint(for: drive.slug)) { text in
                // an emptied field means what its placeholder says: „Standard der KI“ (stored as "" for the project)
                let failed = await store.setModel(role: role, drive: drive.slug, model: text, project: project)
                error = failed
                return failed
            }
            .id("\(role.rawValue)/\(drive.slug)")
        }
    }

    /// The stored model of `role` changed (saved here, reset, or from elsewhere): the selection follows it again. Not
    /// right after saving – the reload of `organize.json` comes later, and until then the field must stay where it is.
    private func storedModelChanged(_ role: DriveRole) {
        customRoles.remove(role)
    }

    private static func modelMode(_ stored: String?) -> String {
        guard let stored else { return "alle" }
        return stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "standard" : "eigen"
    }

    private func setModelMode(_ role: DriveRole, to mode: String, drive: String) {
        switch mode {
        case "eigen":
            customRoles.insert(role)
        default:
            customRoles.remove(role)
            Task { error = await store.setModel(role: role, drive: drive, model: mode == "standard" ? "" : nil, project: project) }
        }
    }

    // MARK: the AI of a role

    /// The entries of „KI“: „Wie in allen Projekten (…)“, then the AIs the role allows in this project – „Prüfen“ only
    /// another vendor than the project's builder (never Copilot), „Dokumentieren“ also „Wie Bauen in diesem Projekt“
    /// and never Copilot. An entered AI that is no entry (switched reviewer) is listed too, an invalid one as
    /// „Bitte wählen“.
    private func driveOptions(_ role: DriveRole, drives: EffectiveDrives,
                              global: EffectiveDrives) -> [(tag: String, label: String)] {
        let inheritedLabel: String
        if role == .doku, global.config.document == nil {
            inheritedLabel = "Wie in allen Projekten (wie Bauen)"
        } else {
            inheritedLabel = "Wie in allen Projekten (\(DriveName.of(role, in: global.config).label))"
        }
        var options: [(tag: String, label: String)] = [("", inheritedLabel)]
        switch role {
        case .bauen, .planen:
            options += DriveKind.allCases.map { ($0.cliSlug, $0.label) }
        case .pruefen:
            options += DriveRules.allowedReviewDrives(developedWith: drives.config.develop).map { ($0.cliSlug, $0.label) }
        case .design:
            options += DesignDrive.allCases.map { ($0.cliSlug, $0.label) }
        case .doku:
            options.append((DriveSettings.buildDriveWord, "Wie Bauen in diesem Projekt (\(drives.config.develop.label))"))
            options += DriveKind.allCases.filter(DriveRules.canDocument).map { ($0.cliSlug, $0.label) }
        }
        let selected = selectedDrive(role, drives: drives)
        if selected == Self.invalidTag {
            options.insert((Self.invalidTag, "Bitte wählen"), at: 0)
        } else if !options.contains(where: { $0.tag == selected }) {
            options.append((selected, DriveName.label(ofSlug: selected)))
        }
        return options
    }

    /// The project's entry as a short name (`""`: none, `invalidTag`: one that can't be used).
    private func selectedDrive(_ role: DriveRole, drives: EffectiveDrives) -> String {
        if case .invalid? = drives.sources[role] { return Self.invalidTag }
        guard let raw = drives.entries[role] else { return "" }
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch role {
        case .design: return DesignDrive.fromCLI(raw)?.cliSlug ?? word
        case .doku where word == DriveSettings.buildDriveWord: return word
        default: return DriveKind.fromCLI(raw)?.cliSlug ?? word
        }
    }

    private func setDrive(_ role: DriveRole, to tag: String, drives: EffectiveDrives) {
        guard tag != Self.invalidTag, tag != selectedDrive(role, drives: drives) else { return }
        let reviewerBefore = drives.config.review
        customRoles.remove(role)
        Task {
            let result = await store.setProjectDrive(role: role, project: project, drive: tag.isEmpty ? nil : tag)
            error = result.error
            if role == .bauen, result.error == nil {
                if let switched = result.switched, let builder = DriveKind.fromCLI(tag) {
                    reviewerNote = CLIDriveConfig.reviewerSwitchedMessage(from: reviewerBefore, to: switched, developer: builder)
                } else {
                    reviewerNote = nil
                }
            }
        }
    }
}
