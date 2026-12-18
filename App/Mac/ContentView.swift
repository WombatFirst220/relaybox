import AppKit
import RelayboxCore
import SwiftUI

struct ContentView: View {
    @Environment(RelayboxStore.self) private var store
    @Environment(\.openSettings) private var openSettings
    @AppStorage("collapsedCategories") private var collapsedRaw = ""
    @State private var showNewCategory = false
    @State private var newCategoryName = ""
    /// The Esc key monitor (`handleEscape`) while the window is on screen.
    @State private var escapeMonitor: Any?
    /// The project „Aus Relaybox entfernen …“ asks about (nil: no question open).
    @State private var projectToRemove: ProjectEntry?
    /// The project whose sheet „KI und Modelle für dieses Projekt …“ is open (nil: none).
    @State private var drivesSheetProject: String?
    /// The project whose sheet „Doku …“ is open.
    @State private var docsSheetProject: String?
    /// The height of the window's content – tall sheets stay inside it (`ProjectDrivesSheet`).
    @State private var windowHeight: CGFloat = 760

    private var collapsedSet: Set<String> {
        Set(collapsedRaw.split(separator: "\n").map(String.init))
    }

    private func isExpanded(_ name: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedSet.contains(name) },
            set: { exp in
                var set = collapsedSet
                if exp { set.remove(name) } else { set.insert(name) }
                collapsedRaw = set.sorted().joined(separator: "\n")
            }
        )
    }

    /// The window without its alerts and sheets – a part of its own, so no single expression gets too long for the
    /// type checker (older compilers gave up on the whole `body`).
    private var mainWindow: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            VStack(spacing: 0) {
                if let upd = store.availableUpdate {
                    HStack {
                        Label("Relaybox \(upd.version) ist auf GitHub verfügbar.", systemImage: "arrow.down.circle.fill")
                            .font(.callout)
                        Spacer()
                        Link("Herunterladen", destination: upd.pageURL)
                            .buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.12))
                    Divider()
                }

                if store.isLegacyPool, store.config != nil {
                    HStack(alignment: .firstTextBaseline) {
                        Label("Dieser Pool ist im älteren Format – seine Vorhaben werden hier nicht angezeigt.", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                        Spacer()
                        Button("In neuen Pool übernehmen …") { pickLegacyImportTarget() }
                            .controlSize(.small)
                            .disabled(store.busyMessage != nil)
                            .help("Einen neuen Pool-Ordner wählen und diesen Pool einmalig dorthin übernehmen – der alte bleibt unverändert.")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12))
                    Divider()
                }

                if let moved = store.movedMarker {
                    HStack(alignment: .firstTextBaseline) {
                        Label(moved.appNotice, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Neuen Pool-Ordner wählen …") { pickPoolFolder() }
                            .controlSize(.small)
                            .help("Hier wird nichts mehr geändert, bis dieser Rechner mit dem neuen Pool-Ordner verbunden ist.")
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.12))
                    Divider()
                }

                if let notice = store.poolNotice {
                    PoolNoticeBar(title: notice.title, detail: notice.detail, notAnswering: store.poolNotAnswering)
                    Divider()
                }

                // the rest of the window, whatever is in it: a notice above stays at the top (a short empty state
                // was centred together with the notice, which then hung in the middle of the window)
                Group {
                    if store.config == nil {
                        setupView
                    } else if !store.poolLoadedOnce {
                        PoolLoadingView()
                    } else if store.isArchiveSelected {
                        ArchiveView()
                    } else if store.isInboxSelected {
                        HStack(spacing: 0) {
                            InboxView()
                                .frame(minWidth: Self.boardMinWidth)
                            if let item = store.inspectedItem {
                                Divider()
                                ItemInspectorView(item: item) { store.inspectedItemID = nil }
                                    .id(item.id)
                                    .frame(width: 340)
                            }
                        }
                    } else if let project = store.selectedProject {
                        HStack(spacing: 0) {
                            // one board per project: filter, „Nur Bugs“ and marks don't carry over to another project
                            BoardView(project: project)
                                .id(project.name)
                                .frame(minWidth: Self.boardMinWidth)
                            if let item = store.inspectedItem {
                                Divider()
                                // one inspector per item: switching items ends the old one (and saves its edits)
                                // instead of loading the next item over unsaved text
                                ItemInspectorView(item: item) { store.inspectedItemID = nil }
                                    .id(item.id)
                                    .frame(width: 340)
                            }
                        }
                    } else if let problem = store.projectsProblem {
                        // the project list can't be read (only online, no answer …): no „add a project“ – that's not it
                        ContentUnavailableView {
                            Label("Projektliste nicht lesbar", systemImage: "exclamationmark.icloud")
                        } description: {
                            Text(problem)
                        } actions: {
                            // „So geht’s“ only when files lie only online (not for a list that is broken otherwise)
                            PoolNoticeButtons(howTo: store.poolNotice != nil && !store.poolNotAnswering ? store.poolHowTo : nil)
                        }
                    } else {
                        ContentUnavailableView {
                            Label("Noch kein Projekt", systemImage: "folder.badge.plus")
                        } description: {
                            Text("Füge links ein Projekt hinzu oder ziehe einen Git-Ordner in die Seitenleiste.")
                        } actions: {
                            Button("Projektordner wählen …") { pickProjectFolder() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toastMessage {
                    HStack(spacing: 10) {
                        // long messages wrap (up to three lines) instead of running off the window
                        Text(toast)
                            .font(.callout.weight(.medium))
                            .lineLimit(3)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        switch store.toastAction {
                        case .undoDiscard?:
                            Button("Widerrufen") { store.undoDiscard() }
                                .buttonStyle(.link)
                                .font(.callout.weight(.semibold))
                                .help("Holt die gerade gelöschten Vorhaben zurück (⌥⌘Z)")
                        case .restoreBacklog(let project)?:
                            Button("Wiederherstellen …") { Task { await store.restoreBacklog(project) } }
                                .buttonStyle(.link)
                                .font(.callout.weight(.semibold))
                                .disabled(store.busyMessage != nil)
                                .help("Legt den Stand auf diesem Mac wieder als gemeinsames Backlog ins Projekt-Repo")
                        case .loginBacklog(let project)?:
                            Button("Im Terminal anmelden") { store.loginForBacklog(project) }
                                .buttonStyle(.link)
                                .font(.callout.weight(.semibold))
                                .help("Öffnet das Terminal – dort fragt der Git-Server nach der Anmeldung")
                        case .reconnectBacklog(let project)?:
                            Button("Neu verbinden …") { store.backlogSheet = .reconnect(project: project) }
                                .buttonStyle(.link)
                                .font(.callout.weight(.semibold))
                                .help("Die Backlog-Kopie dieses Macs neu holen")
                        case .showFolder(let folder)?:
                            Button("Im Finder zeigen") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                                .buttonStyle(.link)
                                .font(.callout.weight(.semibold))
                                .help("Zeigt den Ordner mit deinen Vorhaben im Finder")
                        case nil:
                            EmptyView()
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(radius: 6, y: 2)
                    // at most 520 pt of text (plus the padding): the box itself stays as small as its message
                    .frame(maxWidth: 548)
                    .padding(.bottom, 14)
                }
            }
        }
        // the window may not get narrower than its content: with an item open (inspector 340 pt) it needs more room;
        // a window that is narrower when the item opens grows by itself (checked in the real window)
        .frame(minWidth: showsInspector ? Self.minWidthWithInspector : Self.minWidth, minHeight: 560)
        // the shortcuts (⌘N …) follow what the menus may offer right now – also after the pool was read in the
        // background (see `MainMenuState`)
        .onChange(of: MainMenuState(store: store)) {
            Task { @MainActor in
                await Task.yield()
                MainMenuState.writeIntoMenus()
            }
        }
        .toolbar {
            ToolbarItem {
                if let busy = store.busyMessage {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(busy).font(.caption).foregroundStyle(.secondary)
                    }
                } else if store.showsSlowPoolRead {
                    // read again in the background, taking longer than 1 s: the data on screen stays meanwhile
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Lese Pool …").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            // „Hole Stand …“ / „Sichere Stand …“: a server that never answers needn't hold up the app. An item of its
            // own right behind the text – inside the text's item, every part of it would carry the button's name.
            if store.canCancelBusy {
                ToolbarItem {
                    Button { store.cancelBusy() } label: {
                        Label("Abbrechen", systemImage: "xmark.circle").labelStyle(.iconOnly)
                    }
                    .help("Abbrechen")
                }
            }
            ToolbarItem {
                Button { Task { await store.syncProjects() } } label: {
                    Label("Stand holen", systemImage: "arrow.down.circle")
                }
                .disabled(!store.canSync)
                .help("Holt den aktuellen Stand deiner anderen Rechner für alle Projekte (⌘R)")
            }
            ToolbarItem {
                Button { Task { await store.parkProjects() } } label: {
                    Label("Stand sichern", systemImage: "arrow.up.circle")
                }
                .disabled(!store.canSync)
                .help("Sichert angefangene Arbeit aller Projekte, damit ein anderer Rechner weitermachen kann (⇧⌘S)")
            }
            ToolbarItem {
                Button { store.reloadAndFetch() } label: {
                    Label("Neu einlesen", systemImage: "arrow.clockwise")
                }
                .disabled(store.config == nil)
                .help(store.config == nil ? Self.noPoolHelp : "Liest Backlog und Projektstände neu ein (⌥⌘R)")
            }
        }
    }

    var body: some View {
        mainWindow
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .alert(store.syncReport?.title ?? "", isPresented: Binding(
            get: { store.syncReport != nil },
            set: { if !$0 { store.syncReport = nil } }
        )) {
            Button("OK") { store.syncReport = nil }
            // archiving stopped only because the open branch isn't on GitHub: save it, then archive
            if let name = store.syncReport?.archiveAfterPark {
                Button("Stand sichern und archivieren") {
                    store.syncReport = nil
                    Task { await store.parkThenArchive(name) }
                }
            }
            // „Stand holen“ skipped projects with unsaved changes: save exactly those (then fetch again by hand)
            if let targets = store.syncReport?.parkTargets, !targets.isEmpty {
                Button("Stand sichern") {
                    store.syncReport = nil
                    Task {
                        for name in targets { await store.parkProjects(projectName: name) }
                    }
                }
            }
        } message: {
            Text(store.syncReport?.lines.joined(separator: "\n\n") ?? "")
        }
        .alert(store.startConfirmation?.title ?? "", isPresented: Binding(
            get: { store.startConfirmation != nil },
            set: { if !$0 { store.startConfirmation = nil } }
        ), presenting: store.startConfirmation) { start in
            Button("Trotzdem starten") {
                store.startConfirmation = nil
                store.runRB(project: start.project, args: start.args)
            }
            Button("Abbrechen", role: .cancel) { store.startConfirmation = nil }
                .keyboardShortcut(.defaultAction)
        } message: { start in
            Text(start.message)
        }
        .modifier(DienstQuestionAlert())
        .sheet(isPresented: Binding(
            get: { store.archivePlan != nil },
            set: { if !$0 { store.archivePlan = nil } }
        )) {
            if let plan = store.archivePlan {
                ArchiveConfirmSheet(plan: plan)
            }
        }
        .confirmationDialog(
            "„\(projectToRemove?.name ?? "")“ aus Relaybox entfernen?",
            isPresented: Binding(get: { projectToRemove != nil }, set: { if !$0 { projectToRemove = nil } }),
            titleVisibility: .visible,
            presenting: projectToRemove
        ) { project in
            Button("Entfernen", role: .destructive) { store.removeProject(project.name) }
            // Return and Esc both cancel: removing needs a deliberate click
            Button("Abbrechen", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: { _ in
            Text("Das Projekt verschwindet auf allen deinen Rechnern aus der Projektliste. Der Ordner auf diesem Mac, das Repository und das Backlog im Pool bleiben erhalten. Fügst du den Ordner später wieder hinzu, ist das Backlog wieder da.")
        }
        .onAppear { installEscapeMonitor() }
        .onDisappear {
            if let monitor = escapeMonitor { NSEvent.removeMonitor(monitor) }
            escapeMonitor = nil
        }
        .sheet(item: Binding(get: { store.backlogSheet }, set: { if $0 == nil { store.cancelBacklogSheet() } })) { sheet in
            BacklogSheetView(sheet: sheet)
        }
        .sheet(isPresented: $showNewCategory) {
            NewCategorySheet(name: $newCategoryName, onCancel: { showNewCategory = false }, onCreate: createCategory)
        }
        .sheet(isPresented: Binding(get: { drivesSheetProject != nil }, set: { if !$0 { drivesSheetProject = nil } })) {
            if let project = drivesSheetProject { ProjectDrivesSheet(project: project, windowHeight: windowHeight) }
        }
        .sheet(isPresented: Binding(get: { docsSheetProject != nil }, set: { if !$0 { docsSheetProject = nil } })) {
            if let project = docsSheetProject { ProjectDocsSheet(project: project) }
        }
        #if DEBUG
        // a Debug start value (`DebugStart`) opens the settings once, without a click – the values are there once
        // the pool is read
        .task(id: store.poolLoadedOnce) {
            if store.debugSettingsTab != nil { openSettings() }
            if store.debugOpenNewCategory {
                store.debugOpenNewCategory = false
                newCategoryName = ""
                showNewCategory = true
            }
            if let name = store.debugRemoveProject {
                store.debugRemoveProject = nil
                projectToRemove = store.projects.first { $0.name == name }
            }
            if let name = store.debugProjectDrives {
                store.debugProjectDrives = nil
                drivesSheetProject = name
            }
            if let name = store.debugDocSheet {
                store.debugDocSheet = nil
                docsSheetProject = name
            }
        }
        #endif
    }

    /// The key monitor for Esc (`handleEscape`), once. A method of its own rather than inline in `body`: inside the long
    /// modifier chain the closure made older compilers give up type-checking (Xcode 26.6 in the CI).
    private func installEscapeMonitor() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { (event: NSEvent) -> NSEvent? in
            // only plain values cross into the main actor (NSEvent isn't Sendable); monitors run on the main thread
            let flags: NSEvent.ModifierFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isPlainEscape: Bool = event.keyCode == 53 && flags.isEmpty
            let windowNumber: Int = event.windowNumber
            let used: Bool = isPlainEscape && MainActor.assumeIsolated { handleEscape(inWindow: windowNumber) }
            return used ? nil : event
        }
    }

    /// Esc in the main window while the details are open: typing in a field (filter, title, description) only
    /// leaves the field – so Esc there never closes the details by accident; the next Esc closes them. Sheets,
    /// alerts, popovers and menus keep their own Esc (they aren't the main window, or a sheet is attached).
    /// A key monitor rather than `onExitCommand`: that one stays silent once no view has the focus, so the second
    /// Esc after leaving a field would do nothing. Returns true when Esc was used here.
    private func handleEscape(inWindow windowNumber: Int) -> Bool {
        guard showsInspector,
              let window = NSApp.keyWindow, window.windowNumber == windowNumber,
              window.identifier?.rawValue == "main", window.attachedSheet == nil else { return false }
        if window.firstResponder is NSText {
            window.makeFirstResponder(nil)
        } else {
            store.inspectedItemID = nil
        }
        return true
    }

    static let minWidth: CGFloat = 880
    /// Tooltip of everything that needs a pool while none is set up yet.
    static let noPoolHelp = "Erst einen Pool-Ordner wählen"
    static let minWidthWithInspector: CGFloat = 1040
    static let boardMinWidth: CGFloat = 420

    /// The inspector is on screen (same cases as in `body`: an item is open and the inbox or a project is shown).
    private var showsInspector: Bool {
        guard store.config != nil, store.inspectedItem != nil, !store.isArchiveSelected else { return false }
        return store.isInboxSelected || store.selectedProject != nil
    }

    private var sidebar: some View {
        @Bindable var store = store
        return List(selection: $store.selectedProjectName) {
            // always there once a pool is set: ideas can be kept before any project exists
            if store.config != nil {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "tray").foregroundStyle(.secondary)
                        Text("Eingang")
                        Spacer()
                        if !store.inboxItems.isEmpty {
                            Text("\(store.inboxItems.count)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                        }
                    }
                    .tag(RelayboxStore.inboxSelection)
                    // one element, like the project rows: not „Inbox“ (the symbol's system name), „Eingang“, „3“
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(store.inboxItems.isEmpty ? "Eingang"
                        : "Eingang, \(store.inboxItems.count == 1 ? "1 Idee" : "\(store.inboxItems.count) Ideen")")
                    .help("Ideen, die noch zu keinem Projekt gehören")
                }
            }
            if store.organization.categories.isEmpty {
                Section("Projekte") {
                    ForEach(store.projects) { projectRow($0) }
                }
            } else {
                ForEach(store.organization.categories) { cat in
                    let inside = store.projects.filter { cat.projects.contains($0.name) }
                    Section(isExpanded: isExpanded(cat.name)) {
                        ForEach(inside) { projectRow($0) }
                    } header: {
                        Text("\(cat.name) (\(inside.count))")
                    }
                }
                let loose = store.projects.filter { store.organization.category(of: $0.name) == nil }
                if !loose.isEmpty {
                    Section(isExpanded: isExpanded("__loose")) {
                        ForEach(loose) { projectRow($0) }
                    } header: {
                        Text("Ohne Kategorie (\(loose.count))")
                    }
                }
            }
            if store.config != nil {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "archivebox").foregroundStyle(.secondary)
                        Text("Archiv")
                        Spacer()
                        if store.archiveLeftoverCount > 0 {
                            Text("\(store.archiveLeftoverCount)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Color.secondary.opacity(0.14)))
                                .help(store.archiveLeftoverCount == 1
                                    ? "1 archiviertes Projekt mit Ordner auf diesem Mac"
                                    : "\(store.archiveLeftoverCount) archivierte Projekte mit Ordner auf diesem Mac")
                        }
                    }
                    .tag(RelayboxStore.archiveSelection)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(store.archiveLeftoverCount == 0 ? "Archiv"
                        : "Archiv, " + (store.archiveLeftoverCount == 1
                            ? "1 archiviertes Projekt mit Ordner auf diesem Mac"
                            : "\(store.archiveLeftoverCount) archivierte Projekte mit Ordner auf diesem Mac"))
                    .help("Archivierte Projekte auf GitHub – hier lassen sie sich wieder aktivieren")
                }
            }
        }
        .listStyle(.sidebar)
        .dropDestination(for: URL.self) { urls, _ in
            // without a pool there is nowhere to keep the project: don't take the folder
            guard store.config != nil, let first = urls.first else { return false }
            store.addProject(folder: first)
            return true
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 14) {
                Button { pickProjectFolder() } label: { Label("Projekt", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .disabled(store.config == nil)
                    .help(store.config == nil ? Self.noPoolHelp : "Einen Projektordner zu Relaybox hinzufügen")
                Button { newCategoryName = ""; showNewCategory = true } label: { Label("Kategorie", systemImage: "folder.badge.plus") }
                    .buttonStyle(.borderless)
                    .disabled(store.config == nil)
                    .help(store.config == nil ? Self.noPoolHelp : "Eine Kategorie anlegen, um Projekte in der Seitenleiste zu gruppieren")
                Spacer()
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    private func projectRow(_ project: ProjectEntry) -> some View {
        let open = store.openCount(of: project.name)
        let state = projectState(store.gitStatuses[project.name])
        let openText = openItemsText(open)
        let shared = store.isSharedBacklog(project.name)
        let waiting = store.pendingBacklogChanges(of: project.name)
        let waitingText = shared && waiting > 0 ? SharedBacklog.waitingWords(waiting) : nil
        let onGitHub = GitHubSlug.parse(remote: project.remote) != nil || store.gitHubProjects.contains(project.name)
        // tight spacing: with „gemeinsam“, „2 warten“ and the count a name like „wetterstation“ was cut at the
        // sidebar's usual width (seen in the window)
        return HStack(spacing: 6) {
            Image(systemName: state.symbol)
                .font(.caption)
                .foregroundStyle(state.color)
                .help(state.text)
            HStack(spacing: 4) {
                Text(project.name).lineLimit(1)
                if shared {
                    Image(systemName: "person.2")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help(SharedBacklog.sharedSymbolHelp)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 2)
            if let waitingText {
                WaitingPill(text: waitingText)
                    .help(SharedBacklog.waitingCardHelp)
            }
            if let openText {
                Text("\(open)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.14)))
                    .help(openText)
            }
        }
        // VoiceOver reads the whole row as one sentence: name, state, open items
        .accessibilityElement(children: .combine)
        .accessibilityLabel([project.name, shared ? "gemeinsames Backlog" : nil, state.text, waitingText, openText]
            .compactMap { $0 }.joined(separator: ", "))
        .tag(project.name)
        .contextMenu {
            if !store.organization.categories.isEmpty {
                Menu("Kategorie zuordnen") {
                    Button("Ohne Kategorie") { store.assignProject(project.name, toCategory: nil) }
                    Divider()
                    ForEach(store.organization.categories) { cat in
                        Button(cat.name) { store.assignProject(project.name, toCategory: cat.name) }
                    }
                }
            }
            Divider()
            let ownDrives = store.organization.hasOwnDrivesOrModels(project.name)
            Button(ownDrives ? "KI und Modelle für dieses Projekt … ●" : "KI und Modelle für dieses Projekt …") {
                drivesSheetProject = project.name
            }
            .help(ownDrives ? "Dieses Projekt nutzt eigene KIs oder Modelle"
                            : "KI und Modell je Rolle nur für dieses Projekt anders einstellen")
            Button("Doku …") { docsSheetProject = project.name }
                .help("Wo die Doku im Projekt liegt und was nach bestandener Prüfung geschieht")
            Menu("Backlog") {
                Toggle("Privat (nur meine Rechner)", isOn: Binding(
                    get: { !shared },
                    set: { if $0, shared { store.askPrivateBacklog(project.name) } }
                ))
                .help("Das Backlog liegt in deinem Pool – nur du siehst es")
                Toggle("Gemeinsam im Projekt-Repo …", isOn: Binding(
                    get: { shared },
                    set: { if $0, !shared { Task { await store.askSharedBacklog(project) } } }
                ))
                .help("Das Backlog liegt im Projekt-Repo – alle, die das Repo lesen können, sehen es")
            }
            .disabled(store.busyMessage != nil)
            if !store.menuDienste(in: project.name).isEmpty {
                dienstMenu(project.name)
            }
            Divider()
            Button("Archivieren …") {
                Task { await store.prepareArchive(project) }
            }
            .disabled(store.busyMessage != nil || !onGitHub)
            .help(onGitHub ? "Auf GitHub privat schalten und archivieren, aus Relaybox nehmen (Backlog bleibt), Ordner in den Papierkorb"
                           : "Archivieren geht nur für Projekte auf github.com")
            Button("Aus Relaybox entfernen …", role: .destructive) {
                projectToRemove = project
            }
            .help("Nimmt das Projekt auf allen Rechnern aus der Projektliste – Ordner, Repository und Backlog bleiben")
        }
    }

    /// „Relaybox-Dienst“ in the project's context menu (only with a dienst in the pool or one allowed in the project):
    /// per dienst whether it may build here and deliver, then for the project the AIs, the documentation and the result –
    /// the same file and rules as `rb dienst`.
    private func dienstMenu(_ project: String) -> some View {
        let permission = store.dienstPermission(project)
        let build = permission.buildDrive ?? RelayboxStore.dienstDefaultTag
        let review = permission.reviewDrive ?? RelayboxStore.dienstDefaultTag
        let document = permission.documentDrive ?? RelayboxStore.dienstDefaultTag
        return Menu("Relaybox-Dienst") {
            ForEach(store.menuDienste(in: project), id: \.self) { dienst in
                let allowed = permission.isAllowed(dienst)
                Section(dienst) {
                    Toggle("Bauen auf „\(dienst)“ erlauben", isOn: Binding(
                        get: { allowed },
                        set: { store.setDienstAllowed($0, project: project, dienst: dienst) }
                    ))
                    .help(RelayboxStore.dienstAllowExplanation)
                    Toggle("Nach bestandener Prüfung ausliefern", isOn: Binding(
                        get: { permission.deployEnabled(for: dienst) },
                        set: { store.setDienstDeploy($0, project: project, dienst: dienst) }
                    ))
                    .disabled(!allowed)
                    .help(RelayboxStore.dienstDeployHelp)
                }
            }
            Divider()
            Picker("Bauen mit", selection: Binding(
                get: { build },
                set: { store.setDienstDrive(.bauen, to: $0, project: project) }
            )) {
                Text("Standard aus den KI-Rollen dieses Projekts").tag(RelayboxStore.dienstDefaultTag)
                ForEach(DienstChoice.buildDrives, id: \.self) { drive in
                    Text(drive.label).tag(drive.cliSlug)
                }
            }
            Picker("Prüfen mit", selection: Binding(
                get: { review },
                set: { store.setDienstDrive(.pruefen, to: $0, project: project) }
            )) {
                Text("Standard aus den KI-Rollen dieses Projekts").tag(RelayboxStore.dienstDefaultTag)
                ForEach(store.dienstReviewChoices(project), id: \.self) { drive in
                    Text(drive.label).tag(drive.cliSlug)
                }
            }
            Toggle("Nach bestandener Prüfung Doku schreiben", isOn: Binding(
                get: { permission.documentEnabled },
                set: { store.setDienstDocument($0, project: project) }
            ))
            .help("Eine KI liest den geprüften Stand und liefert den Text, Relaybox schreibt die Doku-Datei in einem eigenen Commit")
            Picker("Dokumentieren mit", selection: Binding(
                get: { document },
                set: { store.setDienstDrive(.doku, to: $0, project: project) }
            )) {
                Text("Standard: Doku-KI des Projekts, sonst die Bau-KI").tag(RelayboxStore.dienstDefaultTag)
                ForEach(DriveRules.allowedDocumentDrives, id: \.self) { drive in
                    Text(drive.label).tag(drive.cliSlug)
                }
            }
            .disabled(!permission.documentEnabled)
            Picker("Ergebnis", selection: Binding(
                get: { permission.target },
                set: { store.setDienstTarget($0, project: project) }
            )) {
                Text("Vorschlag zum Übernehmen").tag(DienstPermission.Target.vorschlag)
                Text("Nur hochladen").tag(DienstPermission.Target.zweig)
            }
        }
    }

    private var setupView: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(Color.accentColor)
            Text("Willkommen bei Relaybox").font(.title.bold())
            Text("Wähle einen gemeinsamen Sync-Ordner (z. B. kDrive, Nextcloud, Syncthing, Dropbox oder iCloud Drive) für dein Projekt-Backlog.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            let detected = store.detectedSyncFolders
            if detected.isEmpty {
                Button("Pool-Ordner wählen …") { pickPoolFolder() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                VStack(spacing: 8) {
                    Text("Gefunden auf diesem Mac:").font(.callout).foregroundStyle(.secondary)
                    ForEach(detected) { folder in
                        Button("\(store.label(for: folder)) …") { pickPoolFolder(startingAt: folder.path) }
                            .controlSize(.large)
                            .help("Ordnerauswahl in \(folder.path) öffnen – dort einen Ordner für den Pool wählen oder anlegen")
                    }
                }
                Button("Anderen Ordner wählen …") { pickPoolFolder() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// „Anlegen“ (or Return): an empty name creates nothing and keeps the sheet open (the button is grey then).
    private func createCategory() {
        guard !newCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.addCategory(name: newCategoryName)
        showNewCategory = false
    }

    private func pickProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Projekt hinzufügen"
        if panel.runModal() == .OK, let url = panel.url {
            store.addProject(folder: url)
        }
    }

    /// „In neuen Pool übernehmen …“: picks the new pool folder; the store checks it and takes the old pool over.
    private func pickLegacyImportTarget() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.title = "Neuen Pool-Ordner wählen"
        panel.message = "Neuen Pool-Ordner wählen – leer oder ein Relaybox-Pool. Der alte Ordner bleibt unverändert."
        panel.prompt = "Hierhin übernehmen"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await store.importLegacyPool(into: url.path) }
        }
    }

    /// `startingAt`: the folder the picker opens in (a detected sync folder); nil: where it opened last time.
    private func pickPoolFolder(startingAt start: String? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Pool wählen"
        if let start { panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            if let result = await store.setPool(path: url.path) { store.showToast(result.text) }
        }
    }
}

/// „Neue Kategorie“: Return creates (highlighted default button; nothing while the name is empty), Esc cancels;
/// the insertion point starts in the name field.
private struct NewCategorySheet: View {
    @Binding var name: String
    let onCancel: () -> Void
    let onCreate: () -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Neue Kategorie").font(.headline)
            // no onSubmit: Return reaches the default button
            TextField("z. B. Arbeit, Privat, Homelab", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
            HStack {
                Spacer()
                Button("Abbrechen", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Anlegen", action: onCreate)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear { nameFocused = true }
    }
}

/// „2 warten“ at a project in the sidebar: orange – on the selected row (blue) white, orange on blue was hardly readable
/// in light mode (seen in the window).
private struct WaitingPill: View {
    let text: String
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let selected = prominence == .increased
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(selected ? Color.white : Color.orange)
            .fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(selected ? Color.white.opacity(0.22) : Color.orange.opacity(0.14)))
    }
}

/// The detail area while the pool is read for the first time; after 3 s a line on why it may take long.
private struct PoolLoadingView: View {
    @State private var showHint = false

    var body: some View {
        VStack(spacing: 10) {
            ProgressView("Lade Pool …")
            // always laid out, only shown after 3 s: a view appearing here made the split view drop the sidebar's
            // content until the next redraw (seen in the window)
            Text("Der Sync-Ordner lädt Dateien vielleicht erst herunter (z. B. iCloud Drive auf einem frisch verbundenen Mac).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: 360, height: 40)
                .opacity(showHint ? 1 : 0)
                .accessibilityHidden(!showHint)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            try? await Task.sleep(for: .seconds(3))
            showHint = true
        }
    }
}

/// What enables or greys out the items of the main menu (`RelayboxApp.commands`). SwiftUI writes a changed state into
/// a menu only when that menu is about to open, and a shortcut is checked against what was written last: after the
/// pool was read in the background, ⌘N stayed greyed out (and did nothing) until the user had opened „Ablage“ once.
/// So whenever this changes, the menus are brought up to date as if opened.
struct MainMenuState: Equatable {
    var canCreate: Bool
    var canCreateBug: Bool
    var showsBoard: Bool
    var hasDetails: Bool
    var canUndoDiscard: Bool
    var canSync: Bool

    @MainActor init(store: RelayboxStore) {
        canCreate = store.canCreate
        canCreateBug = store.canCreateBug
        showsBoard = store.showsBoard
        hasDetails = store.inspectedItemID != nil
        canUndoDiscard = !store.lastDiscarded.isEmpty
        canSync = store.canSync
    }

    /// Lets every menu of the menu bar update itself, as AppKit does right before it opens one.
    @MainActor static func writeIntoMenus() {
        guard let bar = NSApp.mainMenu else { return }
        for item in bar.items {
            if let menu = item.submenu { menu.delegate?.menuNeedsUpdate?(menu) }
        }
    }
}

/// The notice at the top of the main window while files of the pool lie only online (yellow) or the pool doesn't
/// answer (orange): what is going on, and „Im Finder zeigen“, „So geht’s“, „Neu einlesen“. The texts come from the
/// core (`PoolPresenceNotice`), like in `rb` and the cockpit.
private struct PoolNoticeBar: View {
    @Environment(RelayboxStore.self) private var store
    let title: String
    let detail: String
    let notAnswering: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Label(title, systemImage: notAnswering ? "exclamationmark.triangle.fill" : "icloud.and.arrow.down")
                    .font(.callout.weight(.semibold))
                // wraps, but never without a line limit: asked for its smallest size, the window proposes no width –
                // a text sized freely in height then counts one letter per line, thousands of points high, and the
                // whole window (sidebar included) was pushed off screen: empty (RF-5, seen in the window). The same
                // holds for every band above the board (`BoardView`).
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            PoolNoticeButtons(howTo: notAnswering ? nil : store.poolHowTo)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background((notAnswering ? Color.orange : Color.yellow).opacity(0.15))
    }
}

/// „Im Finder zeigen“, „So geht’s“ (a popover with how the folder stays on this Mac; nil: none) and „Neu einlesen“.
private struct PoolNoticeButtons: View {
    @Environment(RelayboxStore.self) private var store
    let howTo: String?
    @State private var showsHowTo = false

    var body: some View {
        HStack(spacing: 8) {
            Button("Im Finder zeigen") {
                if let url = store.poolFolderURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .help("Zeigt den Pool-Ordner im Finder")
            if let howTo {
                Button("So geht’s") { showsHowTo = true }
                    .help("Wie der Pool-Ordner dauerhaft auf diesem Mac bleibt")
                    .popover(isPresented: $showsHowTo, arrowEdge: .bottom) {
                        Text(howTo + " Danach „Neu einlesen“.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 320, alignment: .leading)
                            .padding(14)
                    }
            }
            Button("Neu einlesen") { store.reloadAndFetch() }
                .help("Liest den Pool noch einmal")
        }
        .controlSize(.small)
        // the buttons keep their words: in the empty state „Projektliste nicht lesbar“ they were cut („Im Finder zei…“)
        .fixedSize()
    }
}

/// The sheets of the shared backlog (RF-26): „gemeinsam führen?“, „hat schon ein gemeinsames Backlog“, „wieder privat
/// führen?“, „neu verbinden?“ – the words come from the core (`SharedBacklog.*App*`), git words only behind „Details“.
struct BacklogSheetView: View {
    @Environment(RelayboxStore.self) private var store
    let sheet: RelayboxStore.BacklogSheet
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: "person.2")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            content
            if let branch {
                DisclosureGroup("Details", isExpanded: $showDetails) {
                    Text("Zweig \(branch)")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                }
                .font(.callout)
            }
            HStack {
                if store.busyMessage != nil {
                    Text("Relaybox ist gerade beschäftigt – gleich nochmal.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Abbrechen") { store.cancelBacklogSheet() }
                    .keyboardShortcut(.cancelAction)
                buttons
            }
        }
        .padding(20)
        .frame(width: 500)
    }

    private var title: String {
        switch sheet {
        case .adopt(let plan): SharedBacklog.adoptAppTitle(project: plan.project)
        case .addOwn(let plan): SharedBacklog.addOwnAppTitle(project: plan.project)
        case .leave(let project, _, _): SharedBacklog.leaveAppTitle(project: project)
        case .reconnect(let project): SharedBacklog.reconnectAppTitle(project: project)
        }
    }

    /// The branch behind „Details“ (nil: no details).
    private var branch: String? {
        switch sheet {
        case .adopt(let plan), .addOwn(let plan): plan.branch
        case .leave(let project, _, _), .reconnect(let project):
            store.backlogStatuses[project]?.branch ?? BacklogSetting.defaultBranch
        }
    }

    @ViewBuilder private var content: some View {
        switch sheet {
        case .adopt(let plan):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(SharedBacklog.adoptNotice(plan: plan, forApp: true).enumerated()), id: \.offset) { _, point in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(point).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .addOwn(let plan):
            paragraph(SharedBacklog.addOwnAppText(plan: plan))
        case .leave(_, let items, let pending):
            paragraph(SharedBacklog.leaveAppText(items: items))
            if pending > 0 {
                Label(SharedBacklog.leaveBlockedAppText(pending: pending), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .reconnect(let project):
            paragraph(SharedBacklog.reconnectAppText(project: project))
        }
    }

    @ViewBuilder private var buttons: some View {
        let busy = store.busyMessage != nil
        switch sheet {
        case .adopt(let plan):
            Button("Gemeinsam führen") { Task { await store.adoptBacklog(plan, addOwn: true) } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy)
        case .addOwn(let plan):
            Button("Nur verbinden") { Task { await store.adoptBacklog(plan, addOwn: false) } }
                .disabled(busy)
                .help("Das gemeinsame Backlog verwenden – deine eigenen Vorhaben bleiben im Pool liegen")
            Button("Dazulegen") { Task { await store.adoptBacklog(plan, addOwn: true) } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy)
        case .leave(let project, _, let pending):
            Button("Privat führen") { Task { await store.leaveBacklog(project) } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || pending > 0)
        case .reconnect(let project):
            Button("Neu verbinden") { Task { await store.reconnectBacklog(project) } }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy)
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }
}
