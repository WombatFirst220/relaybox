import AppKit
import RelayboxCore
import SwiftUI

struct BoardView: View {
    @Environment(RelayboxStore.self) private var store
    let project: ProjectEntry

    @State private var search = ""
    @State private var onlyBugs = false
    @AppStorage("boardLayout") private var savedLayout = "columns"
    /// Stages folded in the list view (raw values, comma-separated) – „Fertig“ starts folded.
    @AppStorage("listCollapsedStages") private var collapsedStages = "done"
    @State private var selectedIDs: Set<String> = []
    /// The card whose mark box was clicked last – the start of a range for a shift-click.
    @State private var markAnchorID: String?
    @State private var creatingKind: CreateKind?
    @State private var showSyncPopover = false
    /// „Bild erzeugen …“ from the menu „Aktionen“ is open.
    @State private var showAssetSheet = false
    @FocusState private var filterFocused: Bool

    enum CreateKind: Identifiable {
        case idea, bug, feature
        var id: String { "\(self)" }
        var title: String {
            switch self {
            case .idea: "Neue Idee"
            case .bug: "Neuer Bug"
            case .feature: "Neues Feature"
            }
        }
    }

    private var filteredItems: [WorkItem] {
        let all = store.items(of: project.name)
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { item in
            if onlyBugs && !item.isBug { return false }
            if !q.isEmpty {
                let hay = "\(item.tag) \(item.title) \(item.details)".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    /// The marked items of this project that still exist – exactly the ones „Fertig“ and „Löschen“ act on, filtered
    /// out or not.
    private var markedItems: [WorkItem] {
        store.items(of: project.name).filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            // Project Header — mirrors `rb` 1:1. Too narrow (e.g. with the inspector open): first the name gets
            // a minimum and an „…“, then the three menus turn into symbol buttons – nothing is cut off.
            ViewThatFits(in: .horizontal) {
                header(compact: false, nameIdealCap: nil)
                header(compact: false, nameIdealCap: 140)
                header(compact: true, nameIdealCap: nil)
                // the last step (inspector open, shared backlog): the name may get shorter still and the chip shows
                // only the state, not the branch – before, the header ran past both edges (seen in the window)
                header(compact: true, nameIdealCap: nil, tight: true)
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
            Divider()

            if !store.isLocal(project) {
                notLocalBand
                Divider()
            }

            if store.offeredBacklogs.contains(project.name) {
                offeredBand
                Divider()
            }

            let silentDienste = store.silentDienstNotices(in: project.name)
            if !silentDienste.isEmpty {
                silentDienstBand(silentDienste)
                Divider()
            }

            // Filter & Bulk Bar – with marked cards and too little room, the mark actions move to a second row
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    searchField
                    onlyBugsToggle
                    if !markedItems.isEmpty {
                        Divider().frame(height: 16)
                        markActions
                    }
                    Spacer()
                    layoutPicker
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        searchField
                        onlyBugsToggle
                        Spacer()
                        layoutPicker
                    }
                    if !markedItems.isEmpty {
                        HStack(spacing: 10) {
                            markActions
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 6)

            // 3 Calm Columns: Ideen | Bauen | Fertig (or List) – or, with nothing to show, why and what to do
            if store.items(of: project.name).isEmpty {
                emptyBoard
            } else if filteredItems.isEmpty {
                noMatch
            } else if layout.wrappedValue == "list" {
                // the standard selection: click or arrow up/down picks the item the details show; one section per
                // stage, in working order, each folds with its header (not `Section(isExpanded:)`: outside the
                // sidebar style it shows no disclosure triangle)
                List(selection: $store.inspectedItemID) {
                    ForEach([Stage.build, .ideas, .done], id: \.self) { stage in
                        let items = filteredItems.filter { $0.stage == stage }
                        Section {
                            if !isCollapsed(stage) {
                                ForEach(items) { item in itemRow(item, column: items.map(\.id)) }
                                if items.isEmpty {
                                    // as in the empty column – instead of a blank gap under „Bauen (0)“
                                    Text(emptyColumnText(stage))
                                        .font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                        } header: {
                            stageHeader(stage, count: items.count, ids: items.map(\.id))
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    stageColumn(.ideas, color: .purple)
                    stageColumn(.build, color: .blue)
                    stageColumn(.done, color: .green)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        // marks stay when switching between columns and list: both show the mark boxes
        // an item deleted or moved meanwhile (here or by `rb`) is no longer marked
        .onChange(of: store.items(of: project.name).map(\.id)) { _, ids in selectedIDs.formIntersection(ids) }
        // „Neue Idee“ ⌘N / „Neuer Bug“ ⇧⌘N and „Filtern …“ ⌘F from the menu
        .onChange(of: store.createRequest) { _, request in
            guard let request else { return }
            store.createRequest = nil
            openCreate(request.kind == .bug ? .bug : .idea)
        }
        .onChange(of: store.focusFilterTick) { filterFocused = true }
        #if DEBUG
        .onAppear { applyDebugStart() }
        #endif
        // one argument: `runRB` quotes each by itself; `--` in front, so a text like „-Logo in Blau“ or „--help“ is
        // never read as an option of `rb bild`; the AI is the core's design AI (GPT, Gemini or Claude Design – never
        // plain Claude Code)
        .sheet(isPresented: $showAssetSheet) {
            AssetSheet(projectName: project.name, designDrive: store.drives(for: project.name).config.effectiveDesign) { text in
                store.runRB(project: project, args: ["bild", CLIArguments.endOfOptions, text])
            }
        }
        .sheet(item: $creatingKind) { kind in
            NewItemSheet(kindTitle: kind.title, projectName: project.name, allowsFeature: kind == .feature) { title, details, split in
                let created = await store.createItem(
                    project: project.name,
                    title: title,
                    details: details,
                    isBug: kind == .bug,
                    isFeature: kind == .feature
                )
                // not saved: the sheet (and the typed text) stays open; the store shows why
                guard let created else { return false }
                if split {
                    store.runRB(project: project, args: ["ausarbeiten", created.tag])
                }
                return true
            }
        }
    }

    /// The project header. `nameIdealCap`: the name counts with at most this width when `ViewThatFits` measures
    /// (so a long name doesn't force symbol buttons), `compact`: the three menus show only their symbols, `tight`: the
    /// name may shrink to 40 pt and the chip leaves out the branch (its tooltip and VoiceOver still say the state).
    private func header(compact: Bool, nameIdealCap: CGFloat?, tight: Bool = false) -> some View {
        let git = store.gitStatuses[project.name]
        let state = projectState(git)
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(String(project.name.prefix(1)).uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor))
                Text(project.name).font(.title3.weight(.bold)).lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: tight ? 40 : 70, idealWidth: nameIdealCap, alignment: .leading)
                    .layoutPriority(1)
                    .help(project.name)
                if store.isSharedBacklog(project.name) {
                    Image(systemName: "person.2")
                        .foregroundStyle(.secondary)
                        .help(SharedBacklog.sharedSymbolHelp)
                        .accessibilityLabel(SharedBacklog.sharedSymbolHelp)
                }

                if !store.isLocal(project) {
                    // nothing to fetch into or save from here yet: no chip, no popover – the band below offers „Jetzt holen“
                    Label("nicht auf diesem Mac", systemImage: state.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .help(state.text)
                } else {
                    Button { showSyncPopover.toggle() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: state.symbol)
                                .font(.caption)
                                .foregroundStyle(state.color)
                            if !tight {
                                Text(git?.branch ?? "-")
                                    .font(.caption.monospaced())
                            }
                            if let d = git?.dirtyCount, d > 0 {
                                Text(tight ? "\(d) geändert" : "· \(d) geändert").font(.caption).foregroundStyle(.primary)
                            }
                            Image(systemName: "chevron.down").font(.system(size: 8))
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("Stand dieses Projekts holen oder sichern")
                    .accessibilityLabel("Stand: \(state.text)")
                    .popover(isPresented: $showSyncPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Stand von \(project.name)").font(.headline)
                            Text(syncPopoverLine(git))
                                .font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Button("Stand holen") {
                                    showSyncPopover = false
                                    Task { await store.syncProjects(projectName: project.name) }
                                }
                                .buttonStyle(.borderedProminent)
                                Button("Stand sichern") {
                                    showSyncPopover = false
                                    Task { await store.parkProjects(projectName: project.name) }
                                }
                            }
                            .disabled(store.busyMessage != nil)
                            Text("Gilt nur für dieses Projekt.").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(14)
                    }
                }
            }

            Spacer(minLength: 8)

            actionButtons(compact: compact)
        }
    }

    /// „KI starten“, „Aktionen“, „Neu“ and the „…“ menu. Compact: symbols only, the text as tooltip and for VoiceOver.
    private func actionButtons(compact: Bool) -> some View {
        let local = store.isLocal(project)
        let drive = store.preferredDrive(for: project.name)
        let builder = store.drives(for: project.name)
        return HStack(spacing: 8) {
            SplitMenuButton(menuName: "Andere KI wählen", prominent: true) {
                store.runRB(project: project, args: store.startArgs(for: project.name))
            } label: {
                headerLabel("KI starten", systemImage: "terminal", compact: compact)
                    .help(local ? (builder.problem(.bauen) ?? "\(drive.label) starten") : RelayboxStore.notLocalHelp)
                    .accessibilityLabel("KI starten")
            } menu: {
                ForEach(store.offeredDrives) { kind in
                    Button(RelayboxStore.driveMenuTitle(kind, builder: builder)) {
                        store.runRB(project: project, args: [kind.cliSlug])
                    }
                }
                noDriveFoundNote
            }
            .fixedSize()
            .disabled(!local)

            Menu {
                Button { store.runRB(project: project, args: ["vorschlagen"]) } label: {
                    Label("Ideen vorschlagen", systemImage: "sparkles")
                }
                Button { showAssetSheet = true } label: {
                    Label("Bild erzeugen …", systemImage: "photo")
                }
                Button { store.runRB(project: project, args: ["pruefen"]) } label: {
                    Label("Mit Zweit-KI prüfen", systemImage: "checkmark.shield")
                }
                Button { store.runRB(project: project, args: ["pruefen", "--auto"]) } label: {
                    Label("Mit Zweit-KI prüfen und bei Erfolg als Fertig übernehmen", systemImage: "checkmark.seal")
                }
                Divider()
                Button { store.runRB(project: project, args: ["release"]) } label: {
                    Label("Neue Fassung veröffentlichen (KI)", systemImage: "shippingbox")
                }
            } label: {
                headerLabel("Aktionen", systemImage: "wand.and.stars", compact: compact)
            }
            .fixedSize()
            .disabled(!local)
            .help(local ? "Aktionen" : RelayboxStore.notLocalHelp)
            .accessibilityLabel("Aktionen")

            SplitMenuButton(menuName: "Idee, Bug oder Feature anlegen") {
                openCreate(.idea)
            } label: {
                headerLabel("Neu", systemImage: "plus", compact: compact)
                    .help("Neue Idee")
                    .accessibilityLabel("Neu")
            } menu: {
                Button("Neue Idee") { openCreate(.idea) }
                Button("Neuer Bug") { openCreate(.bug) }
                Button("Neues Feature") { openCreate(.feature) }
            }
            .fixedSize()

            Menu {
                if let cfg = store.config {
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.localPath(projectsDir: cfg.projectsDir))])
                    } label: { Label("Im Finder zeigen", systemImage: "folder") }
                    .disabled(!local)
                    .help(local ? "" : RelayboxStore.notLocalHelp)
                }
                Button { store.runRB(project: project, args: []) } label: {
                    Label("Im Terminal (rb) öffnen", systemImage: "rectangle.and.text.magnifyingglass")
                }
                .disabled(!local)
                .help(local ? "" : RelayboxStore.notLocalHelp)
            } label: {
                Label { Text("Weitere Aktionen") } icon: { NamedSymbol(systemName: "ellipsis.circle", name: "Weitere Aktionen") }
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Weitere Aktionen")
            .accessibilityLabel("Weitere Aktionen")
        }
    }

    /// Under the header while the project isn't on this Mac: what's going on and – with a Git address – „Jetzt holen“.
    private var notLocalBand: some View {
        let hasRemote = !project.remote.isEmpty && project.remote != "-"
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label(hasRemote
                  ? "„\(project.name)“ liegt auf diesem Mac noch nicht vor."
                  : "„\(project.name)“ liegt auf diesem Mac nicht vor und hat keine Git-Adresse.",
                  systemImage: "arrow.down.circle")
                .font(.callout)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if hasRemote {
                Button("Jetzt holen") { Task { await store.syncProjects(projectName: project.name) } }
                    .controlSize(.small)
                    .disabled(store.busyMessage != nil)
                    .help("Holt das Projekt auf diesen Mac (wie „Stand holen“)")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.10))
    }

    /// Under the header while the project's backlog is private but its repository has a shared one (RF-24/RF-26).
    private var offeredBand: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Label("„\(project.name)“ hat ein gemeinsames Backlog im Projekt-Repo.", systemImage: "person.2")
                .font(.callout)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Gemeinsames Backlog verwenden …") { Task { await store.askSharedBacklog(project) } }
                .controlSize(.small)
                .disabled(store.busyMessage != nil)
                .help("Statt deines privaten Backlogs das gemeinsame aus dem Projekt-Repo verwenden – vorher fragt Relaybox nach")
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10))
    }

    /// Under the header while a Relaybox-Dienst allowed here stopped reporting („„bauserver“ meldet sich nicht mehr
    /// (zuletzt 20:15).“) – what is released waits until it runs again.
    private func silentDienstBand(_ notices: [String]) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(notices, id: \.self) { Text($0).lineLimit(2) }
            }
        } icon: {
            Image(systemName: "server.rack").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .help("Freigegebene Vorhaben warten, bis der Relaybox-Dienst wieder läuft.")
    }

    /// Under the AI list of „KI starten“ when the app found none of them (the buttons stay usable: see
    /// `RelayboxStore.preferredDrive(for:)`).
    @ViewBuilder private var noDriveFoundNote: some View {
        if store.drivesChecked && store.installedDrives.isEmpty {
            Divider()
            Text(RelayboxStore.noDriveFoundNote)
        }
    }

    /// The symbol carries the title as its name too: a menu shows it through AppKit, where the symbol alone (compact,
    /// or the main-action part of „KI starten“/„Neu“) would otherwise be called by its English name.
    @ViewBuilder private func headerLabel(_ title: String, systemImage: String, compact: Bool) -> some View {
        let label = Label { Text(title) } icon: { NamedSymbol(systemName: systemImage, name: title) }
        if compact {
            label.labelStyle(.iconOnly)
        } else {
            label
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            // decoration („Search“ for VoiceOver otherwise); the field says „Filtern“
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.caption).accessibilityHidden(true)
            TextField("Filtern …", text: $search).textFieldStyle(.plain).frame(width: 170)
                .focused($filterFocused)
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Filter leeren")
                    .help("Filter leeren")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary))
    }

    private var onlyBugsToggle: some View {
        Toggle("Nur Bugs", isOn: $onlyBugs).toggleStyle(.button).controlSize(.small)
    }

    @ViewBuilder private var markActions: some View {
        let marked = markedItems
        // marked cards the filter hides right now: still marked, still acted on – so say it
        let hidden = marked.count - filteredItems.filter { selectedIDs.contains($0.id) }.count
        Text(hidden > 0 ? "\(marked.count) markiert (\(hidden) ausgeblendet)" : "\(marked.count) markiert")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize()
        Button("Fertig") {
            let targets = markedItems
            Task { await store.mutateItems(targets) { $0.stage = .done } }
            selectedIDs.removeAll()
        }.controlSize(.small)
        Button("Löschen", role: .destructive) {
            store.discardItems(markedItems)
            selectedIDs.removeAll()
        }.controlSize(.small)
        Button("Auswahl aufheben") { selectedIDs.removeAll() }.controlSize(.small)
    }

    /// The saved layout – or, in a Debug build started with a layout (`DebugStart`), that one, without saving it.
    private var layout: Binding<String> {
        Binding(
            get: { store.debugLayout ?? savedLayout },
            set: { if store.debugLayout != nil { store.debugLayout = $0 } else { savedLayout = $0 } }
        )
    }

    private var layoutPicker: some View {
        Picker("Ansicht", selection: layout) {
            Image(systemName: "rectangle.split.3x1").accessibilityLabel("Spalten").tag("columns")
            Image(systemName: "list.bullet").accessibilityLabel("Liste").tag("list")
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Ansicht: Spalten oder Liste")
    }

    /// A project without any item: how it starts.
    private var emptyBoard: some View {
        let local = store.isLocal(project)
        return ContentUnavailableView {
            Label("Noch keine Vorhaben", systemImage: "lightbulb")
        } description: {
            Text("Halte die erste Idee fest – oder lass dir von der KI welche vorschlagen.")
        } actions: {
            HStack(spacing: 10) {
                Button("Neue Idee") { openCreate(.idea) }
                    .buttonStyle(.borderedProminent)
                // starts an AI session in the Terminal – only on this click; needs the project's folder
                Button("Ideen vorschlagen") { store.runRB(project: project, args: ["vorschlagen"]) }
                    .disabled(!local)
                    .help(local ? "Die KI schlägt im Terminal Ideen für \(project.name) vor" : RelayboxStore.notLocalHelp)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Items exist, but the filter and/or „Nur Bugs“ hide all of them.
    private var noMatch: some View {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let text: String
        if q.isEmpty {
            text = "In \(project.name) gibt es keine Bugs."
        } else if onlyBugs {
            text = "Für „\(q)“ gibt es in \(project.name) keinen Bug."
        } else {
            text = "Für „\(q)“ gibt es in \(project.name) kein Vorhaben."
        }
        return ContentUnavailableView {
            Label("Kein Treffer", systemImage: "magnifyingglass")
        } description: {
            Text(text)
        } actions: {
            Button("Filter zurücksetzen") {
                search = ""
                onlyBugs = false
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The grey line in an empty column of an otherwise filled board.
    private func emptyColumnText(_ stage: Stage) -> String {
        switch stage {
        case .ideas: "Keine offenen Ideen"
        case .build: "Gerade wird nichts gebaut"
        case .done: "Noch nichts fertig"
        }
    }

    private func stageColumn(_ stage: Stage, color: Color) -> some View {
        let list = filteredItems.filter { $0.stage == stage }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if !list.isEmpty { markAllBox(stage, ids: list.map(\.id)) }
                Circle().fill(color).frame(width: 8, height: 8)
                Text(stage.label.uppercased()).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
                TintedPill(text: "\(list.count)", color: color, font: .caption2.monospacedDigit().weight(.semibold))
                    .fixedSize()
                Spacer(minLength: 0)
                if stage == .ideas {
                    Button { openCreate(.idea) } label: { Image(systemName: "plus.circle.fill").foregroundStyle(color) }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Neue Idee")
                        .help("Neue Idee")
                }
            }
            .padding(.horizontal, 4)

            if list.isEmpty {
                Text(emptyColumnText(stage))
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(list) { item in
                        itemCard(item, accent: color, column: list.map(\.id))
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor).opacity(0.65)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color.opacity(0.18)))
    }

    /// A card: the whole card is one button that opens the details (Tab + Space/Return, VoiceOver, click). Its texts
    /// are drawn above it but let clicks through; the mark box and the two AI buttons stay buttons of their own.
    private func itemCard(_ item: WorkItem, accent: Color, column: [String]) -> some View {
        let isInspected = store.inspectedItemID == item.id
        let isMarked = selectedIDs.contains(item.id)
        let pill = TintedPill(text: item.tag, color: item.isBug ? .red : accent,
                              font: .caption2.monospacedDigit().weight(.bold)).cardText()
        let title = Text(item.title).font(.callout.weight(.semibold)).cardText()
        return VStack(alignment: .leading, spacing: 6) {
            // Title beside the number while it gets at least ~110 pt; in a narrow column (small window, details
            // open) it moves below the number and gets the whole card width – instead of „Luft-druck…“.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    markBox(item, isMarked: isMarked, column: column)
                    pill
                    title.lineLimit(2)
                        .frame(minWidth: 110, idealWidth: 110, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        markBox(item, isMarked: isMarked, column: column)
                        pill
                        Spacer(minLength: 0)
                    }
                    title.lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !item.details.isEmpty {
                Text(item.details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .cardText()
            }

            reviewBadgePill(item.reviewBadge)
                .cardText()
            dienstPill(item)
                .cardText()
            workingPill(item)
                .cardText()
            waitingPill(item)
                .cardText()

            HStack(spacing: 8) {
                Group {
                    if !item.criteria.isEmpty {
                        let done = item.criteria.filter(\.checked).count
                        Label("\(done)/\(item.criteria.count)", systemImage: "checklist")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    if !item.attachments.isEmpty {
                        Label("\(item.attachments.count)", systemImage: "paperclip")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .cardText()
                Spacer()
                itemActions(item)
            }
        }
        .padding(10)
        .background {
            // the card itself: a real button under the texts – focusable, Space/Return and VoiceOver open the details
            Button { store.inspectedItemID = item.id } label: {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isInspected ? accent : Color.secondary.opacity(0.15), lineWidth: isInspected ? 2 : 1))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(cardLabel(item))
            .accessibilityHint("Zeigt die Details")
            .accessibilityAddTraits(isInspected ? .isSelected : [])
            .accessibilitySortPriority(1)
        }
    }

    /// The mark box of a card: marks it for „Fertig“ or „Löschen“. With the shift key held, everything in the column
    /// between the last clicked card and this one gets the same mark.
    private func markBox(_ item: WorkItem, isMarked: Bool, column: [String]) -> some View {
        Button {
            if NSEvent.modifierFlags.contains(.shift) {
                selectedIDs = BatchMarks.shiftClick(anchor: markAnchorID, target: item.id, in: column, marked: selectedIDs)
            } else if isMarked { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
            markAnchorID = item.id
        } label: {
            Image(systemName: isMarked ? "checkmark.square.fill" : "square")
                .font(.caption)
                .foregroundStyle(isMarked ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(item.tag) markieren")
        .accessibilityValue(isMarked ? "markiert" : "nicht markiert")
        .help("Für „Fertig“ oder „Löschen“ markieren – mit gedrückter Umschalttaste alle bis hierher")
    }

    /// The box in a column's head: marks every card the column shows (filter included) – or, are all of them marked
    /// already, unmarks them. Half filled when only some are marked.
    private func markAllBox(_ stage: Stage, ids: [String]) -> some View {
        let state = BatchMarks.state(of: ids, marked: selectedIDs)
        let symbol = switch state { case .none: "square"; case .some: "minus.square.fill"; case .all: "checkmark.square.fill" }
        let value = switch state { case .none: "keins markiert"; case .some: "einige markiert"; case .all: "alle markiert" }
        return Button {
            selectedIDs = BatchMarks.toggleAll(ids, in: selectedIDs)
            markAnchorID = nil
        } label: {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(state == .none ? Color.secondary : Color.accentColor)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Alle in „\(stage.label)“ markieren")
        .accessibilityValue(value)
        .help(state == .all ? "Markierung in „\(stage.label)“ aufheben" : "Alle \(ids.count) in „\(stage.label)“ markieren – für „Fertig“ oder „Löschen“")
    }

    /// What VoiceOver says for a card, e.g. „V-1, Regenmenge pro Stunde anzeigen, Bauen, Ungeprüft, 1 von 2
    /// Kriterien erfüllt“.
    private func cardLabel(_ item: WorkItem) -> String {
        var parts = [item.tag, item.title, item.stage.label]
        if let working = store.workingAccessibilityLabel(item) { parts.append(working) }
        if store.isWaiting(item) { parts.append("wartet – \(SharedBacklog.waitingCardHelp)") }
        if let badge = store.dienstState(item).badge { parts.append(badge.accessibilityLabel) }
        switch item.reviewBadge {
        case .passed(let reviewer, _, _): parts.append("Geprüft von \(DriveKind.displayName(reviewer))")
        case .rejected(let reviewer, _, _): parts.append("Zurückgegeben von \(DriveKind.displayName(reviewer))")
        case .unreviewed: parts.append("Ungeprüft")
        case .none: break
        }
        if !item.criteria.isEmpty {
            parts.append("\(item.criteria.filter(\.checked).count) von \(item.criteria.count) Kriterien erfüllt")
        }
        switch item.attachments.count {
        case 0: break
        case 1: parts.append("1 Anhang")
        case let n: parts.append("\(n) Anhänge")
        }
        return parts.joined(separator: ", ")
    }

    /// „Mit KI bearbeiten“ and „Mit Zweit-KI prüfen“ for an item that isn't done – on the card and in the list row.
    /// In the secondary text colour and callout size: at least 3:1 against the card in both modes (blue and green
    /// symbols in caption size were about 2:1 on white).
    @ViewBuilder private func itemActions(_ item: WorkItem) -> some View {
        if item.stage != .done {
            let local = store.isLocal(project)
            let drive = store.preferredDrive(for: project.name)
            Button {
                store.startAI(project: project, args: store.startArgs(for: project.name, item: item.tag), item: item)
            } label: { RowSymbol(systemName: "terminal", color: .secondary) }
                .buttonStyle(.borderless).font(.callout)
                .disabled(!local)
                .help(local ? "Mit \(drive.label) bearbeiten (\(item.tag))" : RelayboxStore.notLocalHelp)
                .accessibilityLabel("Mit \(drive.label) bearbeiten (\(item.tag))")
            Button {
                store.runRB(project: project, args: ["pruefen", item.tag])
            } label: { RowSymbol(systemName: "checkmark.shield", color: .secondary) }
                .buttonStyle(.borderless).font(.callout)
                .disabled(!local)
                .help(local ? "Mit Zweit-KI prüfen (\(item.tag))" : RelayboxStore.notLocalHelp)
                .accessibilityLabel("Mit Zweit-KI prüfen (\(item.tag))")
        }
    }

    private func itemRow(_ item: WorkItem, column: [String]) -> some View {
        HStack(spacing: 10) {
            markBox(item, isMarked: selectedIDs.contains(item.id), column: column)
            // fixed width: the titles start in one line, from V-1 to V-100
            ItemTagText(item: item)
                .frame(width: 48, alignment: .leading)
            Text(item.title).fontWeight(.medium)
            Spacer()
            waitingPill(item)
            workingPill(item)
            dienstPill(item)
            reviewBadgePill(item.reviewBadge)
            itemActions(item)
        }
    }

    private func isCollapsed(_ stage: Stage) -> Bool {
        collapsedStages.split(separator: ",").contains { $0 == stage.rawValue }
    }

    private func toggleCollapsed(_ stage: Stage) {
        var set = Set(collapsedStages.split(separator: ",").map(String.init))
        if set.contains(stage.rawValue) { set.remove(stage.rawValue) } else { set.insert(stage.rawValue) }
        collapsedStages = Stage.allCases.map(\.rawValue).filter(set.contains).joined(separator: ",")
    }

    /// A section header of the list view: „Bauen (3)“ with an arrow, a click folds or unfolds the section.
    private func stageHeader(_ stage: Stage, count: Int, ids: [String]) -> some View {
        HStack(spacing: 6) {
            // an empty section keeps the box's room: all headers start in one line
            if ids.isEmpty { Image(systemName: "square").font(.caption).hidden() } else { markAllBox(stage, ids: ids) }
            stageFoldButton(stage, count: count)
        }
    }

    private func stageFoldButton(_ stage: Stage, count: Int) -> some View {
        let collapsed = isCollapsed(stage)
        return Button { toggleCollapsed(stage) } label: {
            HStack(spacing: 6) {
                Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 12)
                Text("\(stage.label) (\(count))")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(collapsed ? "Aufklappen" : "Zuklappen")
        .accessibilityLabel("\(stage.label) (\(count))")
        .accessibilityValue(collapsed ? "eingeklappt" : "aufgeklappt")
    }

    /// „wartet“: the item lies in a shared backlog and isn't carried yet (its number may still change).
    @ViewBuilder private func waitingPill(_ item: WorkItem) -> some View {
        if store.isWaiting(item) {
            TintedPill(text: "wartet", color: .orange, systemImage: "clock")
                .help(SharedBacklog.waitingCardHelp)
        }
    }

    /// „bei Anna“: someone else last started building on the item (shared backlog).
    @ViewBuilder private func workingPill(_ item: WorkItem) -> some View {
        if let badge = store.workingBadge(item) {
            TintedPill(text: badge, color: .purple, systemImage: "person.fill")
                .help(store.workingHelp(item) ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(store.workingAccessibilityLabel(item) ?? badge)
        }
    }

    /// „Zum Bauen freigegeben“, „Wird von „bauserver“ gebaut“, „Fehler beim Bauen“: what the Relaybox-Dienst does with
    /// the item (nothing without a dienst note).
    @ViewBuilder private func dienstPill(_ item: WorkItem) -> some View {
        let state = store.dienstState(item)
        if let badge = state.badge {
            let look: (color: Color, symbol: String) = switch badge {
            case .released: (.teal, "paperplane")
            case .building: (.yellow, "hammer.fill")
            case .failed: (.red, "exclamationmark.triangle.fill")
            }
            TintedPill(text: badge.label, color: look.color, systemImage: look.symbol)
                .fixedSize()
                .help(state.summary ?? badge.label)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(badge.accessibilityLabel)
        }
    }

    @ViewBuilder private func reviewBadgePill(_ badge: ReviewBadge) -> some View {
        switch badge {
        case .passed(let rev, _, _):
            TintedPill(text: "Geprüft", color: .green, systemImage: "checkmark.seal.fill")
                .help("Geprüft von \(DriveKind.displayName(rev))")
        case .rejected(let rev, _, _):
            TintedPill(text: "Zurückgegeben", color: .red, systemImage: "xmark.octagon.fill")
                .help("Zurückgegeben von \(DriveKind.displayName(rev))")
        case .unreviewed:
            TintedPill(text: "Ungeprüft", color: .orange, systemImage: "questionmark.circle")
        case .none:
            EmptyView()
        }
    }

    #if DEBUG
    /// Marks and filter from Debug start values (`DebugStart`), taken once by the first board that appears.
    private func applyDebugStart() {
        if let tags = store.debugMarks {
            store.debugMarks = nil
            let wanted = Set(tags.map { $0.lowercased() })
            selectedIDs = Set(store.items(of: project.name).filter { wanted.contains($0.tag.lowercased()) }.map(\.id))
        }
        if let filter = store.debugFilter {
            store.debugFilter = nil
            search = filter
        }
        if store.debugOpenNewFeature {
            store.debugOpenNewFeature = false
            openCreate(.feature)
        }
        if store.debugOpenAssetSheet {
            store.debugOpenAssetSheet = false
            showAssetSheet = true
        }
    }
    #endif

    private func openCreate(_ kind: CreateKind) {
        creatingKind = kind
    }
}

/// The V-/B-Nr in a list row: the same capsule as on the cards (red for bugs, otherwise the accent colour, the text in
/// the text colour – in a selected row its white).
struct ItemTagText: View {
    let item: WorkItem

    var body: some View {
        TintedPill(text: item.tag, color: item.isBug ? .red : .accentColor, font: .caption.monospacedDigit().weight(.bold))
    }
}

/// A symbol with a German name for VoiceOver. Menus are drawn by AppKit, which names a symbol by its own (English)
/// description and ignores `.accessibilityLabel` on it – so the name goes into the image itself.
struct NamedSymbol: View {
    let systemName: String
    let name: String

    var body: some View {
        if let image = NSImage(systemSymbolName: systemName, accessibilityDescription: name) {
            Image(nsImage: image)
        } else {
            Image(systemName: systemName).accessibilityLabel(name)
        }
    }
}

/// A symbol in its colour – in a selected list row (blue background) in the row's text colour, so it stays visible.
struct RowSymbol: View {
    let systemName: String
    let color: Color
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(color))
    }
}

private extension View {
    /// Text on a card: drawn above the card's button, lets clicks through to it and leaves the words to its label.
    func cardText() -> some View {
        allowsHitTesting(false).accessibilityHidden(true)
    }
}
