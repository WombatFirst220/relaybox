import AppKit
import RelayboxCore
import SwiftUI

/// The „Archiv“: every archived GitHub repository of the account, Relaybox projects marked – mirrors `rb archiv`
/// and `rb reaktivieren`.
struct ArchiveView: View {
    @Environment(RelayboxStore.self) private var store
    /// The entry whose „… wieder aktivieren?“ question is open.
    @State private var entryToReactivate: ArchiveEntry?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "archivebox").foregroundStyle(.secondary)
                Text("Archiv").font(.title3.weight(.bold))
                Text("Archivierte Projekte auf GitHub").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if store.isLoadingArchive { ProgressView().controlSize(.small) }
                Button { Task { await store.loadArchive() } } label: {
                    Label("Neu laden", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoadingArchive)
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
            Divider()

            if let problem = store.archiveListing?.githubProblem {
                problemBand(problem)
                Divider()
            }

            if let listing = store.archiveListing {
                if listing.entries.isEmpty, listing.githubProblem != nil {
                    // GitHub couldn't be asked: there may well be archived repositories
                    ContentUnavailableView {
                        Label("Im Pool ist kein archiviertes Projekt vermerkt", systemImage: "archivebox")
                    } description: {
                        Text("Was auf GitHub archiviert ist, zeigt sich, sobald GitHub erreichbar ist – dann „Neu laden“.")
                    }
                } else if listing.entries.isEmpty {
                    ContentUnavailableView {
                        Label("Nichts archiviert", systemImage: "archivebox")
                    } description: {
                        Text("Ein Projekt archivierst du über das Kontextmenü in der Seitenleiste: „Archivieren …“.")
                    }
                } else {
                    List {
                        let ours = listing.entries.filter(\.isRelayboxProject)
                        let others = listing.entries.filter { !$0.isRelayboxProject }
                        if !ours.isEmpty {
                            Section("Relaybox-Projekte (\(ours.count))") {
                                ForEach(ours) { row($0) }
                            }
                        }
                        if !others.isEmpty {
                            Section("Weitere archivierte Repos auf GitHub (\(others.count))") {
                                ForEach(others) { row($0) }
                            }
                        }
                    }
                }
            } else {
                ProgressView("Frage GitHub …")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await store.loadArchive()
            #if DEBUG
            // a Debug start value (`DebugStart`) opens the question for this entry, without a click
            if let wanted = store.debugReactivate?.lowercased() {
                store.debugReactivate = nil
                entryToReactivate = store.archiveListing?.entries.first {
                    $0.name.lowercased() == wanted || $0.slug.full.lowercased() == wanted
                }
            }
            #endif
        }
        .confirmationDialog(
            "„\(entryToReactivate?.name ?? "")“ wieder aktivieren?",
            isPresented: Binding(get: { entryToReactivate != nil }, set: { if !$0 { entryToReactivate = nil } }),
            titleVisibility: .visible,
            presenting: entryToReactivate
        ) { entry in
            Button("Wieder aktivieren") { Task { await store.reactivate(entry) } }
                .keyboardShortcut(.defaultAction)
            Button("Abbrechen", role: .cancel) {}
        } message: { entry in
            Text(reactivateMessage(entry))
        }
    }

    /// GitHub couldn't be asked: what is wrong (bold), below it what to do (grey), both wrapping – and on the right
    /// the button that helps, where there is one. Only the app's words (no `gh` commands, no English from `gh`).
    private func problemBand(_ problem: ArchiveError) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(problem.appText).fontWeight(.medium)
                if let hint = Self.bandHint(problem) {
                    Text(hint).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch problem.kind {
            case .ghMissing:
                Link("Zur Anleitung", destination: URL(string: "https://cli.github.com")!)
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("Öffnet die Seite der GitHub CLI im Browser")
            case .ghNotLoggedIn:
                Button("Im Terminal anmelden") { store.runInTerminal(Self.loginCommand) }
                    .fixedSize()
                    .help("Startet die Anmeldung der GitHub CLI im Terminal")
            case .githubUnreachable, .other, .parkHelps:
                EmptyView()
            }
        }
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }

    /// Fixed – nothing from the pool flows into it.
    static let loginCommand = "gh auth login --hostname github.com"

    /// The grey line of the band: the app's hint, after installing or logging in followed by „Neu laden“ (the
    /// same hints in the dialogs of archiving and reactivating have no „Neu laden“ to press).
    static func bandHint(_ problem: ArchiveError) -> String? {
        let hint = problem.appHint
        switch problem.kind {
        case .ghMissing, .ghNotLoggedIn:
            return hint.isEmpty ? "Danach „Neu laden“." : "\(hint) Danach „Neu laden“."
        case .githubUnreachable, .other, .parkHelps:
            return hint.isEmpty ? nil : hint
        }
    }

    /// What „Wieder aktivieren“ does – the same steps as `ProjectArchive.reactivate` (the visibility never changes).
    private func reactivateMessage(_ entry: ArchiveEntry) -> String {
        var parts = [
            entry.isArchivedOnGitHub == false
                ? "Auf GitHub ist es schon nicht mehr archiviert."
                : "Auf GitHub wird die Archivierung aufgehoben.",
            "Das Projekt kommt zurück in die Projektliste (auf allen deinen Rechnern) und wird auf diesen Mac geholt.",
        ]
        if entry.wasPublic { parts.append("Es bleibt auf GitHub privat – vor dem Archivieren war es öffentlich.") }
        if !entry.isRelayboxProject { parts.append("Dieses Repository war bisher kein Relaybox-Projekt.") }
        return parts.joined(separator: " ")
    }

    /// One archive entry. Everything side by side when it fits on one line (texts unbroken, badges in one row);
    /// otherwise the buttons move under the text (right-aligned) instead of squeezing it.
    private func row(_ entry: ArchiveEntry) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                symbol(entry)
                info(entry)
                    .frame(maxWidth: .infinity, alignment: .leading)
                actions(entry)
            }
            HStack(alignment: .top, spacing: 12) {
                symbol(entry)
                VStack(alignment: .leading, spacing: 6) {
                    info(entry)
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        actions(entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    private func symbol(_ entry: ArchiveEntry) -> some View {
        Image(systemName: entry.isRelayboxProject ? "shippingbox" : "archivebox")
            .foregroundStyle(.secondary)
            .frame(width: 18)
    }

    /// Name and address, badges, and the grey line (when archived, or last changed and the description). The grey
    /// line wraps where it is and never decides about the layout (its ideal width counts as 0).
    @ViewBuilder private func info(_ entry: ArchiveEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if entry.name != entry.slug.full {
                // name and address side by side – too narrow: the address under the name
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        name(entry)
                        address(entry)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name(entry)
                        address(entry)
                    }
                }
            } else {
                name(entry)
            }
            // each badge stays on one line; too narrow, the row breaks between badges, not inside them
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { badges(entry) }
                VStack(alignment: .leading, spacing: 4) { badges(entry) }
            }
            if let rec = entry.record {
                Text("Archiviert am \(DisplayDate.day(rec.archivedAt)) auf \(rec.machine)\(rec.category.map { " · Kategorie \($0)" } ?? "")")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            } else if let repo = entry.repo {
                let changed = repo.pushedAt.map { "Zuletzt geändert am \(DisplayDate.day($0))" } ?? ""
                let text = [changed, repo.description].filter { !$0.isEmpty }.joined(separator: " · ")
                if !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func name(_ entry: ArchiveEntry) -> some View {
        Text(entry.name).fontWeight(.semibold).lineLimit(2)
    }

    /// `owner/repo` on one line, shortened in the middle when it doesn't fit.
    private func address(_ entry: ArchiveEntry) -> some View {
        Text(entry.slug.full).font(.caption).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
    }

    @ViewBuilder private func badges(_ entry: ArchiveEntry) -> some View {
        if let repo = entry.repo {
            badge(GitHubCLI.visibilityLabel(repo.visibility), color: .secondary)
        }
        if entry.wasPublic {
            badge("war öffentlich", color: .orange)
        }
        if entry.isSharedBacklog {
            badge("gemeinsames Backlog im Projekt-Repo", color: .accentColor)
        } else if entry.isRelayboxProject {
            badge(entry.openItems == 1 ? "1 offenes Vorhaben" : "\(entry.openItems) offene Vorhaben", color: .accentColor)
        }
        ForEach(entry.warnings, id: \.self) { warning in
            badge(warning, color: .orange)
        }
    }

    /// Link, folder and the text buttons – never squeezed.
    @ViewBuilder private func actions(_ entry: ArchiveEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let url = entry.repo.flatMap({ URL(string: $0.url) }) {
                Link(destination: url) { Image(systemName: "arrow.up.right.square") }
                    .accessibilityLabel("Auf GitHub ansehen")
                    .help("Auf GitHub ansehen")
                    .fixedSize()
            }
            if let folder = entry.leftoverFolder {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Im Finder zeigen")
                .help("Im Finder zeigen")
                .fixedSize()
            }
            if entry.canFinishArchiving {
                Button(entry.stillInProjectList ? "Fertig archivieren …" : "In den Papierkorb …") {
                    Task { await store.finishArchiving(entry) }
                }
                .disabled(store.busyMessage != nil)
                .help(entry.stillInProjectList
                      ? "Das Archivieren ist nicht fertig geworden. Prüft nochmal und macht dort weiter, wo es aufgehört hat."
                      : "Der Ordner liegt noch auf diesem Mac. Prüft, dass nichts verloren geht, und legt ihn in den Papierkorb.")
                .fixedSize()
            }
            Button("Wieder aktivieren …") { entryToReactivate = entry }
                .disabled(store.busyMessage != nil)
                .help("Holt das Projekt zurück in Relaybox und auf diesen Mac.")
                .fixedSize()
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        TintedPill(text: text, color: color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The confirmation before archiving: exactly what will happen, from the checked plan.
struct ArchiveConfirmSheet: View {
    @Environment(RelayboxStore.self) private var store
    let plan: ArchivePlan

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Projekt „\(plan.project.name)“ archivieren?", systemImage: "archivebox")
                .font(.headline)
            VStack(alignment: .leading, spacing: 10) {
                step("globe", githubText)
                step("list.bullet", relayboxText)
                step("trash", folderText)
                step("arrow.uturn.backward", plan.comebackText)
            }
            HStack {
                if store.busyMessage != nil {
                    Text("Relaybox ist gerade beschäftigt – gleich nochmal.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Abbrechen") { store.archivePlan = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Projekt archivieren", role: .destructive) {
                    Task { await store.performArchive(plan) }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(store.busyMessage != nil)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var githubText: String { plan.githubText }

    private var relayboxText: String {
        guard plan.isInRelaybox else { return "In Relaybox ist „\(plan.project.name)“ schon aus der Projektliste genommen." }
        let items: String
        switch (plan.isSharedBacklog, plan.openItems) {
        case (true, 0): items = "Das gemeinsame Backlog bleibt im Projekt-Repo (nur noch lesbar) und ist nach dem Wieder-Aktivieren wieder da."
        case (true, 1): items = "Das offene Vorhaben bleibt im gemeinsamen Backlog im Projekt-Repo (nur noch lesbar) und ist nach dem Wieder-Aktivieren wieder da."
        case (true, _): items = "Die \(plan.openItems) offenen Vorhaben bleiben im gemeinsamen Backlog im Projekt-Repo (nur noch lesbar) und sind nach dem Wieder-Aktivieren wieder da."
        case (false, 0): items = "Das Backlog bleibt erhalten und ist nach dem Wieder-Aktivieren wieder da."
        case (false, 1): items = "Das offene Vorhaben bleibt erhalten und ist nach dem Wieder-Aktivieren wieder da."
        case (false, _): items = "Die \(plan.openItems) offenen Vorhaben bleiben erhalten und sind nach dem Wieder-Aktivieren wieder da."
        }
        return "„\(plan.project.name)“ verschwindet aus der Projektliste\(plan.category.map { " (Kategorie \($0))" } ?? ""). \(items)"
    }

    private var folderText: String {
        let folder = plan.folderExists
            ? "Der Ordner \(ProjectArchive.displayPath(plan.localFolder)) kommt auf diesem Mac in den Papierkorb (nicht gelöscht). Auf anderen Rechnern beim nächsten „Stand holen“, sobald dort alles gesichert ist."
            : "Auf diesem Mac liegt kein Ordner des Projekts – hier kommt nichts in den Papierkorb."
        guard plan.isSharedBacklog, plan.backlogCopy != nil else { return folder }
        return folder + " Die Kopie des gemeinsamen Backlogs auf diesem Mac kommt mit in den Papierkorb."
    }

    private func step(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
