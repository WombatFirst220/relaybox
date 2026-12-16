import AppKit
import RelayboxCore
import SwiftUI

struct SettingsView: View {
    @Environment(RelayboxStore.self) private var store
    @State private var tab = "ki"
    /// Results of the last actions here – the main window's toast isn't visible from the settings.
    @State private var cliResult: ActionResult?
    @State private var poolResult: ActionResult?

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            // Tab 1: KI & CLI (rb)
            Form {
                Section("Terminal-Befehl (`rb`)") {
                    LabeledContent("Pfad") {
                        Text(store.rbBinaryPath()).font(.caption.monospaced()).textSelection(.enabled)
                    }
                    Button("`rb` in ~/.local/bin installieren") {
                        cliResult = store.installCLISymlink()
                    }
                    if let cliResult { resultLine(cliResult) }
                }

                Section("KI-Rollen & Regeln") {
                    Picker("Standard-Antrieb (Entwickeln)", selection: Binding(
                        get: { store.organization.cli.develop },
                        set: { store.setDevelopDrive($0) }
                    )) {
                        ForEach(DriveKind.allCases) { Text($0.label).tag($0) }
                    }

                    Picker("Planen & Feature-Split", selection: Binding(
                        get: { store.organization.cli.plan },
                        set: { store.setDrive(\.plan, $0) }
                    )) {
                        ForEach(DriveKind.allCases) { Text($0.label).tag($0) }
                    }

                    let allowedReviewers = DriveRules.allowedReviewDrives(developedWith: store.organization.cli.develop)
                    Picker("Zweit-KI-Prüfung (anderer Hersteller)", selection: Binding(
                        get: { store.organization.cli.effectiveReview(developedWith: store.organization.cli.develop) },
                        set: { store.setDrive(\.review, $0) }
                    )) {
                        ForEach(allowedReviewers) { Text($0.label).tag($0) }
                    }
                    Toggle("Prüf-KI darf Befehle ausführen (für Tests)", isOn: Binding(
                        get: { store.organization.cli.reviewMayRunCommands },
                        set: { store.setReviewMayRunCommands($0) }
                    ))
                    if store.organization.cli.develop == .copilot {
                        Text("Copilot kann mit Modellen mehrerer Hersteller laufen – beim Prüfen fragt Relaybox nach dem Hersteller.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Picker("Design & Assets (nur GPT / Gemini)", selection: Binding(
                        get: { store.organization.cli.effectiveDesign },
                        set: { store.setDrive(\.design, $0) }
                    )) {
                        ForEach(DriveRules.allowedDesignDrives) { Text($0.label).tag($0) }
                    }

                    Toggle("Bei grüner Zweitprüfung automatisch abschließen", isOn: Binding(
                        get: { store.organization.cli.autoMergeAfterGreenReview },
                        set: { store.setAutoMerge($0) }
                    ))
                    if let error = store.settingsError {
                        resultLine(ActionResult(ok: false, text: error))
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("KI & CLI (rb)", systemImage: "terminal") }
            .tag("ki")

            // Tab 2: Pool & Ablage
            Form {
                Section("Gemeinsamer Pool-Ordner") {
                    LabeledContent("Aktueller Pool") {
                        Text(store.config?.poolPath ?? "nicht eingerichtet")
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    HStack(spacing: 10) {
                        Button("Pool umziehen …") {
                            pickFolder(title: "Neuen Pool-Ordner wählen") { movePool(to: $0) }
                        }
                        .disabled(store.config == nil || store.busyMessage != nil)
                        Button("Bestehenden Pool wählen …") {
                            pickFolder(title: "Pool-Ordner wählen") { if let r = store.setPool(path: $0) { poolResult = r } }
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

                Section("Dieser Rechner & Updates") {
                    LabeledContent("Rechnername") { Text(store.config?.machineName ?? RelayboxConfig.defaultMachineName()) }
                    LabeledContent("Version") { Text(RelayboxStore.appVersion) }
                    HStack {
                        Button("Auf GitHub nach Updates suchen") { Task { await store.checkForUpdates() } }
                        if let upd = store.availableUpdate {
                            Link("Update \(upd.version) öffnen", destination: upd.pageURL)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Pool & Ablage", systemImage: "externaldrive") }
            .tag("pool")
        }
        .frame(width: 560, height: 480)
        .onAppear {
            // a Debug start value (`DebugStart`) chooses the tab once
            if let start = store.debugSettingsTab {
                tab = start
                store.debugSettingsTab = nil
            }
            #if DEBUG
            if store.debugSettingsClick == "rb-installieren" {
                store.debugSettingsClick = nil
                cliResult = store.installCLISymlink()
            }
            #endif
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
