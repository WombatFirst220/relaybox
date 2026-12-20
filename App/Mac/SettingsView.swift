import AppKit
import RelayboxCore
import SwiftUI

struct SettingsView: View {
    @Environment(RelayboxStore.self) private var store
    @State private var tab = "ki"
    /// Results of the last actions here – the main window's toast isn't visible from the settings.
    @State private var cliResult: ActionResult?
    @State private var poolResult: ActionResult?
    @State private var machineResult: ActionResult?
    @State private var projectsResult: ActionResult?
    /// The name typed in „Dieser Rechner“ – filled with the current name when the settings appear and after a rename.
    @State private var machineDraft = ""
    @AppStorage(RelayboxStore.checkUpdatesOnStartKey) private var checkOnStart = true
    @AppStorage(RelayboxStore.terminalAppKey) private var terminalApp = RelayboxStore.appleTerminalID

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            // Tab 1: KI & Terminal
            Form {
                Section("Terminal-Befehl (`rb`)") {
                    LabeledContent("Pfad") {
                        Text(store.rbBinaryPath()).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Button("`rb` in ~/.local/bin installieren") {
                        cliResult = store.installCLISymlink()
                    }
                    if let cliResult { resultLine(cliResult) }
                    Picker("Sitzungen öffnen in", selection: $terminalApp) {
                        // until the programs are found (and if none is): Terminal, as before
                        if store.terminalChoices.isEmpty {
                            Text("Terminal").tag(RelayboxStore.appleTerminalID)
                        }
                        ForEach(store.terminalChoices) { Text($0.name).tag($0.bundleID) }
                    }
                    .help("Das Programm, in dem „KI starten“ und die anderen Aktionen ihre Sitzung öffnen")
                }

                Section {
                    Picker("Bauen (Standard-KI zum Entwickeln)", selection: Binding(
                        get: { store.organization.cli.develop },
                        set: { store.setDevelopDrive($0) }
                    )) {
                        ForEach(DriveKind.allCases) { Text($0.label).tag($0) }
                    }
                    modelField(.bauen)

                    Picker(DriveRole.planen.label, selection: Binding(
                        get: { store.organization.cli.plan },
                        set: { store.setDrive(\.plan, $0) }
                    )) {
                        ForEach(DriveKind.allCases) { Text($0.label).tag($0) }
                    }
                    modelField(.planen)

                    let allowedReviewers = DriveRules.allowedReviewDrives(developedWith: store.organization.cli.develop)
                    Picker("Prüfen (Zweit-KI, immer anderer Hersteller)", selection: Binding(
                        get: { store.organization.cli.effectiveReview(developedWith: store.organization.cli.develop) },
                        set: { store.setDrive(\.review, $0) }
                    )) {
                        ForEach(allowedReviewers) { Text($0.label).tag($0) }
                    }
                    modelField(.pruefen)
                    Toggle("Prüf-KI darf Befehle ausführen (für Tests)", isOn: Binding(
                        get: { store.organization.cli.reviewMayRunCommands },
                        set: { store.setReviewMayRunCommands($0) }
                    ))
                    if store.organization.cli.develop == .copilot {
                        Text("Copilot kann mit Modellen mehrerer Hersteller laufen. Ist für Copilot ein Modell eingestellt, schlägt Relaybox dessen Hersteller vor – sonst fragt es beim Prüfen danach.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("Design & Bilder", selection: Binding(
                        get: { store.organization.cli.effectiveDesign },
                        set: { store.setDesignDrive($0) }
                    )) {
                        ForEach(DesignDrive.allCases) { Text($0.label).tag($0) }
                    }
                    modelField(.design)
                    Text("Erlaubt sind GPT, Gemini oder Claude Design – nicht Claude Code selbst.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if store.organization.cli.effectiveDesign == .claudeDesign {
                        Text(ClaudeDesignCheck.settingsNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Picker(DriveRole.doku.label, selection: Binding(
                        get: { store.organization.cli.document },
                        set: { store.setDocumentDrive($0) }
                    )) {
                        Text("Wie Bauen (\(store.globalDrives.config.develop.label))").tag(DriveKind?.none)
                        ForEach(documentDrives) { Text($0.label).tag(DriveKind?.some($0)) }
                    }
                    if store.globalDrives.config.document == nil, let problem = store.globalDrives.documentProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    modelField(.doku)

                    // how much the AI of a role may do on its own in the terminal (V-4)
                    ForEach(RightsLevel.roles, id: \.self) { role in
                        Picker("Rechte beim \(role == .bauen ? "Bauen" : role == .planen ? "Planen" : "Design")", selection: Binding(
                            get: { store.organization.rights.resolve(role: role, project: nil).level },
                            set: { store.setRights(role: role, level: $0) }
                        )) {
                            ForEach(RightsLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                    }
                    Text("Relaybox gibt die Stufe der KI beim Start mit (Claude Code, Codex, Antigravity). „Volle Rechte“ führt alles ohne Rückfrage aus. Im Terminal: rb antriebe rechte <Rolle> <Stufe>.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Toggle("Nach bestandener Prüfung automatisch als Fertig markieren", isOn: Binding(
                        get: { store.organization.cli.autoMergeAfterGreenReview },
                        set: { store.setAutoMerge($0) }
                    ))
                    if let error = store.settingsError {
                        resultLine(ActionResult(ok: false, text: error))
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Welche KI macht was?")
                        Text("Im Terminal stellt `rb antriebe` dasselbe ein (bauen, planen, pruefen, design, doku).")
                            .font(.caption).foregroundStyle(.secondary)
                            .fontWeight(.regular)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Relaybox prüft nicht, ob es ein Modell gibt – das sagt die KI beim Start. Im Terminal: rb antriebe modell <Rolle> <Modell>.")
                        Text("Das gilt für alle Projekte. Für ein einzelnes Projekt: Rechtsklick auf das Projekt › „KI und Modelle für dieses Projekt …“."
                             + (DriveMessages.projectsDeviatingNote(store.projectsWithOwnDrives).map { " " + $0 } ?? ""))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("KI & Terminal", systemImage: "terminal") }
            .tag("ki")

            // Tab 2: Pool & Rechner
            Form {
                Section("Gemeinsamer Pool-Ordner") {
                    LabeledContent("Aktueller Pool") {
                        Text(store.config?.poolPath ?? "nicht eingerichtet")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    // where the pool lies (sync service, network or cloud drive) – nothing for an ordinary local folder
                    if store.config != nil, let line = PoolPresenceNotice.settingsLine(store.poolLocation) {
                        Text(line)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(store.poolLocation.mount.map { "Dateisystem \($0)" } ?? "")
                    }
                    HStack(spacing: 10) {
                        Button("Pool umziehen …") {
                            pickFolder(title: "Neuen Pool-Ordner wählen") { movePool(to: $0) }
                        }
                        .disabled(store.config == nil || store.busyMessage != nil)
                        Button("Bestehenden Pool wählen …") {
                            pickFolder(title: "Pool-Ordner wählen") { path in
                                Task { if let r = await store.setPool(path: path) { poolResult = r } }
                            }
                        }
                    }
                    if let moving = store.busyMessage, moving == RelayboxStore.movingPoolMessage {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(moving).font(.caption).foregroundStyle(.secondary)
                        }
                    } else if let poolResult {
                        resultLine(poolResult)
                    }
                }

                if !store.detectedSyncFolders.isEmpty {
                    Section {
                        WrappingRow(spacing: 8) {
                            ForEach(store.detectedSyncFolders) { folder in
                                Button("\(store.label(for: folder)) …") {
                                    pickFolder(title: "Neuen Pool-Ordner wählen", startingAt: folder.path) {
                                        movePool(to: $0)
                                    }
                                }
                                .help("„Pool umziehen …“ in \(folder.path) beginnen")
                            }
                        }
                        .disabled(store.config == nil || store.busyMessage != nil)
                    } header: {
                        Text("Erkannte Sync-Ordner")
                    } footer: {
                        Text("Öffnet „Pool umziehen …“ in diesem Ordner.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("Dieser Rechner") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Name")
                            Spacer()
                            TextField("Name", text: $machineDraft)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 200)
                                .onSubmit { if canRename { rename() } }
                            Button("Ändern") { rename() }
                                .disabled(!canRename)
                        }
                        Text("Unter diesem Namen sichert „Stand sichern“ deine Arbeit. Jeder Rechner braucht einen eigenen Namen.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if store.busyMessage == RelayboxStore.renamingMessage {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(RelayboxStore.renamingMessage).font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let machineResult {
                            resultLine(machineResult)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Projekte-Ordner")
                            Spacer()
                            Text(store.config.map { RelayboxPaths.tildePath($0.projectsDir) } ?? "nicht eingerichtet")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Button("Ändern …") {
                                pickFolder(title: "Ordner wählen", startingAt: store.config?.projectsDir) {
                                    projectsResult = store.setProjectsFolder($0)
                                }
                            }
                            .disabled(store.config == nil || store.projectsFolderFromEnvironment)
                        }
                        Text("Hier liegen deine Projekte auf diesem Mac; hierhin holt Relaybox Projekte von anderen Rechnern.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if store.projectsFolderFromEnvironment {
                            Text("Für diesen Start von außen vorgegeben.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let projectsResult { resultLine(projectsResult) }
                    }
                }

                Section("Updates") {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Beim Start nach einer neuen Fassung suchen", isOn: $checkOnStart)
                        Text("Fragt dafür einmal bei GitHub nach – sonst nimmt Relaybox von sich aus keine Verbindung auf.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text("Version \(RelayboxStore.appVersion)")
                            Spacer()
                            Button("Nach neuer Fassung suchen") { Task { await store.checkForUpdates() } }
                                .disabled(store.isCheckingUpdate)
                        }
                        updateLine
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Pool & Rechner", systemImage: "externaldrive") }
            .tag("pool")
        }
        .frame(width: 560, height: 720)
        .onAppear {
            machineDraft = store.currentMachineName
            // a Debug start value (`DebugStart`) chooses the tab once
            if let start = store.debugSettingsTab {
                tab = start
                store.debugSettingsTab = nil
            }
            #if DEBUG
            if let click = store.debugSettingsClick {
                store.debugSettingsClick = nil
                if click == "rb-installieren" {
                    cliResult = store.installCLISymlink()
                } else if click.lowercased().hasPrefix("rechner:") {
                    let name = String(click.dropFirst("rechner:".count))
                    machineDraft = name
                    rename(to: name)
                } else if click.lowercased() == "update-suchen" {
                    Task { await store.checkForUpdates() }
                } else if click.lowercased().hasPrefix("projekte-ordner:") {
                    let folder = String(click.dropFirst("projekte-ordner:".count))
                    projectsResult = store.projectsFolderFromEnvironment
                        ? ActionResult(ok: false, text: "Für diesen Start von außen vorgegeben – nicht geklickt.")
                        : store.setProjectsFolder(folder)
                }
            }
            #endif
        }
    }

    /// „Ändern“ next to the name: something typed that differs from the current name, and nothing else running.
    private var canRename: Bool {
        let typed = machineDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !typed.isEmpty && typed != store.currentMachineName && store.busyMessage == nil
    }

    private func rename(to typed: String? = nil) {
        machineResult = nil
        let typed = typed ?? machineDraft
        Task {
            let result = await store.renameMachine(to: typed)
            machineResult = result
            // after a rename: the name as it is used now (cleaned up); a refused name stays typed to correct it
            if result.ok { machineDraft = store.currentMachineName }
        }
    }

    /// The line under „Nach neuer Fassung suchen“: searching, up to date, a newer release (with its page) or no answer.
    @ViewBuilder private var updateLine: some View {
        if store.isCheckingUpdate {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Suche …").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            switch store.updateCheck {
            case .upToDate?:
                resultLine(ActionResult(ok: true, text: "Relaybox \(RelayboxStore.appVersion) ist aktuell."))
            case .available(let info)?:
                HStack(spacing: 8) {
                    Label("Neue Fassung \(info.version) verfügbar.", systemImage: "arrow.down.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    Link("Zur Download-Seite", destination: info.pageURL).font(.caption)
                }
            case .failed?:
                resultLine(ActionResult(ok: false, text: "GitHub war nicht erreichbar – später nochmal versuchen."))
            case nil:
                EmptyView()
            }
        }
    }

    /// One small line under a button: green with a check on success, orange with a warning sign otherwise.
    private func resultLine(_ result: ActionResult) -> some View {
        Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.caption)
            .foregroundStyle(result.ok ? Color.green : Color.orange)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    /// `startingAt`: the folder the picker opens in (a detected sync folder); nil: where it opened last time.
    /// „Pool umziehen …“: copies in the background; the line under the buttons says so meanwhile, then the result.
    private func movePool(to target: String) {
        poolResult = nil
        Task {
            if let r = await store.movePool(to: target) { poolResult = r }
        }
    }

    /// The AIs „Dokumentieren“ offers: never Copilot – unless it is stored already (by hand or another version), so the
    /// selection shows what is there.
    private var documentDrives: [DriveKind] {
        let allowed = DriveKind.allCases.filter(DriveRules.canDocument)
        if let stored = store.organization.cli.document, !allowed.contains(stored) { return allowed + [stored] }
        return allowed
    }

    /// „Modell“ under the AI of `role` (for all projects): the model entered for the AI the role has now.
    private func modelField(_ role: DriveRole) -> some View {
        let drive = DriveName.of(role, in: store.globalDrives.config)
        return ModelField(title: "Modell", accessibilityName: "Modell für \(role.label)", driveLabel: drive.label,
                          stored: store.organization.models.global[role]?[drive.slug] ?? "",
                          suggestions: ModelSuggestions.list(for: drive.slug, settings: store.organization.models),
                          hint: ModelSuggestions.hint(for: drive.slug)) { text in
            await store.setModel(role: role, drive: drive.slug, model: text.isEmpty ? nil : text)
        }
        .id("\(role.rawValue)/\(drive.slug)")
    }

    private func pickFolder(title: String, startingAt start: String? = nil, completion: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = title
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        if panel.runModal() == .OK, let url = panel.url {
            completion(url.path)
        }
    }
}

/// Lays its views out left to right and starts a new line when the next one doesn't fit (the detected sync folders).
private struct WrappingRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
