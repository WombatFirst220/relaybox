import Foundation
import RelayboxCore

/// Norton-Commander-style two-pane TUI for `rb` (macOS & Linux); 24-bit colour, 16 colours or none (`TerminalColorMode`).
final class RelayboxTUI {
    private enum Pane { case projects, items }
    private enum InputMode { case normal, filter, command }
    private enum Overlay {
        case none, help, aiPicker, createType, createForm, itemDetail, editForm, addCriterion, confirmDelete, confirmPark
    }
    private enum CreateKind: Int, CaseIterable {
        case idea = 0, bug, feature
        var label: String {
            switch self {
            case .idea: "Idee (neues Vorhaben)"
            case .bug: "Bug (Fehler melden)"
            case .feature: "Feature (optional durch KI in Vorhaben splitten)"
            }
        }
    }

    /// The cockpit's colours for one `TerminalColorMode` (chosen once at start). In `basic` and `plain` there are no own
    /// backgrounds: bars are the terminal's default, the selection is inverse video (`ESC[7m`).
    private struct Palette {
        var reset = "\u{1B}[0m"
        var bold = "\u{1B}[1m"
        var bg = "", barBG = "", selBG = "\u{1B}[7m"
        var border = "", text = "", muted = "", acc = "", acc2 = "", cyan = "", ok = "", warn = "", err = ""

        /// 24-bit colours (`COLORTERM=truecolor`).
        static let full = Palette(
            bg: "\u{1B}[48;2;15;17;23m", barBG: "\u{1B}[48;2;24;28;40m", selBG: "\u{1B}[48;2;45;38;72m",
            border: "\u{1B}[38;2;55;62;82m", text: "\u{1B}[38;2;234;237;247m",
            muted: "\u{1B}[38;2;138;146;166m", acc: "\u{1B}[38;2;167;139;250m", acc2: "\u{1B}[38;2;244;114;182m",
            cyan: "\u{1B}[38;2;103;232;249m", ok: "\u{1B}[38;2;74;222;128m", warn: "\u{1B}[38;2;250;204;21m",
            err: "\u{1B}[38;2;248;113;113m")
        /// The 16 ANSI colours: text in the terminal's own colour, dimmed, magenta accent, cyan, green, yellow, red.
        static let basic = Palette(
            border: "\u{1B}[2m", muted: "\u{1B}[2m", acc: "\u{1B}[35m", acc2: "\u{1B}[35m", cyan: "\u{1B}[36m",
            ok: "\u{1B}[32m", warn: "\u{1B}[33m", err: "\u{1B}[31m")
        /// No colour at all (`NO_COLOR`, `TERM=dumb`): only bold and inverse.
        static let plain = Palette()

        static func of(_ mode: TerminalColorMode) -> Palette {
            switch mode {
            case .full: full
            case .basic: basic
            case .none: plain
            }
        }
    }

    private enum ProjectRow {
        case header(name: String, count: Int, collapsed: Bool)
        case project(ProjectEntry)
    }

    private enum ItemRow {
        case header(key: String, title: String, count: Int, collapsed: Bool, color: String)
        case item(WorkItem)
    }

    private struct TUIState: Codable {
        var collapsedCategories: [String] = []
        var lastProject: String?
    }

    /// Collapse key of the group of projects without a category.
    private static let looseCategoryKey = "__none"

    private static var stateURL: URL {
        RelayboxPaths.configDir.appendingPathComponent("tui-state.json")
    }

    private var ctx: CLIContext
    /// Colours for this terminal (`TerminalColorMode`, decided at start).
    private let pal = Palette.of(TerminalColorMode.detect(environment: ProcessInfo.processInfo.environment))
    private var categories: [ProjectCategory] = []
    private var collapsedCategories: Set<String> = []
    private var selectedRowIdx = 0
    /// First visible row of each pane (lists can be taller than the terminal).
    private var projectScroll = 0
    private var itemScroll = 0
    private var activePane: Pane = .projects

    private var items: [WorkItem] = []
    /// The project `items` were loaded for.
    private var itemsProject: String?
    private var collapsedStages: Set<String> = ["done"]
    private var selectedItemRowIdx = 0
    private var itemCounts: [String: Int] = [:]
    private var branchCache: [String: String] = [:]
    private var dirtyCache: [String: Int] = [:]
    /// Projects whose folder exists on this machine (read with the rest in `reloadProjects`).
    private var localProjects: Set<String> = []

    private var overlay: Overlay = .none
    private var aiPickerDrives: [DriveKind] = []
    private var aiPickerIdx = 0
    private var aiPickerForRelease = false
    /// The build AI of the selected project when the picker opened (shown as „Bau-KI“ or „nur <Projekt>“, preselected);
    /// nil when the project enters one that can't be used.
    private var aiPickerDefault: DriveKind?
    /// The AIs of the selected project (`TaskPool.drives(project:)`), read when the picker opens and after `f`.
    private var aiPickerProjectDrives: EffectiveDrives?
    /// The models per role and AI (`organize.json`), read with `aiPickerProjectDrives`.
    private var aiPickerModels = ModelSettings()
    /// `m` in the picker: the model for this one session is being typed (nil = no input open).
    private var aiPickerModelInput: String?
    /// Which suggestion (`ModelSuggestions`) `↑`/`↓` put into the model input last (nil = none yet).
    private var aiPickerSuggestionIdx: Int?

    private var createKindIdx = 0
    private var formTitle = ""
    private var formDetails = ""
    private var formActiveField = 0
    private var formSplitFeature = true
    private var criterionInput = ""
    /// First visible line of the scrollable part of the detail view (`o`).
    private var detailScroll = 0
    /// The acceptance criterion marked with „›“ in the detail view (space ticks it, `-` removes it).
    private var detailCriterionIdx = 0
    /// `-` was pressed in the detail view: the bottom line asks whether the marked criterion goes.
    private var confirmRemoveCriterion = false
    /// First visible line of the help (`?`).
    private var helpScroll = 0
    private var markedItemIDs: Set<String> = []
    private var pendingDelete: [WorkItem] = []
    /// Enter on an item someone else last built on (shared backlog): the question stands in the bottom line, the next
    /// key answers it – `j` opens the AI picker, any other key cancels.
    private var pendingStartConfirm: WorkItem?
    /// The item whose start was confirmed that way: `rb` doesn't ask a second time.
    private var startConfirmedID: String?
    /// `b` on an item of a project that allows several dienste: the bottom line asks „Für welchen Dienst? [1] …“, the
    /// next key answers it – a digit releases for that dienst, any other key cancels.
    private var pendingDienstChoice: (item: WorkItem, dienste: [String])?
    /// Changed files of the project `u` asks about (`.confirmPark`).
    private var parkDirtyCount = 0

    private var inputMode: InputMode = .normal
    private var filterText = ""
    /// The filter as it was before `/`: Esc in the filter field brings it back.
    private var filterBeforeEdit = ""
    private var commandBuffer = ""
    /// Kind of a status line message: success (green „✓“), hint (yellow „!“), error (red „✗“) or – while reading –
    /// progress (dimmed, no mark).
    private enum StatusKind { case ok, hint, error, progress }
    /// The message in the bottom line; it lasts until the next key press (then the key bar is back).
    private var status: (kind: StatusKind, text: String)?
    /// The pool moved away (`UMGEZOGEN.json`): shown in the head bar instead of branch and machine.
    private var movedNotice: String?
    /// Files that lie only online (yellow) or a pool that doesn't answer (red): in the bottom line until the next full
    /// reload (start, `r`, back from outside the cockpit) – whenever no message and no marking takes the line.
    private var poolNotice: (kind: StatusKind, text: String)?
    /// The long sentences for `poolNotice` with the service's instructions, at the top of the help (`?`).
    private var poolHelp: [String] = []
    /// The project list couldn't be read (the pool doesn't answer, `projects.conf` lies only online): an empty list
    /// is then no empty pool – the empty state shows `poolHelp` instead of how to add the first project.
    private var projectListUnreadable = false
    /// The full read runs (`reloadAll`): an empty project list says nothing yet – no empty state until it is done.
    private var loadingProjects = false
    /// The first full read takes what `CLIContext.load` counted just before (no second walk through the pool).
    private var countedAtLoad = true
    /// The terminal: raw mode, size, input and output (`TerminalDriver`).
    private let terminal: TerminalDriver
    private var inRawMode = false
    /// The window was resized: wipe the screen before the next frame.
    private var needsClear = false
    /// The window is smaller than `minCols` × `minRows`: only the „too small“ note is drawn, only q/Ctrl-C work.
    private var tooSmall = false
    private static let minCols = 60
    private static let minRows = 12
    /// `:q` was entered.
    private var quitRequested = false

    /// The project to start in (`rb <Projekt>`, the current folder's project).
    private let initialProject: String?

    // Shared backlogs (RF-25)
    /// Fetches and carries shared backlogs on its own thread.
    private let carrier: BacklogCarrier
    /// The projects whose backlog is shared (from the setting, read at every full reload).
    private var sharedProjects: Set<String> = []
    /// Where the backlog of the project shown on the right lies and what waits in it – nil for a private one.
    private var backlogStatus: BacklogStatus?
    /// The documentation settings of the project shown on the right (nil: `doku.json` can't be read – then no
    /// documentation line) and its item documentation files (nil: the project folder isn't on this machine) – read with
    /// its items (RF-95).
    private var docSettings: DocSettings?
    private var docIndex: DocIndex?
    /// The end of `status.text` that stays whole when the line is too narrow (the keys of a question), see `say`.
    private var statusTail: String?
    /// The results shown in the bottom line after `status.text` (their short form); go with the message.
    private var statusBacklog: [(project: String, result: BacklogSyncResult)] = []
    /// The full sentences of the last results worth a line – in the help under „Letzte Meldung“.
    private var lastBacklogMessages: [String] = []

    /// Reads nothing yet: the pool and git are read in `run()`, once the screen can say „Lade Projekte …“.
    init(ctx: CLIContext, initialProject: ProjectEntry?, terminal: TerminalDriver = TerminalDrivers.standard()) {
        self.ctx = ctx
        self.initialProject = initialProject?.name
        self.terminal = terminal
        self.carrier = BacklogCarrier(pool: ctx.pool, projectsDir: ctx.config.projectsDir, wake: { terminal.wake() })
    }

    private func loadState(preferredProject: String?) {
        var lastProject: String?
        if let data = try? Data(contentsOf: Self.stateURL),
           let st = try? JSONDecoder().decode(TUIState.self, from: data) {
            collapsedCategories = Set(st.collapsedCategories)
            lastProject = st.lastProject
        }
        // `rb <Projekt>` / the current folder's project wins over the last session, also without a state file
        guard let target = preferredProject ?? lastProject, ctx.projects.contains(where: { $0.name == target }) else { return }
        // a project inside a collapsed category has no row: open its category
        collapsedCategories.remove(categories.first { $0.projects.contains(target) }?.name ?? Self.looseCategoryKey)
        _ = selectProject(named: target)
    }

    /// Moves the selection in the project pane onto `name`; false if it has no visible row.
    private func selectProject(named name: String) -> Bool {
        guard let idx = projectRows().firstIndex(where: { if case .project(let p) = $0 { return p.name == name } else { return false } }) else {
            return false
        }
        selectedRowIdx = idx
        return true
    }

    private func saveState() {
        let st = TUIState(collapsedCategories: Array(collapsedCategories).sorted(), lastProject: selectedProject?.name)
        try? FileManager.default.createDirectory(at: Self.stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(st) { try? data.write(to: Self.stateURL) }
    }

    func run() -> Int32 {
        guard terminal.isInteractive else {
            // Windows: a window that isn't a console (Git Bash without a pseudo console) – say where the cockpit runs
            if let notice = ConsoleNotice.notATerminalHere { Console.writeError("\(notice)\n") }
            if let code = ctx.checkPool() { return code }
            return WorkflowCommands.status(ctx: ctx)
        }
        terminal.installExitGuard()
        enterTUI()
        defer { leaveTUI(); saveState() }
        reloadAll {
            reloadProjects()  // categories first: the row of a project depends on them
            loadState(preferredProject: initialProject)
        }
        fetchSharedBacklogs()

        while true {
            absorbBacklogRuns()
            syncSelection()
            render()
            guard let key = readKey(pasteFallback: acceptsText) else { continue }
            if key == .eof { return 0 }  // terminal gone: quit instead of spinning on read()
            if key == .resize { needsClear = true; continue }
            if key == .wake { continue }  // a shared backlog was fetched or carried: taken in at the top
            if tooSmall {
                // nothing to see, so nothing to act on – except quitting
                if key == .char("q") || key == .ctrlC { return quitAfterCarrying() }
                continue
            }
            status = nil  // a message lasts until the next key press; the key is then handled as usual
            statusBacklog = []
            if let asked = pendingStartConfirm {
                // „V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten? [j/N]“
                pendingStartConfirm = nil
                if key == .char("j") || key == .char("J") {
                    startConfirmedID = asked.id
                    openAIPicker(forRelease: false)
                } else {
                    say(.hint, "Nicht gestartet – \(asked.tag) bleibt, wie es ist.")
                }
                continue
            }
            if let asked = pendingDienstChoice {
                pendingDienstChoice = nil
                if case .char(let c) = key, let n = Int(String(c)), n >= 1, n <= asked.dienste.count {
                    applyDienst(.release(dienst: asked.dienste[n - 1]), to: asked.item)
                } else {
                    say(.hint, "Nicht freigegeben – \(asked.item.tag) bleibt, wie es ist.")
                }
                continue
            }
            if overlay != .none { handleOverlay(key); continue }
            if inputMode != .normal {
                handleInput(key)
                if quitRequested { return quitAfterCarrying() }
                continue
            }

            switch key {
            case .paste: say(.hint, Self.pasteOutsideField)
            case .char("q"), .ctrlC:
                return quitAfterCarrying()
            case .escape:
                if !filterText.isEmpty { changeFilter { $0 = "" } }
                else if !markedItemIDs.isEmpty { markedItemIDs.removeAll(); say(.hint, "Markierung aufgehoben.") }
                else if activePane == .items { switchPane(to: .projects) }
                else { say(.hint, "Beenden mit [q].") }  // Esc only steps back, it never quits
            case .tab:
                if selectedProject != nil { switchPane(to: activePane == .projects ? .items : .projects) }
            case .left:
                if activePane == .items {
                    if case .header(let k, _, _, let c, _) = selectedItemRow, !c { collapsedStages.insert(k) }
                    else { switchPane(to: .projects) }
                } else if case .header(let n, _, let c) = selectedProjectRow, !c {
                    collapsedCategories.insert(n); saveState()
                }
            case .right:
                if activePane == .projects, case .header(let n, _, let c) = selectedProjectRow {
                    if c { collapsedCategories.remove(n); saveState() }
                } else if activePane == .items, case .header(let k, _, _, let c, _) = selectedItemRow {
                    if c { collapsedStages.remove(k) }
                } else if selectedProject != nil {
                    switchPane(to: .items)
                }
            case .up, .char("k"): moveSelection(-1)
            case .down, .char("j"): moveSelection(1)
            case .pageUp: moveSelection(-pageSize())
            case .pageDown: moveSelection(pageSize())
            case .home, .char("g"): moveSelection(to: 0)
            case .end, .char("G"): moveSelection(to: Int.max)
            case .char(" "):
                if activePane == .projects, case .header(let n, _, _) = selectedProjectRow {
                    if collapsedCategories.contains(n) { collapsedCategories.remove(n) } else { collapsedCategories.insert(n) }
                    saveState()
                } else if activePane == .items, case .header(let k, _, _, _, _) = selectedItemRow {
                    if collapsedStages.contains(k) { collapsedStages.remove(k) } else { collapsedStages.insert(k) }
                } else if activePane == .items, let item = selectedItem {
                    if markedItemIDs.contains(item.id) { markedItemIDs.remove(item.id) } else { markedItemIDs.insert(item.id) }
                    moveSelection(1)
                } else if activePane == .projects {
                    sayChooseItemFirst()
                }
            case .char("*"):
                if activePane == .items, let group = groupAtSelection(), !group.ids.isEmpty {
                    let all = BatchMarks.state(of: group.ids, marked: markedItemIDs) == .all
                    markedItemIDs = BatchMarks.toggleAll(group.ids, in: markedItemIDs)
                    say(.hint, all ? "Markierung in „\(group.title)“ aufgehoben." : "Alle \(group.ids.count) in „\(group.title)“ markiert.")
                } else if activePane == .projects {
                    sayChooseItemFirst()
                }
            case .enter:
                if activePane == .projects, case .header(let n, _, _) = selectedProjectRow {
                    if collapsedCategories.contains(n) { collapsedCategories.remove(n) } else { collapsedCategories.insert(n) }
                    saveState()
                } else if activePane == .items, case .header(let k, _, _, _, _) = selectedItemRow {
                    if collapsedStages.contains(k) { collapsedStages.remove(k) } else { collapsedStages.insert(k) }
                } else if let item = focusedItem, let question = DienstState.of(item).startAnywayQuestion(tag: item.tag) {
                    // the Relaybox-Dienst builds it: asked in the bottom line first
                    pendingStartConfirm = item
                    say(.hint, "\(question) [j/N]", keepingEnd: Self.startAnywayTail(question))
                } else if let item = focusedItem, let me = workingMe(item), let question = item.startAnywayQuestion(me: me) {
                    // someone else builds on it: asked in the bottom line first
                    pendingStartConfirm = item
                    say(.hint, "\(question) [j/N]", keepingEnd: Self.startAnywayTail(question))
                } else {
                    openAIPicker(forRelease: false)
                }
            case .char("o"), .char("O"), .char("i"), .char("I"):
                if focusedItem != nil { openDetail() }
                else { sayChooseItemFirst() }
            case .char("n"), .char("N"):
                guard requireProject() != nil else { break }
                createKindIdx = 0; formTitle = ""; formDetails = ""; formActiveField = 0; formSplitFeature = true
                overlay = .createType
            case .char("x"), .char("X"):
                if activePane == .items {
                    let targets = bulkOrCurrent()
                    if !targets.isEmpty { pendingDelete = targets; overlay = .confirmDelete }
                } else {
                    sayChooseItemFirst()
                }
            case .char("f"), .char("F"):
                // never on the item last chosen while the project pane is active: no row is highlighted there
                if activePane == .projects {
                    sayChooseItemFirst()
                } else if let proj = selectedProject {
                    let targets = bulkOrCurrent().filter { $0.stage != .done }
                    let saved = poolWrite(targets) { it in try ctx.pool.update(id: it.id, project: it.project) { $0.stage = .done } }
                    if !targets.isEmpty {
                        markedItemIDs.removeAll()
                        changed(proj)
                        reloadItems()
                        if saved { say(.ok, "\(targets.count) Vorhaben als Fertig markiert.") }
                    }
                }
            case .char("t"), .char("T"):
                if let item = focusedItem { openDoc(item) } else { sayChooseItemFirst() }
            case .char("b"), .char("B"):
                toggleRelease()
            case .char("/"): filterBeforeEdit = filterText; inputMode = .filter
            case .char(":"): inputMode = .command; commandBuffer = ""
            case .char("?"): helpScroll = 0; overlay = .help
            case .char("s"), .char("S"):
                guard requireProject() != nil else { break }
                runExternal { proj in _ = WorkflowCommands.sync(ctx: ctx, project: proj?.name) }
            case .char("u"), .char("U"):
                guard let proj = requireProject() else { break }
                // changed files are committed and sent: ask first (counted now, not from the cache)
                let dirty = proj.hasUnsafePath ? 0 : GitSync.gitDirtyCount(in: proj.localPath(projectsDir: ctx.config.projectsDir))
                dirtyCache[proj.name] = dirty
                if dirty > 0 { parkDirtyCount = dirty; overlay = .confirmPark } else { park() }
            case .char("v"), .char("V"):
                guard requireProject() != nil else { break }
                runExternal { proj in if let proj { _ = WorkflowCommands.proposeIdeas(ctx: ctx, project: proj) } }
            case .char("a"), .char("A"):
                guard requireProject() != nil else { break }
                runExternal { proj in
                    guard let proj else { return }
                    let ref = focusedItem?.tag ?? UI.ask("Vorhaben-Nr")
                    if !ref.isEmpty { _ = WorkflowCommands.elaborateItem(ctx: ctx, project: proj, ref: ref) }
                }
            case .char("p"), .char("P"):
                guard requireProject() != nil else { break }
                runExternal { proj in
                    guard let proj else { return }
                    let auto = UI.confirm("Bei grünem Ergebnis direkt als Fertig übernehmen?", defaultYes: false)
                    _ = WorkflowCommands.reviewAndMerge(ctx: ctx, project: proj, itemRef: focusedItem?.tag, autoMergeFlag: auto, reviewerOverride: nil, developedWithOverride: nil)
                }
            case .char("d"), .char("D"):
                guard requireProject() != nil else { break }
                runExternal { proj in
                    guard let proj else { return }
                    let design = ctx.pool.drives(project: proj.name).config.effectiveDesign
                    let mode = UI.ask("[1] UI-Entwurf  [2] Bild/Asset  (mit \(design.label))", defaultValue: "1")
                    if mode == "2" {
                        let desc = UI.ask("Beschreibung")
                        if !desc.isEmpty { _ = WorkflowCommands.runAsset(ctx: ctx, project: proj, description: desc, driveOverride: nil) }
                    } else {
                        let ref = focusedItem?.tag ?? UI.ask("Vorhaben-Nr")
                        if !ref.isEmpty { _ = WorkflowCommands.runDesign(ctx: ctx, project: proj, ref: ref, driveOverride: nil) }
                    }
                }
            case .char("r"):
                PoolFile.resetStall()  // the pool may answer again (a time limit ran out earlier)
                reloadAll()
                if poolNotice == nil { say(.ok, "Aktualisiert.") }  // otherwise the pool's line shows at once
                fetchSharedBacklogs()
            case .char("R"):
                openAIPicker(forRelease: true)
            default: break
            }
        }
    }

    // MARK: - Overlays

    private func openAIPicker(forRelease: Bool) {
        guard let proj = requireProject() else { return }
        aiPickerDrives = AIRunner.installedDrives()
        guard !aiPickerDrives.isEmpty else { say(.error, "Keine KI-CLI gefunden."); return }
        loadPickerSettings(project: proj.name)
        // the project's build AI; with an entry that can't be used the first installed one (the choice then starts)
        aiPickerIdx = aiPickerDefault.flatMap { aiPickerDrives.firstIndex(of: $0) } ?? 0
        aiPickerForRelease = forRelease
        aiPickerModelInput = nil
        overlay = .aiPicker
    }

    /// Reads the AIs and models that apply in `project` for the picker.
    private func loadPickerSettings(project: String) {
        let drives = ctx.pool.drives(project: project)
        aiPickerProjectDrives = drives
        aiPickerModels = ctx.pool.loadOrganization().models
        if case .invalid? = drives.sources[.bauen] { aiPickerDefault = nil } else { aiPickerDefault = drives.config.develop }
    }

    /// The model `drive` builds with in the selected project (no call value: project → all projects → the AI's default).
    private func pickerModel(_ drive: DriveKind) -> (model: ModelName?, source: ModelSource) {
        ModelChoice.resolve(role: .bauen, drive: drive.cliSlug, project: selectedProject?.name, explicit: nil,
                            settings: aiPickerModels)
    }

    /// The suggestions for model names of `drive` (`ModelSuggestions`), leafed through with `↑`/`↓` in the model input.
    private func pickerSuggestions(_ drive: DriveKind) -> [String] {
        ModelSuggestions.list(for: drive.cliSlug, settings: aiPickerModels)
    }

    /// What the model field (`m`) starts with: the name that applies, a broken stored name as it is, else empty.
    private func pickerModelPrefill(_ drive: DriveKind) -> String {
        let resolved = pickerModel(drive)
        if case .invalid(let stored) = resolved.source { return TerminalText.line(stored) }
        return resolved.model?.value ?? ""
    }

    /// `f` in the picker: the marked AI becomes the project's build AI (`kiJeProjekt`), nothing starts. The build AI for
    /// all projects removes the project's own entry instead.
    private func rememberPickedDrive() {
        guard let proj = selectedProject, aiPickerDrives.indices.contains(aiPickerIdx) else { return }
        let kind = aiPickerDrives[aiPickerIdx]
        let name = TerminalText.line(proj.name)
        let global = ctx.pool.drives(project: nil).config.develop
        let hasEntry = aiPickerProjectDrives?.entries[.bauen] != nil
        do {
            if kind == global {
                if hasEntry {
                    let hadReviewer = aiPickerProjectDrives?.entries[.pruefen] != nil
                    try ctx.pool.setProjectDrive(nil, role: .bauen, project: proj.name, installed: aiPickerDrives)
                    var text = "\(name) nutzt für Bauen wieder die KI aller Projekte."
                    // a reviewer entry that changes nothing any more went along
                    if hadReviewer, ctx.pool.drives(project: proj.name).entries[.pruefen] == nil {
                        let reviewer = DriveName.of(.pruefen, in: ctx.pool.drives(project: nil).config)
                        text += " " + DriveMessages.reviewerBackToGlobal(reviewer: reviewer)
                    }
                    say(.ok, text)
                } else {
                    say(.hint, "\(name) nutzt für Bauen schon die KI aller Projekte (\(kind.label)).")
                }
            } else {
                let switched = try ctx.pool.setProjectDrive(kind.cliSlug, role: .bauen, project: proj.name,
                                                            installed: aiPickerDrives)
                var text = "Gemerkt: In \(name) läuft Bauen mit \(kind.label)."
                if let switched { text += " Prüfen dort jetzt: \(switched.label)." }
                say(.ok, text)
            }
        } catch {
            say(.error, TerminalText.line(error.localizedDescription))
        }
        loadPickerSettings(project: proj.name)
    }

    /// Text input is active: a form, the criterion field, the filter or the command line.
    private var acceptsText: Bool {
        switch overlay {
        case .createForm, .editForm, .addCriterion: return true
        case .aiPicker: return aiPickerModelInput != nil
        case .none: return inputMode != .normal
        default: return false
        }
    }

    private static let pasteOutsideField = "Einfügen geht nur in einem Eingabefeld."

    private func handleOverlay(_ key: Key) {
        // (in the delete and save dialogs a paste cancels like any other key)
        if case .paste = key, overlay != .createForm, overlay != .editForm, overlay != .addCriterion, overlay != .confirmDelete,
           overlay != .confirmPark, !(overlay == .aiPicker && aiPickerModelInput != nil) {
            confirmRemoveCriterion = false  // a question is never answered by pasted text
            say(.hint, Self.pasteOutsideField)
            return
        }
        switch overlay {
        case .none: return
        case .help:
            // only Esc, q and ? close; every other key does nothing here
            switch key {
            case .escape, .char("q"), .char("?"): overlay = .none
            case .up, .char("k"): helpScroll = max(0, helpScroll - 1)
            case .down, .char("j"):
                let (cols, rows) = termSize()
                let lines = helpView(cols: cols)
                helpScroll = min(max(0, lines.count - helpHeight(lines, rows: rows)), helpScroll + 1)
            default: break
            }
        case .aiPicker:
            if let input = aiPickerModelInput {
                // the model for this one session (`m`): nothing is saved
                switch key {
                case .escape: aiPickerModelInput = nil
                case .backspace: if !input.isEmpty { aiPickerModelInput = String(input.dropLast()) }
                case .clearLine: aiPickerModelInput = ""
                case .paste(let text): aiPickerModelInput = input + TerminalKey.fieldText(text, multiline: false)
                case .enter:
                    let k = aiPickerDrives[aiPickerIdx]
                    if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        aiPickerModelInput = nil; overlay = .none; launchPickedAI(k, driveDefault: true)
                    } else if let model = ModelName(input) {
                        aiPickerModelInput = nil; overlay = .none; launchPickedAI(k, model: model)
                    } else {
                        say(.error, ModelName.problem(input) ?? "")
                    }
                case .char(let c): aiPickerModelInput = input + String(c)
                case .up, .down:
                    // ↑/↓ leaf through the suggestions – a help: any other name can still be typed
                    let list = pickerSuggestions(aiPickerDrives[aiPickerIdx])
                    guard !list.isEmpty else { say(.hint, ModelSuggestions.hint(for: aiPickerDrives[aiPickerIdx].cliSlug) ?? ""); break }
                    let next: Int
                    // a name already in the field (prefilled or chosen) is where leafing starts
                    if let idx = aiPickerSuggestionIdx ?? list.firstIndex(of: input.trimmingCharacters(in: .whitespaces)) {
                        next = key == .up ? max(0, idx - 1) : min(list.count - 1, idx + 1)
                    } else {
                        next = key == .up ? list.count - 1 : 0
                    }
                    aiPickerSuggestionIdx = next
                    aiPickerModelInput = list[next]
                default: break
                }
                return
            }
            switch key {
            case .escape, .char("q"): overlay = .none
            case .up, .char("k"): aiPickerIdx = max(0, aiPickerIdx - 1)
            case .down, .char("j"): aiPickerIdx = min(aiPickerDrives.count - 1, aiPickerIdx + 1)
            case .enter:
                let k = aiPickerDrives[aiPickerIdx]; overlay = .none; launchPickedAI(k)
            case .char(let c) where c >= "1" && c <= "9":
                if let idx = Int(String(c)), idx >= 1, idx <= aiPickerDrives.count {
                    overlay = .none; launchPickedAI(aiPickerDrives[idx - 1])
                }
            case .char("m"), .char("M"):
                aiPickerModelInput = pickerModelPrefill(aiPickerDrives[aiPickerIdx])
                aiPickerSuggestionIdx = nil
            case .char("f"), .char("F"): rememberPickedDrive()
            default: break
            }
        case .createType:
            switch key {
            case .escape, .char("q"): overlay = .none
            case .up, .char("k"): createKindIdx = max(0, createKindIdx - 1)
            case .down, .char("j"): createKindIdx = min(CreateKind.allCases.count - 1, createKindIdx + 1)
            case .char("1"): createKindIdx = 0; overlay = .createForm
            case .char("2"): createKindIdx = 1; overlay = .createForm
            case .char("3"): createKindIdx = 2; overlay = .createForm
            case .enter: overlay = .createForm
            default: break
            }
        case .createForm, .editForm:
            let isEdit = (overlay == .editForm)
            switch key {
            case .escape: overlay = isEdit ? .itemDetail : .none
            case .tab, .down, .up:
                let maxF = (!isEdit && createKindIdx == 2) ? 2 : 1
                formActiveField = (key == .up) ? max(0, formActiveField - 1) : (formActiveField + 1) % (maxF + 1)
            case .char(" ") where !isEdit && createKindIdx == 2 && formActiveField == 2:
                formSplitFeature.toggle()
            case .paste(let text):
                // title is one line; the story keeps its line breaks
                if formActiveField == 0 { formTitle += TerminalKey.fieldText(text, multiline: false) }
                else if formActiveField == 1 { formDetails += TerminalKey.fieldText(text, multiline: true) }
                else { say(.hint, Self.pasteOutsideField) }
            case .backspace:
                if formActiveField == 0, !formTitle.isEmpty { formTitle.removeLast() }
                else if formActiveField == 1, !formDetails.isEmpty { formDetails.removeLast() }
            case .clearLine:
                if formActiveField == 0 { formTitle = "" } else if formActiveField == 1 { formDetails = "" }
            case .enter:
                if formActiveField == 0 && !formTitle.trimmingCharacters(in: .whitespaces).isEmpty && formDetails.isEmpty {
                    formActiveField = 1
                } else {
                    saveForm(isEdit: isEdit)
                }
            case .char(let c):
                if formActiveField == 0 { formTitle.append(c) }
                else if formActiveField == 1 { formDetails.append(c) }
            default: break
            }
        case .itemDetail:
            guard let item = selectedItem else { overlay = .none; return }
            if confirmRemoveCriterion {
                // only j/y remove; Enter, Esc and every other key keep the criterion
                confirmRemoveCriterion = false
                if key == .char("j") || key == .char("J") || key == .char("y") || key == .char("Y") {
                    removeMarkedCriterion(of: item)
                } else {
                    say(.hint, "Nichts entfernt.")
                }
                return
            }
            switch key {
            case .escape, .char("q"), .char("o"), .char("O"), .char("i"), .char("I"): overlay = .none
            case .up, .char("k"): moveInDetail(item, by: -1)
            case .down, .char("j"): moveInDetail(item, by: 1)
            case .char(" "):
                if let c = markedCriterion(of: item) { toggleCriterion(c, of: item) }
            case .char("-"):
                if markedCriterion(of: item) != nil { confirmRemoveCriterion = true }
            case .char("e"), .char("E"):
                formTitle = item.title; formDetails = item.details; formActiveField = 0; overlay = .editForm
            case .char("c"), .char("C"):
                criterionInput = ""; overlay = .addCriterion
            case .char("g"), .char("G"):
                switch ClipboardAttachment.saveScreenshot(to: item, pool: ctx.pool) {
                case .success(let f):
                    if let p = selectedProject { changed(p) }
                    reloadItems(); say(.ok, "Screenshot angehängt: \(f)")
                case .failure(let e): say(.error, e.localizedDescription)
                }
            case .char("f"), .char("F"):
                let saved = poolWrite([item]) { it in try ctx.pool.update(id: it.id, project: it.project) { $0.stage = .done } }
                if let p = selectedProject { changed(p) }
                reloadItems(); overlay = .none
                if saved { say(.ok, "\(item.tag) als Fertig markiert.") }
            case .char("x"), .char("X"):
                pendingDelete = [item]; overlay = .confirmDelete
            case .char("t"), .char("T"):
                openDoc(item)
            default: break
            }
        case .addCriterion:
            switch key {
            case .escape: overlay = .itemDetail
            case .backspace: if !criterionInput.isEmpty { criterionInput.removeLast() }
            case .clearLine: criterionInput = ""
            case .paste(let text): criterionInput += TerminalKey.fieldText(text, multiline: false)
            case .enter:
                let t = criterionInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty, let item = selectedItem {
                    _ = poolWrite([item]) { it in try ctx.pool.update(id: it.id, project: it.project) { $0.criteria.append(Criterion(text: t)) } }
                    if let p = selectedProject { changed(p) }
                    reloadItems()
                }
                overlay = .itemDetail
            case .char(let c): criterionInput.append(c)
            default: break
            }
        case .confirmDelete:
            // only j/y delete (there is no way back in the cockpit); Enter, Esc and every other key cancel
            switch key {
            case .char("j"), .char("J"), .char("y"), .char("Y"):
                let done = pendingDelete
                let saved = poolWrite(done) { it in try ctx.pool.update(id: it.id, project: it.project) { $0.isDiscarded = true } }
                if let p = selectedProject { changed(p) }
                markedItemIDs.removeAll(); pendingDelete = []; overlay = .none
                reloadItems()
                if saved { say(.ok, done.count == 1 ? "\(done[0].tag) gelöscht." : "\(done.count) Vorhaben gelöscht.") }
            default:
                pendingDelete = []; overlay = .none
                say(.hint, "Nichts gelöscht.")
            }
        case .confirmPark:
            // j/y/Enter save; Esc and every other key cancel
            overlay = .none
            switch key {
            case .char("j"), .char("J"), .char("y"), .char("Y"), .enter: park()
            default: say(.hint, "Nichts gesichert.")
            }
        }
    }

    /// „Stand sichern“ (`rb park`) for the selected project, outside the cockpit.
    private func park() {
        runExternal { proj in _ = WorkflowCommands.park(ctx: ctx, project: proj?.name) }
    }

    // MARK: - Documentation (RF-95)

    /// The state of `it`'s documentation in the project shown (nil: its settings can't be read).
    private func docState(_ it: WorkItem) -> DocItemState? {
        guard let settings = docSettings else { return nil }
        return DocOverview.state(of: it, index: docIndex, settings: settings)
    }

    /// `t`: the documentation of `item` – shown like `rb doku zeigen` when it is here, else written like `rb doku <Nr>`
    /// with its questions (outside the cockpit, back with Enter). Only on another machine so far: a hint, no AI.
    private func openDoc(_ item: WorkItem) {
        guard requireProject() != nil else { return }
        guard let state = docState(item) else {
            say(.error, "Die Doku-Einstellungen des Projekts lassen sich gerade nicht lesen.")
            return
        }
        if case .notHere = state {
            say(.hint, docIndex == nil ? "\(item.tag): Das Projekt liegt nicht auf diesem Rechner – hier keine Doku."
                                       : "Die Doku zu \(item.tag) liegt bisher nur auf einem anderen Rechner – erst Stand holen ([s]).")
            return
        }
        runExternal { proj in
            guard let proj else { return }
            if state.canShow {
                _ = DocCommands.run(ctx: ctx, call: .show(ref: item.tag), project: proj)
            } else {
                _ = DocCommands.run(ctx: ctx, call: .write(ref: item.tag, drive: nil, model: nil, fresh: false), project: proj)
            }
        }
    }

    private func saveForm(isEdit: Bool) {
        let t = formTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { say(.error, "Titel darf nicht leer sein."); return }
        if isEdit, let item = selectedItem {
            let details = formDetails.trimmingCharacters(in: .whitespacesAndNewlines)
            // not saved: the form stays open with the text, the reason is in the status line
            guard poolWrite([item], { it in try ctx.pool.update(id: it.id, project: it.project) { $0.title = t; $0.details = details } })
            else { return }
            if let p = selectedProject { changed(p) }
            reloadItems(); overlay = .itemDetail; say(.ok, "\(item.tag) gespeichert.")
            return
        }
        guard let proj = requireProject() else { overlay = .none; return }
        let kind = CreateKind(rawValue: createKindIdx) ?? .idea
        if kind == .feature {
            if let created = poolCreate({
                _ = try ctx.pool.createFeature(project: proj.name, title: t, details: formDetails)
                return try ctx.pool.createItem(project: proj.name, title: t, details: formDetails, stage: .ideas, isBug: false)
            }) {
                changed(proj)
                reloadItems(); overlay = .none
                if formSplitFeature {
                    runExternal { _ in _ = WorkflowCommands.elaborateItem(ctx: ctx, project: proj, ref: created.tag) }
                } else {
                    say(.ok, "Feature angelegt (\(created.tag)).")
                }
            }
        } else {
            if let created = poolCreate({
                try ctx.pool.createItem(project: proj.name, title: t, details: formDetails, stage: .ideas, isBug: kind == .bug)
            }) {
                changed(proj)
                reloadItems(); overlay = .none
                say(.ok, "\(created.tag) angelegt.")
            }
        }
    }

    /// Writes `change` for every item; at the first failure (pool moved away, file not readable) the reason goes into
    /// the status line and false comes back – the caller then doesn't report success.
    private func poolWrite(_ items: [WorkItem], _ change: (WorkItem) throws -> WorkItem?) -> Bool {
        do {
            for it in items { _ = try change(it) }
            return true
        } catch {
            say(.error, error.localizedDescription)
            return false
        }
    }

    /// Creates something in the pool; on failure nil comes back and the reason is in the status line.
    private func poolCreate<T>(_ create: () throws -> T) -> T? {
        do {
            return try create()
        } catch {
            say(.error, error.localizedDescription)
            return nil
        }
    }

    /// The selected project; without one the status line says what to do and nil comes back (no overlay opens, the
    /// screen stays). An empty pool gets the way to the first project.
    private func requireProject() -> ProjectEntry? {
        if let p = selectedProject { return p }
        say(.hint, ctx.projects.isEmpty ? Self.addProjectFirst : "Erst links ein Projekt auswählen.")
        return nil
    }

    private static let addProjectFirst = "Erst ein Projekt hinzufügen: :projekt add <Ordner>"

    /// An item key without a focused item: „Erst mit [Tab] …“ – in an empty pool the way to the first project instead.
    private func sayChooseItemFirst() {
        say(.hint, ctx.projects.isEmpty ? Self.addProjectFirst : Self.chooseItemFirst)
    }

    /// The own name for „in Arbeit bei <Name>“ – asked (`TaskPool.author(of:)`, once per project) only for an item whose
    /// newest build session names a person; nil otherwise.
    private func workingMe(_ item: WorkItem) -> String? {
        guard item.workingAuthor != nil, let project = item.project else { return nil }
        return ctx.pool.author(of: project)
    }

    /// Shows `text` in the bottom line until the next key press.
    /// Quitting while the carrier still carries a change (made just before `q`): waits for it – at most
    /// `quitWaitSeconds`, `q` or Ctrl-C again quits at once – so the change doesn't stay waiting until the next run.
    /// Nothing is lost either way: the copy keeps it. Fetching only (nothing waits) never holds up quitting.
    private func quitAfterCarrying() -> Int32 {
        guard carrier.isBusy, sharedProjects.contains(where: { project in
            SharedBacklog.pendingCount(in: SharedBacklog.copyDir(project: project, stateDir: ctx.pool.stateDir)) > 0
        }) else { return 0 }
        say(.progress, "Übertrage Änderungen am gemeinsamen Backlog … [q] beendet sofort")
        render()
        let deadline = Date().addingTimeInterval(Self.quitWaitSeconds)
        while carrier.isBusy, Date() < deadline {
            if let byte = readByte(timeoutMs: 200), byte == UInt8(ascii: "q") || byte == 3 { break }
        }
        return 0
    }

    /// How long quitting waits for a carrying still under way (its own time limits end it earlier).
    private static let quitWaitSeconds: TimeInterval = 30

    private func say(_ kind: StatusKind, _ text: String, keepingEnd tail: String? = nil) {
        status = (kind, text)
        statusTail = tail
        statusBacklog = []
    }

    /// The end of „V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten? [j/N]“ that stays whole in a narrow
    /// window (the name is cut instead): the question and its keys.
    private static func startAnywayTail(_ question: String) -> String {
        for ask in ["Trotzdem hier starten?", "Trotzdem starten?"] where question.hasSuffix(ask) { return " \(ask) [j/N]" }
        return " [j/N]"
    }

    // MARK: - Relaybox-Dienst (`b`)

    /// `b` on the chosen item: released → take the release back; otherwise release it for the dienst the project allows
    /// (several: asked in the bottom line). Only the marker is written – the stage stays, nothing starts here.
    private func toggleRelease() {
        guard let item = focusedItem else { sayChooseItemFirst(); return }
        guard let project = item.project else { return }
        if case .freigegeben = DienstState.of(item).phase {
            applyDienst(.withdraw, to: item)
            return
        }
        let permission: DienstPermission
        do {
            permission = try ctx.pool.dienstPermission(project: project)
        } catch {
            say(.error, error.localizedDescription)
            return
        }
        let allowed = permission.allowedServices
        guard let first = allowed.first else {
            say(.hint, DienstActions.noneAllowed(project: project))
            return
        }
        if let problem = DienstActions.problem(.release(dienst: first), item: item) {
            say(.hint, problem)
            return
        }
        guard allowed.count > 1 else {
            applyDienst(.release(dienst: first), to: item)
            return
        }
        let choices = allowed.prefix(9).enumerated().map { "[\($0.offset + 1)] \($0.element)" }.joined(separator: " ")
        pendingDienstChoice = (item, Array(allowed.prefix(9)))
        say(.hint, "Für welchen Dienst? \(choices)", keepingEnd: " \(choices)")
    }

    /// Writes the marker of `action` at `item` (checked again on the item as it is read) and says what happened.
    private func applyDienst(_ action: DienstItemAction, to item: WorkItem) {
        guard let project = item.project else { return }
        do {
            guard let done = try ctx.pool.applyDienstAction(action, id: item.id, project: project,
                                                             machine: ctx.config.machineName) else {
                say(.error, "\(item.tag) gibt es nicht mehr.")
                reloadItems()
                return
            }
            if let entry = ctx.projects.first(where: { $0.name == project }) { changed(entry) }
            reloadItems()
            say(.ok, DienstActions.doneText(action, tag: done.item.tag, dienst: done.dienst))
        } catch let problem as DienstSentence {
            say(.hint, problem.sentence)
        } catch {
            say(.error, "\(item.tag): \(error.localizedDescription)")
        }
    }

    /// Starts `kind` for the project (or the release). `model`/`driveDefault`: the model typed after `m` – for this one
    /// session, like `--modell`; empty there = the AI's own model.
    private func launchPickedAI(_ kind: DriveKind, model: ModelName? = nil, driveDefault: Bool = false) {
        guard let proj = selectedProject else { return }
        let isRel = aiPickerForRelease; aiPickerForRelease = false
        let ref = focusedItem?.tag
        // asked in the bottom line already (`pendingStartConfirm`): not a second time in the terminal
        let confirmed = startConfirmedID != nil && startConfirmedID == focusedItem?.id
        startConfirmedID = nil
        leaveTUI()
        let code: Int32
        if isRel {
            code = WorkflowCommands.releaseWithAI(ctx: ctx, project: proj, explicitDrive: kind, model: model, driveDefault: driveDefault)
        } else {
            code = WorkflowCommands.launchAI(ctx: ctx, project: proj, explicitDrive: kind, itemRef: ref, askForItem: false,
                                             model: model, driveDefault: driveDefault, askIfOthersWork: !confirmed)
        }
        // nothing started, or the AI ended with an error: what rb or the AI said (e.g. an invalid or rejected model)
        // must stay readable – wait for Enter like `runExternal`
        if code != 0 {
            print()
            print("  \(UI.dim("Enter drücken, um zu Relaybox zurückzukehren …"))", terminator: "")
            Console.flush()
            _ = Console.readLine()
        }
        enterTUI(); reloadAll()
        if code != 0 {
            say(.error, isRel ? "Die Release-Sitzung endete mit einem Fehler." : "\(kind.label) endete mit einem Fehler oder startete nicht.")
        } else {
            say(.ok, isRel ? "Release-Sitzung beendet." : "Zurück aus \(kind.label).")
        }
    }

    private func handleInput(_ key: Key) {
        switch inputMode {
        case .filter:
            switch key {
            case .enter: inputMode = .normal
            case .escape: changeFilter { $0 = filterBeforeEdit }; inputMode = .normal
            case .backspace: if !filterText.isEmpty { changeFilter { $0.removeLast() } }
            case .clearLine: if !filterText.isEmpty { changeFilter { $0 = "" } }
            case .paste(let text): changeFilter { $0 += TerminalKey.fieldText(text, multiline: false) }
            case .char(let c): changeFilter { $0.append(c) }
            default: break
            }
        case .command:
            switch key {
            case .escape: inputMode = .normal; commandBuffer = ""
            case .backspace: if !commandBuffer.isEmpty { commandBuffer.removeLast() }
            case .clearLine: commandBuffer = ""
            case .paste(let text): commandBuffer += TerminalKey.fieldText(text, multiline: false)
            case .enter:
                let line = commandBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                inputMode = .normal; commandBuffer = ""
                guard !line.isEmpty else { return }
                // return through run() so its defer restores the terminal and saves the state (exit() would skip it)
                if line == "q" || line == "quit" { quitRequested = true; return }
                let toks = ShellWords.split(line)
                // a typo must not leave the cockpit for a page that only says „Unbekannter Befehl“
                guard let first = toks.first, CLICommands.runsFromCockpit(first) else {
                    say(.error, "Unbekannter Befehl „\(TerminalText.line(toks.first ?? line))“. :hilfe zeigt alle Befehle.")
                    return
                }
                runExternal { proj in
                    var full: [String] = []
                    if let proj, !["pool", "antriebe", "status", "hilfe", "install", "archiv", "reaktivieren", "rechner", "machine", "update", "aktualisieren"].contains(toks.first?.lowercased() ?? "") {
                        full += ["-p", proj.name]
                    }
                    _ = RBMain.run(args: full + toks)
                }
            case .char(let c): commandBuffer.append(c)
            default: break
            }
        case .normal: break
        }
    }

    private func runExternal(_ body: (ProjectEntry?) -> Void) {
        let proj = selectedProject
        leaveTUI()
        body(proj)
        print()
        print("  \(UI.dim("Enter drücken, um zu Relaybox zurückzukehren …"))", terminator: "")
        Console.flush()
        _ = Console.readLine()
        enterTUI()
        reloadAll()
    }

    // MARK: - Shared backlogs (RF-25)

    /// Something was written into `project`: the mirror follows, and a shared backlog carries it in the background.
    private func changed(_ project: ProjectEntry) {
        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        if sharedProjects.contains(project.name) { carrier.run([project], afterChange: true) }
    }

    /// At the start and on `r`: fetches every shared backlog in the background (the keys stay usable).
    private func fetchSharedBacklogs() {
        let shared = ctx.projects.filter { sharedProjects.contains($0.name) }
        if !shared.isEmpty { carrier.run(shared, afterChange: false) }
    }

    /// Where the backlog of `project` lies and what waits in it (local git only) – nil for a private one.
    private func sharedStatus(_ project: String) -> BacklogStatus? {
        sharedProjects.contains(project) ? SharedBacklog.status(project: project, pool: ctx.pool) : nil
    }

    /// Takes in what the background fetched or carried: counters and the items on the right follow, results worth a
    /// line go into the bottom line (after a message already there, which stays) and their full sentences into the help.
    private func absorbBacklogRuns() {
        let runs = carrier.take()
        guard !runs.isEmpty else { return }
        var touched = Set<String>()
        var said = statusBacklog
        for run in runs {
            for entry in run.results {
                touched.insert(entry.project)
                guard BacklogCockpitLine.worthSaying(entry.result) else { continue }
                // a later result of the same project replaces the earlier one
                said.removeAll { $0.project == entry.project }
                said.append(entry)
            }
        }
        for name in touched where name != itemsProject {
            itemCounts[name] = ctx.pool.loadItems(project: name).filter { !$0.isDiscarded && $0.stage != .done }.count
        }
        if let shown = itemsProject, touched.contains(shown) { refreshShownItems() }
        guard !said.isEmpty, said.map(\.project) != statusBacklog.map(\.project)
                || zip(said, statusBacklog).contains(where: { $0.result.message != $1.result.message }) else { return }
        lastBacklogMessages = said.flatMap { [$0.result.message] + ($0.result.techHint.map { [$0] } ?? []) }
        let failing = said.contains { !$0.result.ok }
        let kind: StatusKind = failing ? .hint : .ok
        if let current = status, current.kind != .progress, !current.text.isEmpty {
            // the message of the action stays in front; the worse of both colours
            status = (current.kind == .error || (current.kind == .hint && kind == .ok) ? current.kind : kind, current.text)
        } else {
            status = (kind, "")
        }
        statusBacklog = said
    }

    /// The items on the right read anew without losing the place: the same item stays selected, marks stay (for the
    /// items still there) – for what came in from the shared backlog while one looks at it.
    private func refreshShownItems() {
        guard let proj = selectedProject, proj.name == itemsProject else { return }
        let keep = selectedItem?.id
        items = ctx.pool.loadItems(project: proj.name).filter { !$0.isDiscarded }
        itemCounts[proj.name] = items.filter { $0.stage != .done }.count
        markedItemIDs.formIntersection(Set(items.map(\.id)))
        backlogStatus = sharedStatus(proj.name)
        let rows = itemRows()
        if let keep, let idx = rows.firstIndex(where: { if case .item(let it) = $0 { return it.id == keep } else { return false } }) {
            selectedItemRowIdx = idx
        }
        selectedItemRowIdx = min(selectedItemRowIdx, max(0, rows.count - 1))
    }

    /// The bottom line with the results of shared backlogs in `width` columns: `lead` (the action's message) in front
    /// when everything fits, „[?] Hilfe“ behind when there is room; the short forms themselves are cut last (the number
    /// of waiting changes stays).
    private func backlogStatusText(lead: String, width: Int) -> String {
        let full = BacklogCockpitLine.text(statusBacklog, width: .max)
        let help = " · [?] Hilfe"
        let front = lead.isEmpty ? "" : TerminalText.line(lead) + " · "
        for candidate in [front + full + help, front + full, full + help, full]
        where TerminalText.width(candidate) <= width {
            return candidate
        }
        return BacklogCockpitLine.text(statusBacklog, width: width)
    }

    // MARK: - Data

    /// Reads every project anew – list, categories, counters and git (start, `r`, back from outside the cockpit).
    /// It can take a while with many projects, so the bottom line says „Lade Projekte …“ meanwhile. `load` is the
    /// reading (default: `reloadProjects`); the items of the selected project follow.
    private func reloadAll(_ load: () -> Void) {
        say(.progress, "Lade Projekte …")
        loadingProjects = true
        render()
        status = nil
        statusBacklog = []
        load()
        loadingProjects = false
        reloadItems()
    }

    private func reloadAll() { reloadAll { reloadProjects() } }

    /// The full read: project list, categories, open items of every project, branch and changed files (git).
    /// Small changes to items only recount the selected project (`reloadItems`).
    private func reloadProjects() {
        // the backlog settings and copies may have changed elsewhere (another terminal, the app, another machine):
        // read them anew – the carrier shares this instance
        ctx.pool.forgetBacklogPlaces()
        movedNotice = PoolMigration.movedMarker(in: ctx.config.poolPath)?.terminalNotice
        // the pool first (slow while a sync folder still downloads – the bottom line then says so), git after it
        let root = ctx.pool.rootURL
        var stalledFile = countedAtLoad ? ctx.stalledFile : nil
        var availability = ctx.availability
        var keptLocal = ctx.keptLocal
        var listNotLocal = countedAtLoad ? ctx.listNotLocal : nil
        whilePoolLoads {
            do {
                try PoolFile.probe(root)  // knock first (see `CLIContext.load`)
            } catch TaskPool.PoolError.timedOut(let file) {
                if stalledFile == nil { stalledFile = file }
            } catch {}
            ctx.projects = ctx.pool.loadProjects()
            categories = ctx.pool.loadOrganization().categories
            itemCounts = [:]
            for p in ctx.projects {
                itemCounts[p.name] = ctx.pool.loadItems(project: p.name).filter { !$0.isDiscarded && $0.stage != .done }.count
            }
            guard !countedAtLoad, !PoolFile.stalled else { return }
            // what lies only online – counted without opening anything (the same count as in `rb`)
            for file in ["projects.conf", "organize.json"] where listNotLocal == nil {
                do {
                    _ = try PoolFile.exists(root.appendingPathComponent(file), root: root)
                } catch TaskPool.PoolError.notLocal(_, let service) {
                    listNotLocal = (file, service)
                } catch {}
            }
            availability = ctx.pool.availability()
            keptLocal = availability.notLocalCount > 0 && !PoolFile.stalled ? PoolFile.keptLocal(folder: root) : nil
        }
        countedAtLoad = false
        projectListUnreadable = ctx.projects.isEmpty && (PoolFile.stalled || stalledFile != nil || listNotLocal?.file == "projects.conf")
        if PoolFile.stalled || stalledFile != nil {
            poolNotice = (.error, PoolPresenceNotice.cockpitNotAnswering)
            let location = PoolFile.location(of: root, availability: availability)
            poolHelp = PoolPresenceNotice.stalled(file: stalledFile ?? root.lastPathComponent, location: location)
                + ["[r] versucht es noch einmal."]
        } else if let list = listNotLocal {
            poolNotice = (.hint, PoolPresenceNotice.cockpitListLine(file: list.file, service: list.service))
            var lines = PoolPresenceNotice.listNotLocal(file: list.file, service: list.service)
            lines[lines.count - 1] += " Danach [r] drücken."
            poolHelp = lines
        } else if let line = PoolPresenceNotice.cockpitLine(availability, keptLocal: keptLocal) {
            poolNotice = (.hint, line)
            poolHelp = PoolPresenceNotice.cockpitHelp(availability: availability, poolPath: ctx.config.poolPath, keptLocal: keptLocal)
        } else {
            poolNotice = nil
            poolHelp = []
        }
        localProjects = []
        sharedProjects = Set(ctx.projects.map(\.name).filter { SharedBacklog.isShared(project: $0, pool: ctx.pool) })
        for p in ctx.projects {
            let path = p.localPath(projectsDir: ctx.config.projectsDir)
            // a folder of another system's machine (`isForeignPath`) doesn't lie here
            if !p.isForeignPath, FileManager.default.fileExists(atPath: path) { localProjects.insert(p.name) }
            branchCache[p.name] = GitSync.gitBranch(in: path)
            dirtyCache[p.name] = GitSync.gitDirtyCount(in: path)
        }
    }

    /// Reads the pool with `body`. Takes it longer than two seconds, the bottom line says why one waits
    /// (`PoolLoadNotice`) and counts the seconds; the next frame draws the line anew. Only on the full screen.
    private func whilePoolLoads<T>(_ body: () -> T) -> T {
        guard inRawMode, !tooSmall else { return body() }
        let (cols, rows) = termSize()
        // the bottom line is the last row (see `render`); only strings go to the background queue
        let style = "\(pal.barBG)\(pal.muted)", reset = pal.reset, terminal = terminal
        let notice = SlowNotice { seconds in
            let line = TerminalText.fit(TerminalText.line(PoolLoadNotice.statusLine(seconds: seconds)), width: cols - 1)
            let frame = "\u{1B}[?2026h\u{1B}[\(rows);1H\(style) \(line)\(reset)\u{1B}[?2026l"
            terminal.write(Array(frame.utf8))
        }
        defer { notice.stop() }
        return body()
    }

    /// Switches the active pane. The filter belongs to the pane it was typed in, so it is cleared – and the
    /// selected project stays the same even though the project list changes with the filter.
    private func switchPane(to pane: Pane) {
        let keep = selectedProject?.name
        filterText = ""
        activePane = pane
        if let keep {
            // without the filter a project in a collapsed category has no row: open its category
            collapsedCategories.remove(categories.first { $0.projects.contains(keep) }?.name ?? Self.looseCategoryKey)
            _ = selectProject(named: keep)
        }
    }

    /// Changes the filter text and keeps the project selection on the same project while it is still listed.
    /// In the item pane the selection goes to the first matching item; once the filter is gone again it stays on the
    /// item that was selected (the one just found).
    private func changeFilter(_ change: (inout String) -> Void) {
        let keep = selectedProject?.name
        let keepItem = activePane == .items ? selectedItem?.id : nil
        change(&filterText)
        if activePane == .projects, let keep, !selectProject(named: keep) { selectedRowIdx = 0 }
        if activePane == .items {
            let rows = itemRows()
            let same = rows.firstIndex { if case .item(let it) = $0 { return it.id == keepItem } else { return false } }
            let first = rows.firstIndex { if case .item = $0 { return true } else { return false } }
            if filterText.isEmpty, let same { selectedItemRowIdx = same } else if let first { selectedItemRowIdx = first }
        }
    }

    /// Clamps both selections to their lists and reloads the items when the selected project changed
    /// (filtering, collapsing …): the right pane must always show the project named in its header.
    private func syncSelection() {
        selectedRowIdx = min(max(0, selectedRowIdx), max(0, projectRows().count - 1))
        if selectedProject?.name != itemsProject { reloadItems() }
        selectedItemRowIdx = min(max(0, selectedItemRowIdx), max(0, itemRows().count - 1))
    }

    private func reloadItems() {
        // marks belong to the project they were set in: say so when a project change drops them
        if !markedItemIDs.isEmpty, selectedProject?.name != itemsProject {
            say(.hint, "Markierung aufgehoben (Projekt gewechselt).")
        }
        itemsProject = selectedProject?.name
        guard let proj = selectedProject else { items = []; backlogStatus = nil; docSettings = nil; docIndex = nil; return }
        items = whilePoolLoads { ctx.pool.loadItems(project: proj.name) }.filter { !$0.isDiscarded }
        backlogStatus = sharedStatus(proj.name)
        docSettings = whilePoolLoads { try? ctx.pool.loadDocSettings(project: proj.name) }
        docIndex = docSettings.flatMap { settings in
            DocCommands.folderHere(ctx, proj).map { DocIndex.read(kind: .vorhaben, projectDir: $0, settings: settings) }
        }
        // the counter behind the project name follows at once (no reading of the other projects, no git)
        itemCounts[proj.name] = items.filter { $0.stage != .done }.count
        markedItemIDs.removeAll()
        selectedItemRowIdx = min(selectedItemRowIdx, max(0, itemRows().count - 1))
    }

    private func projectRows() -> [ProjectRow] {
        let q = (activePane == .projects ? filterText : "").lowercased()
        let filtered = q.isEmpty ? ctx.projects : ctx.projects.filter { $0.name.lowercased().contains(q) }
        if categories.isEmpty { return filtered.map { .project($0) } }
        var rows: [ProjectRow] = []
        var used = Set<String>()
        for cat in categories {
            let list = filtered.filter { cat.projects.contains($0.name) }
            if list.isEmpty && !q.isEmpty { continue }
            let col = collapsedCategories.contains(cat.name) && q.isEmpty
            rows.append(.header(name: cat.name, count: list.count, collapsed: col))
            if !col { for p in list { rows.append(.project(p)); used.insert(p.name) } }
            else { for p in list { used.insert(p.name) } }
        }
        let loose = filtered.filter { !used.contains($0.name) }
        if !loose.isEmpty {
            let col = collapsedCategories.contains(Self.looseCategoryKey) && q.isEmpty
            rows.append(.header(name: Self.looseCategoryKey, count: loose.count, collapsed: col))
            if !col { for p in loose { rows.append(.project(p)) } }
        }
        return rows
    }

    /// The items the list shows, with the filter applied (collapsed groups included).
    private func listedItems() -> [WorkItem] {
        let q = (activePane == .items ? filterText : "").lowercased()
        return q.isEmpty ? items : items.filter { "\($0.tag) \($0.title) \($0.details)".lowercased().contains(q) }
    }

    /// `*`: the group of the selected row (its header or one of its items) – all its listed items, also when folded.
    private func groupAtSelection() -> (title: String, ids: [String])? {
        let stage: Stage
        switch selectedItemRow {
        case .header(let k, _, _, _, _)?: stage = k == "build" ? .build : (k == "ideas" ? .ideas : .done)
        case .item(let it)?: stage = it.stage
        default: return nil
        }
        return (stage.label, listedItems().filter { $0.stage == stage }.map(\.id))
    }

    private func itemRows() -> [ItemRow] {
        let q = (activePane == .items ? filterText : "").lowercased()
        let f = listedItems()
        let groups: [(String, String, [WorkItem], String)] = [
            ("build", "BAUEN", f.filter { $0.stage == .build }, pal.warn),
            ("ideas", "IDEEN", f.filter { $0.stage == .ideas }, pal.cyan),
            ("done", "FERTIG", f.filter { $0.stage == .done }, pal.ok)
        ]
        var rows: [ItemRow] = []
        for (k, title, list, col) in groups where !list.isEmpty {
            let collapsed = collapsedStages.contains(k) && q.isEmpty
            rows.append(.header(key: k, title: title, count: list.count, collapsed: collapsed, color: col))
            if !collapsed { for it in list { rows.append(.item(it)) } }
        }
        return rows
    }

    private var selectedProjectRow: ProjectRow? {
        let r = projectRows(); guard !r.isEmpty else { return nil }
        return r[min(max(0, selectedRowIdx), r.count - 1)]
    }

    private var selectedProject: ProjectEntry? {
        let r = projectRows()
        guard !r.isEmpty else { return nil }
        let idx = min(max(0, selectedRowIdx), r.count - 1)
        if case .project(let p) = r[idx] { return p }
        for row in r { if case .project(let p) = row { return p } }
        return nil
    }

    private var selectedItemRow: ItemRow? {
        let r = itemRows(); guard !r.isEmpty else { return nil }
        return r[min(max(0, selectedItemRowIdx), r.count - 1)]
    }

    private var selectedItem: WorkItem? {
        if case .item(let it) = selectedItemRow { return it }
        return nil
    }

    /// The item the keys act on: only while the item pane is active (the project pane highlights no item).
    private var focusedItem: WorkItem? { activePane == .items ? selectedItem : nil }

    private static let chooseItemFirst = "Erst mit [Tab] ein Vorhaben auswählen."

    /// The right pane of an empty pool.
    private static let noProjectLines = [
        "  So kommt das erste Projekt dazu:",
        "  im Projektordner  rb projekt add  ausführen",
        "  oder hier  :projekt add <Ordner>  eingeben."
    ]

    /// Key bar of the project pane, most important first (the bar shows as many as fit).
    private static let projectKeys = [
        "[↑↓] Wählen", "[Tab] Vorhaben", "[Enter] KI starten", "[n] Neu", "[s] Holen", "[u] Sichern",
        "[/] Filter", "[v] Vorschläge", "[R] Release"
    ]
    /// Key bar of the item pane, most important first.
    private static let itemKeys = [
        "[↑↓] Wählen", "[Tab] Projekte", "[o] Details", "[n] Neu", "[f] Fertig", "[Enter] KI starten",
        "[Leer] Markieren", "[p] Prüfen", "[x] Löschen", "[/] Filter", "[a] Ausarbeiten", "[d] Design", "[t] Doku"
    ]
    /// Always at the right end of the key bar, whatever the width.
    private static let alwaysKeys = ["[?] Hilfe", "[q] Ende"]

    private func bulkOrCurrent() -> [WorkItem] {
        guard activePane == .items else { return [] }
        if !markedItemIDs.isEmpty { return items.filter { markedItemIDs.contains($0.id) } }
        return focusedItem.map { [$0] } ?? []
    }

    private func moveSelection(_ delta: Int) {
        let current = activePane == .projects ? selectedRowIdx : selectedItemRowIdx
        let (sum, overflow) = current.addingReportingOverflow(delta)
        moveSelection(to: overflow ? (delta < 0 ? 0 : Int.max) : sum)
    }

    /// Puts the selection of the active pane on row `idx`, kept inside the list (0 = first row, `Int.max` = last).
    private func moveSelection(to idx: Int) {
        if activePane == .projects {
            let r = projectRows(); guard !r.isEmpty else { return }
            selectedRowIdx = min(max(0, idx), r.count - 1)
            reloadItems()
        } else {
            let r = itemRows(); guard !r.isEmpty else { return }
            selectedItemRowIdx = min(max(0, idx), r.count - 1)
        }
    }

    /// Rows of the active pane's list that show at once in this window (as `render()` lays them out).
    private func visibleRows(for pane: Pane) -> Int {
        let (_, rows) = termSize()
        let bodyH = max(6, rows - 4)
        if pane == .projects { return bodyH - 1 }
        let previewH = rows < 16 ? 2 : 4
        return max(2, bodyH - previewH) - 1
    }

    /// Page Up/Down move by the visible rows of the list minus one (one row stays in view).
    private func pageSize() -> Int { max(1, visibleRows(for: activePane) - 1) }

    // MARK: - Render

    /// The project folder in the header: branch and changed files, or why there are none.
    /// A branch wider than `branchWidth` columns ends with „…“.
    private func folderState(_ p: ProjectEntry, branchWidth: Int = .max) -> String {
        guard localProjects.contains(p.name) else { return "noch nicht auf diesem Rechner" }
        var branch = branchCache[p.name] ?? "-"
        guard branch != "-" else { return "noch kein Stand" }
        if TerminalText.width(branch) > branchWidth { branch = TerminalText.fit(branch, width: branchWidth) }
        let n = dirtyCache[p.name] ?? 0
        return "\(branch) · " + (n == 0 ? "keine Änderungen" : n == 1 ? "1 Datei geändert" : "\(n) Dateien geändert")
    }

    private func render() {
        let (cols, rows) = termSize()
        tooSmall = cols < Self.minCols || rows < Self.minRows
        if tooSmall { renderTooSmall(cols: cols, rows: rows); return }
        let leftW = min(max(26, cols / 4), 34)
        let rightW = max(20, cols - leftW - 3)
        let bodyH = max(6, rows - 4)
        let pRows = projectRows()
        let iRows = itemRows()
        let proj = selectedProject

        var out = "\u{1B}[?2026h\u{1B}[?25l\u{1B}[?7l"
        if needsClear { out += "\u{1B}[0m\u{1B}[2J"; needsClear = false }
        // Top header bar
        let topLeft = " ◆ relaybox"
        // the header never runs over the window's edge: a long branch name is cut first („…“), then the whole text
        let metaRoom = max(1, cols - topLeft.count - 3)
        func meta(branchWidth: Int) -> String {
            TerminalText.line(proj.map { "\(folderState($0, branchWidth: branchWidth)) · \(ctx.config.machineName)" } ?? ctx.config.machineName)
        }
        var rightMeta = meta(branchWidth: .max)
        if TerminalText.width(rightMeta) > metaRoom, let proj {
            let over = TerminalText.width(rightMeta) - metaRoom
            rightMeta = meta(branchWidth: max(8, TerminalText.width(TerminalText.line(branchCache[proj.name] ?? "")) - over))
            if TerminalText.width(rightMeta) > metaRoom { rightMeta = TerminalText.fit(rightMeta, width: metaRoom) }
        }
        if let movedNotice {
            out += "\u{1B}[1;1H\(pal.barBG)\(pal.acc)\(pal.bold)\(topLeft)\(pal.reset)\(pal.barBG)\(pal.warn)"
                + padPlain("  ! \(movedNotice)", max(0, cols - topLeft.count)) + pal.reset
        } else {
            let padTop = max(1, cols - topLeft.count - TerminalText.width(rightMeta) - 1)
            out += "\u{1B}[1;1H\(pal.barBG)\(pal.acc)\(pal.bold)\(topLeft)\(pal.reset)\(pal.barBG)" + String(repeating: " ", count: padTop) + "\(pal.muted)\(rightMeta) \(pal.reset)"
        }

        // Top border
        out += "\u{1B}[2;1H\(pal.bg)\(pal.border)╭" + String(repeating: "─", count: leftW) + "┬" + String(repeating: "─", count: rightW) + "╮\(pal.reset)"

        let previewH = rows < 16 ? 2 : 4  // a low window keeps more room for the list (`visibleRows` mirrors this)
        let listH = max(2, bodyH - previewH)
        // keep the selection on screen: row r of a pane shows entry scroll + r - 1
        projectScroll = ScrollWindow.offset(current: projectScroll, selected: selectedRowIdx, count: pRows.count, visible: bodyH - 1)
        itemScroll = ScrollWindow.offset(current: itemScroll, selected: selectedItemRowIdx, count: iRows.count, visible: listH - 1)
        func marks(_ off: Int, _ count: Int, _ visible: Int) -> String {
            (off > 0 ? " ▲" : "") + (off + visible < count ? " ▼" : "")
        }
        let pMarks = marks(projectScroll, pRows.count, bodyH - 1)
        let iMarks = marks(itemScroll, iRows.count, listH - 1)

        for r in 0..<bodyH {
            let rowNum = 3 + r
            let leftStr: String = {
                if r == 0 {
                    let active = activePane == .projects
                    let lead = active ? "› " : "  "
                    let plain = "PROJEKTE (\(ctx.projects.count))"
                    var title = lead + plain
                    // what the number behind each project means, where it fits
                    let explained = title + " · offene Vorhaben"
                    if TerminalText.width(explained + pMarks) <= leftW { title = explained }
                    if active, !filterText.isEmpty {
                        let room = leftW - pMarks.count
                        title = FilterLabel.fit(before: "\(lead)\(plain) · ", filter: filterText, after: "", width: room)
                            ?? FilterLabel.fit(before: "\(lead)PROJEKTE · ", filter: filterText, after: "", width: room)
                            ?? title
                    }
                    return paneHeader(title + pMarks, active: active, width: leftW)
                }
                if activePane == .projects, !filterText.isEmpty, pRows.isEmpty {
                    let lines = noMatchLines(width: leftW)
                    return r - 1 < lines.count ? lines[r - 1] : String(repeating: " ", count: leftW)
                }
                if ctx.projects.isEmpty {
                    let none = loadingProjects ? "  Lade Projekte …"
                        : projectListUnreadable ? "  Projektliste fehlt." : "  Noch kein Projekt."
                    return r == 1 ? "\(pal.bg)\(pal.muted)\(padPlain(none, leftW))\(pal.reset)" : String(repeating: " ", count: leftW)
                }
                let idx = projectScroll + r - 1
                guard idx < pRows.count else { return String(repeating: " ", count: leftW) }
                let sel = (activePane == .projects && idx == selectedRowIdx)
                switch pRows[idx] {
                case .header(let name, let c, let col):
                    let label = name == Self.looseCategoryKey ? "OHNE KATEGORIE" : name.uppercased()
                    let txt = selectionMark(" \(col ? "▸" : "▾") \(label) (\(c))", sel)
                    return "\(sel ? pal.selBG : pal.bg)\(pal.muted)\(pal.bold)\(padPlain(txt, leftW))\(pal.reset)"
                case .project(let p):
                    let cnt = itemCounts[p.name] ?? 0
                    let mark = (dirtyCache[p.name] ?? 0) > 0 ? "●" : "○"
                    // the chosen project keeps its „›“ while the items are active; in the active pane the mark
                    // follows the selection (a category row then carries it alone)
                    let current = activePane == .projects ? sel : p.name == proj?.name
                    let line = selectionMark("  \(mark) \(padPlain(p.name, max(4, leftW - 8))) \(cnt > 0 ? "\(cnt)" : ".")", current)
                    let col = sel ? "\(pal.selBG)\(pal.acc)\(pal.bold)" : (current ? "\(pal.bg)\(pal.acc)" : "\(pal.bg)\(pal.text)")
                    return "\(col)\(padPlain(line, leftW))\(pal.reset)"
                }
            }()

            let rightStr: String = {
                if r == 0 {
                    let active = activePane == .items
                    let lead = active ? "› " : "  "
                    var title = lead + (proj.map { "BACKLOG · \(TerminalText.line($0.name))" } ?? "BACKLOG")
                    // a shared backlog says so – shorter where the window is narrow
                    if let proj, backlogStatus?.isShared == true {
                        let name = TerminalText.line(proj.name)
                        let forms = ["\(title) · gemeinsames Backlog", "\(lead)\(name) · gemeinsames Backlog",
                                     "\(title) · gemeinsam", "\(lead)\(name) · gemeinsam"]
                        title = forms.first { TerminalText.width($0 + iMarks) <= rightW } ?? forms[3]
                    }
                    if active, !filterText.isEmpty {
                        let hits = iRows.reduce(0) { if case .item = $1 { return $0 + 1 } else { return $0 } }
                        let room = rightW - iMarks.count
                        title = FilterLabel.fit(before: "\(title) · ", filter: filterText, after: " (\(hits) von \(items.count))", width: room)
                            ?? FilterLabel.fit(before: "\(title) · ", filter: filterText, after: "", width: room)
                            ?? title
                    }
                    return paneHeader(title + iMarks, active: active, width: rightW)
                }
                if r >= listH, !ctx.projects.isEmpty {
                    if r == listH {
                            let pTitle = focusedItem.map { "─ VORSCHAU · \($0.tag) · \($0.stage.label) " } ?? "─ VORSCHAU "
                        return "\(pal.bg)\(pal.border)\(padPlain(pTitle, rightW, fill: "─"))\(pal.reset)"
                    }
                    let pIdx = r - listH - 1
                    guard let it = focusedItem else {
                        let hint = activePane == .items ? (iRows.isEmpty ? "" : "  Mit ↑/↓ ein Vorhaben auswählen.")
                            : (proj != nil ? "  [Tab] wechselt zu den Vorhaben dieses Projekts." : "")
                        return pIdx == 0 ? "\(pal.bg)\(pal.muted)\(padPlain(hint, rightW))\(pal.reset)" : "\(pal.bg)" + String(repeating: " ", count: rightW)
                    }
                    let lines = previewLines(it, width: rightW)
                    return pIdx < lines.count ? lines[pIdx] : "\(pal.bg)" + String(repeating: " ", count: rightW)
                }
                if activePane == .items, !filterText.isEmpty, iRows.isEmpty {
                    let lines = noMatchLines(width: rightW)
                    return r - 1 < lines.count ? lines[r - 1] : "\(pal.bg)" + String(repeating: " ", count: rightW)
                }
                // empty states say what comes next (an empty pool has no preview: its lines may use the whole pane)
                let empty = emptyLines(ctx.projects.isEmpty
                    ? (loadingProjects ? [] : projectListUnreadable ? poolHelp.map { "  " + TerminalText.line($0) } : Self.noProjectLines)
                    : (proj != nil && items.isEmpty ? ["  Noch keine Vorhaben. [n] legt das erste an."] : []), width: rightW)
                if !empty.isEmpty {
                    return r - 1 < empty.count ? "\(pal.bg)\(pal.muted)\(padPlain(empty[r - 1], rightW))\(pal.reset)" : "\(pal.bg)" + String(repeating: " ", count: rightW)
                }
                let idx = itemScroll + r - 1
                guard idx < iRows.count else { return "\(pal.bg)" + String(repeating: " ", count: rightW) }
                let sel = (activePane == .items && idx == selectedItemRowIdx)
                switch iRows[idx] {
                case .header(_, let t, let c, let col, let color):
                    let txt = selectionMark(" \(col ? "▸" : "▾") \(t) (\(c))", sel)
                    return "\(sel ? pal.selBG : pal.bg)\(color)\(pal.bold)\(padPlain(txt, rightW))\(pal.reset)"
                case .item(let it):
                    let marked = markedItemIDs.contains(it.id)
                    let badge: String = {
                        switch it.reviewBadge {
                        case .passed(let rev, _, _): " [✓ \(rev)]"
                        case .rejected(let rev, _, _): " [✗ \(rev)]"
                        case .unreviewed: " [? ungeprüft]"
                        case .none: ""
                        }
                    }()
                    let prefix = marked ? " * " : "   "
                    // not carried into the shared backlog yet (its number may still change)
                    let waits = backlogStatus?.pendingItemIDs.contains(it.id) == true ? " [wartet]" : ""
                    // someone else builds on it (shared backlog)
                    let working = workingMe(it).flatMap { it.workingBadge(me: $0) }.map { " [\($0)]" } ?? ""
                    // the Relaybox-Dienst: released, building, failed
                    let dienst = DienstState.of(it).badge.map { " [\($0.text)]" } ?? ""
                    let txt = selectionMark("\(prefix)\(it.tag) \(it.title)\(working)\(dienst)\(badge)\(waits)", sel)
                    let fg = it.isBug ? pal.err : (it.stage == .build ? pal.warn : (it.stage == .done ? pal.ok : pal.text))
                    let lead = "\(sel ? pal.selBG : pal.bg)\(fg)\(sel ? pal.bold : "")"
                    // „Fertig“ with an outdated documentation: a dimmed „Doku alt“ behind it (RF-95)
                    if it.stage == .done, case .outdated? = docState(it) {
                        let mark = " Doku alt"
                        let room = rightW - TerminalText.width(mark)
                        if room >= 8 {
                            let shown = TerminalText.width(TerminalText.line(txt)) <= room ? TerminalText.line(txt) : padPlain(txt, room)
                            let rest = max(0, room - TerminalText.width(shown))
                            return "\(lead)\(shown)\(pal.muted)\(mark)\(String(repeating: " ", count: rest))\(pal.reset)"
                        }
                    }
                    return "\(lead)\(padPlain(txt, rightW))\(pal.reset)"
                }
            }()

            out += "\u{1B}[\(rowNum);1H\(pal.bg)\(pal.border)│\(pal.reset)\(leftStr)\(pal.bg)\(pal.border)│\(pal.reset)\(rightStr)\(pal.bg)\(pal.border)│\(pal.reset)"
        }

        // Bottom border
        let botRow = 3 + bodyH
        out += "\u{1B}[\(botRow);1H\(pal.bg)\(pal.border)╰" + String(repeating: "─", count: leftW) + "┴" + String(repeating: "─", count: rightW) + "╯\(pal.reset)"

        // Key bar / input bar
        let barRow = botRow + 1
        if inputMode == .filter {
            let hint = "  [Enter] übernehmen · [Esc] abbrechen "
            if cols - hint.count >= 30 {
                let field = fieldView(" /", filterText, active: true, width: cols - hint.count)
                out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.cyan)\(field)\(pal.muted)\(hint)\(pal.reset)"
            } else {
                // too narrow for the hint: the whole line is the field
                out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.cyan)\(fieldView(" /", filterText, active: true, width: cols))\(pal.reset)"
            }
        } else if inputMode == .command {
            // nothing typed yet: what the line is for, as long as it fits (with the project, else without)
            let keys = " · [Enter] ausführen · [Esc] abbrechen "
            let forProject = proj.map { "   rb-Befehl für \(TerminalText.line($0.name))\(keys)" }
            let hint = !commandBuffer.isEmpty ? nil
                : [forProject, "   rb-Befehl\(keys)"].compactMap { $0 }.first { TerminalText.width(" :_" + $0) <= cols }
            if let hint {
                out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.acc) :_\(pal.muted)\(padPlain(hint, cols - 3))\(pal.reset)"
            } else {
                out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.acc)\(fieldView(" :", commandBuffer, active: true, width: cols))\(pal.reset)"
            }
        } else if let status {
            let (color, mark) = switch status.kind {
            case .ok: (pal.ok, "✓")
            case .hint: (pal.warn, "!")
            case .error: (pal.err, "✗")
            case .progress: (pal.muted, "")
            }
            let room = cols - 1 - (mark.isEmpty ? 0 : 2)
            var text = statusBacklog.isEmpty ? status.text : backlogStatusText(lead: status.text, width: room)
            if statusBacklog.isEmpty, let tail = statusTail, text.hasSuffix(tail) {
                // a question: its keys stay visible, the sentence before them is cut
                text = TerminalText.fit(String(text.dropLast(tail.count)), keeping: tail, width: room)
            }
            let line = mark.isEmpty ? text : "\(mark) \(text)"
            out += "\u{1B}[\(barRow);1H\(pal.barBG)\(color) \(padPlain(line, cols - 1))\(pal.reset)"
        } else if !markedItemIDs.isEmpty {
            // as long as items are marked, the line says so (from the state, so it is never out of date)
            let line = "\(markedItemIDs.count) markiert · [x] Löschen · [f] Fertig · [Esc] Aufheben"
            out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.acc) \(padPlain(line, cols - 1))\(pal.reset)"
        } else if let poolNotice {
            let color = poolNotice.kind == .error ? pal.err : pal.warn
            let line = "\(poolNotice.kind == .error ? "✗" : "!") \(poolNotice.text) · [?] Hilfe"
            out += "\u{1B}[\(barRow);1H\(pal.barBG)\(color) \(padPlain(line, cols - 1))\(pal.reset)"
        } else {
            let keys = KeyBar.fit(left: activePane == .projects ? Self.projectKeys : Self.itemKeys, right: Self.alwaysKeys, width: cols)
            out += "\u{1B}[\(barRow);1H\(pal.barBG)\(pal.text)\(padPlain(keys, cols))\(pal.reset)"
        }

        if overlay != .none { out += renderOverlay(cols: cols, rows: rows) }
        out += "\u{1B}[?2026l"
        terminal.write(Array(out.utf8))
    }

    /// Instead of a broken frame: „Fenster zu klein für Relaybox.“ and the size needed, centred (wrapped if even
    /// that is too wide). The next normal frame starts on a wiped screen.
    private func renderTooSmall(cols: Int, rows: Int) {
        // words that stay together on one line
        let atoms = [
            ["Fenster", "zu", "klein", "für", "Relaybox."],
            ["Bitte", "auf", "mindestens", "\(Self.minCols) × \(Self.minRows)", "vergrößern", "(jetzt \(cols) × \(rows))."]
        ]
        var lines: [(text: String, bold: Bool)] = []
        for (n, words) in atoms.enumerated() {
            var line = ""
            for w in words {
                if !line.isEmpty, TerminalText.width(line) + 1 + TerminalText.width(w) > cols { lines.append((line, n == 0)); line = "" }
                line += line.isEmpty ? w : " \(w)"
            }
            if !line.isEmpty { lines.append((line, n == 0)) }
        }
        var out = "\u{1B}[?2026h\u{1B}[?25l\u{1B}[0m\u{1B}[2J"
        let top = max(0, (rows - lines.count) / 2)
        for (i, line) in lines.enumerated() where top + i < rows {
            let text = TerminalText.prefix(line.text, width: cols)
            let left = max(0, (cols - TerminalText.width(text)) / 2)
            out += "\u{1B}[\(top + i + 1);\(left + 1)H\(line.bold ? pal.bold : pal.muted)\(text)\(pal.reset)"
        }
        out += "\u{1B}[?2026l"
        needsClear = true
        terminal.write(Array(out.utf8))
    }

    /// The colour of the dienst's line: red for a failure, yellow while released or building, otherwise dimmed.
    private func dienstColor(_ state: DienstState) -> String {
        switch state.phase {
        case .fehler: pal.err
        case .freigegeben, .baut: pal.warn
        default: pal.muted
        }
    }

    private func previewLines(_ it: WorkItem, width: Int) -> [String] {
        var out: [String] = ["\(pal.bg)\(pal.text)\(pal.bold)\(padPlain(" \(it.title)", width))\(pal.reset)"]
        switch it.reviewBadge {
        case .passed(let r, let s, let m):
            out.append("\(pal.bg)\(pal.ok)\(padPlain(" ✓ Geprüft (\(ItemNote.withModel(r, m))): \(s)", width))\(pal.reset)")
        case .rejected(let r, let s, let m):
            out.append("\(pal.bg)\(pal.err)\(padPlain(" ✗ Zurückgegeben (\(ItemNote.withModel(r, m))): \(s)", width))\(pal.reset)")
        case .unreviewed: out.append("\(pal.bg)\(pal.warn)\(padPlain(" ? Fertig gebaut – wartet auf Zweit-KI-Prüfung ([p])", width))\(pal.reset)")
        case .none: break
        }
        if let me = workingMe(it), let line = it.workingLine(me: me) {
            out.append("\(pal.bg)\(pal.warn)\(padPlain(" " + line, width))\(pal.reset)")
        }
        let dienst = DienstState.of(it)
        if let summary = dienst.summary {
            out.append("\(pal.bg)\(dienstColor(dienst))\(padPlain(" " + summary, width))\(pal.reset)")
        }
        if !it.details.isEmpty {
            out.append("\(pal.bg)\(pal.muted)\(padPlain(" " + it.details.replacingOccurrences(of: "\n", with: " "), width))\(pal.reset)")
        }
        if !it.criteria.isEmpty {
            // the third line: visible even when the preview has only three rows
            let done = it.criteria.filter(\.checked).count
            out.insert("\(pal.bg)\(pal.muted)\(padPlain(" Abnahmekriterien: \(done) von \(it.criteria.count) erfüllt", width))\(pal.reset)", at: min(2, out.count))
        }
        return out
    }

    // MARK: - Help

    /// The cockpit's help (`?`): section titles start in the first column, keys are indented by two, their meaning
    /// starts in column 17. No line longer than 72 characters.
    /// Beim Ändern README › Tasten im Cockpit mitziehen.
    private static let helpLines: [String] = [
        "Bewegen",
        "  ↑ ↓  (j k)     Zeile wählen",
        "  Bild↑ Bild↓    Seitenweise blättern",
        "  g  G           Anfang / Ende der Liste (auch Pos1 / Ende)",
        "  Tab  ← →       Spalte wechseln, Gruppe auf-/zuklappen",
        "  Leertaste      Gruppe auf-/zuklappen · Vorhaben markieren",
        "  *              Ganze Gruppe markieren (nochmal: aufheben)",
        "  /              Liste filtern",
        "  Esc            Zurück (Filter, Markierung, Spalte)",
        "Vorhaben",
        "  n              Neu: Idee, Bug oder Feature",
        "  o  (i)         Details ansehen",
        "                 dort: e Bearbeiten · c Kriterium · g Bild anhängen",
        "                 Leer Abhaken · - Kriterium entfernen · t Doku",
        "  f              Als Fertig markieren",
        "  x              Löschen (mit Rückfrage)",
        "  b              Zum Bauen freigeben / zurücknehmen (Relaybox-Dienst)",
        "KI-Sitzungen (starten nur auf Tastendruck)",
        "  Enter          KI für Projekt oder gewähltes Vorhaben starten",
        "  Enter, dann m  Modell nur für diese Sitzung wählen (↑/↓: Vorschläge)",
        "  Enter, dann f  Markierte KI als Bau-KI für dieses Projekt merken",
        "  v              Ideen vorschlagen lassen",
        "  a              Vorhaben ausarbeiten lassen",
        "  p              Von einer zweiten KI prüfen lassen",
        "  d              Design oder Bild (GPT, Gemini oder Claude Design)",
        "  t              Doku ansehen oder schreiben lassen",
        "  R              Neue Fassung veröffentlichen",
        "Stand",
        "  s              Stand holen (rb sync)",
        "  u              Stand sichern (rb park), bei Änderungen mit Rückfrage",
        "  r              Anzeige neu laden",
        "Sonstiges",
        "  :              rb-Befehl für das gewählte Projekt",
        "                 z. B. :archivieren, :archiv, :antriebe",
        "                 :antriebe modell bauen opus",
        "                 :antriebe setzen pruefen claude -p <Projekt>",
        "  Strg-U         Eingabefeld leeren",
        "  ?              Diese Hilfe",
        "  q              Beenden",
        "Zeichen",
        "  ● / ○          Projekt hat geänderte Dateien / keine",
        "  Zahl           offene Vorhaben des Projekts",
        "  *              markiert",
        "  [✓ KI]         geprüft",
        "  [✗ KI]         zurückgegeben",
        "  [? ungeprüft]  wartet auf Prüfung",
        "  Doku alt       seit der Doku wurde weitergebaut (t)",
        "  [wartet]       noch nicht ins gemeinsame Backlog übertragen",
        "  [bei Name]     jemand anderes baut gerade daran",
        "  [freigegeben]  für den Relaybox-Dienst zum Bauen freigegeben",
        "  [Dienst baut]  der Relaybox-Dienst baut gerade daran",
        "  [Dienst: Fehler]",
        "                 Bauen beim Relaybox-Dienst fehlgeschlagen"
    ]

    /// The help's sentence about shared backlogs (shown when a project has one).
    private static let sharedBacklogHelp = "Änderungen werden nach jeder Aktion übertragen; „wartet“ = noch nicht "
        + "übertragen (Nummer kann sich ändern)."

    /// Column where the meaning of a key starts in `helpLines`.
    private static let helpTextColumn = 17

    /// `helpLines` for this window: a line that is too wide breaks inside its meaning, continued in the same column.
    private func helpView(cols: Int) -> [(heading: Bool, text: String)] {
        let room = Self.wideOverlayWidth(cols: cols) - 4  // frame and one space on each side
        var out: [(heading: Bool, text: String)] = []
        func section(_ heading: String, _ texts: [String]) {
            guard !texts.isEmpty else { return }
            out.append((true, heading))
            for text in texts {
                for (i, part) in TerminalText.wrap(TerminalText.line(text), width: max(10, room - 4)).enumerated() {
                    out.append((false, (i == 0 ? "  • " : "    ") + part))
                }
            }
        }
        // the full sentences of the last message about shared backlogs (the bottom line has only their short form)
        section("Letzte Meldung", lastBacklogMessages)
        if !sharedProjects.isEmpty { section("Gemeinsames Backlog", [Self.sharedBacklogHelp]) }
        // files that lie only online / a pool that doesn't answer: what it means and what helps, first
        section("Pool", poolHelp)
        for line in Self.helpLines {
            let heading = !line.hasPrefix(" ")
            guard !heading, TerminalText.width(line) > room, line.count > Self.helpTextColumn else {
                out.append((heading, line))
                continue
            }
            let indent = String(repeating: " ", count: Self.helpTextColumn)
            let parts = TerminalText.wrap(String(line.dropFirst(Self.helpTextColumn)), width: room - Self.helpTextColumn)
            for (i, part) in parts.enumerated() {
                out.append((false, (i == 0 ? String(line.prefix(Self.helpTextColumn)) : indent) + part))
            }
        }
        return out
    }

    /// Visible lines of the help: at most `rows - 6` (the box with its frame stays clear of the top and bottom bars).
    private func helpHeight(_ lines: [(heading: Bool, text: String)], rows: Int) -> Int {
        max(1, min(lines.count, rows - 6))
    }

    // MARK: - Detail view

    /// One line of the detail view: its colour codes, plain text and – on the lines of an acceptance criterion –
    /// that criterion's position.
    private struct DetailLine {
        var style: String
        var text: String
        var criterion: Int? = nil
    }

    /// The fixed key lines under the scrollable part of the detail view.
    private static let detailKeys = [
        "e Bearbeiten · g Bild anhängen · t Doku · f Fertig · x Löschen",
        "c Kriterium · Leer Abhaken · - Kriterium entfernen"
    ]

    private func openDetail() {
        detailScroll = 0
        detailCriterionIdx = 0
        confirmRemoveCriterion = false
        overlay = .itemDetail
    }

    /// The lines (positions in `detailLayout`) of criterion `idx`.
    private func criterionLines(_ lines: [DetailLine], _ idx: Int) -> Range<Int>? {
        guard let first = lines.firstIndex(where: { $0.criterion == idx }) else { return nil }
        let end = lines[first...].firstIndex { $0.criterion != idx } ?? lines.count
        return first..<end
    }

    /// ↑/↓ in the detail view: the mark „›“ moves through the criteria; before the marked criterion has come into
    /// view, at the first/last criterion and without criteria the view scrolls instead.
    private func moveInDetail(_ item: WorkItem, by delta: Int) {
        let (cols, rows) = termSize()
        let layout = detailLayout(item, cols: cols, rows: rows)
        let maxScroll = max(0, layout.lines.count - layout.viewH)
        func scroll() { detailScroll = min(maxScroll, max(0, detailScroll + delta)) }
        guard let marked = criterionLines(layout.lines, detailCriterionIdx) else { scroll(); return }
        let visible = detailScroll..<(detailScroll + layout.viewH)
        let outOfView = delta > 0 ? marked.lowerBound >= visible.upperBound : marked.upperBound <= visible.lowerBound
        let next = detailCriterionIdx + delta
        guard !outOfView, next >= 0, next < item.criteria.count, let lines = criterionLines(layout.lines, next) else {
            scroll(); return
        }
        detailCriterionIdx = next
        // the whole criterion in view, moving as little as possible
        if lines.lowerBound < detailScroll { detailScroll = lines.lowerBound }
        if lines.upperBound > detailScroll + layout.viewH { detailScroll = min(lines.lowerBound, lines.upperBound - layout.viewH) }
        detailScroll = min(maxScroll, max(0, detailScroll))
    }

    /// The criterion carrying the mark – only while at least one of its lines is in view (a hidden one is never
    /// ticked or removed by accident). Otherwise a hint says what to do.
    private func markedCriterion(of item: WorkItem) -> Criterion? {
        guard !item.criteria.isEmpty else { say(.hint, "Noch keine Abnahmekriterien – [c] legt eins an."); return nil }
        let (cols, rows) = termSize()
        let layout = detailLayout(item, cols: cols, rows: rows)
        guard detailCriterionIdx < item.criteria.count,
              let lines = criterionLines(layout.lines, detailCriterionIdx),
              lines.overlaps(detailScroll..<(detailScroll + layout.viewH)) else {
            say(.hint, "Erst mit ↑/↓ zu den Abnahmekriterien blättern.")
            return nil
        }
        return item.criteria[detailCriterionIdx]
    }

    /// Space in the detail view: ticks the criterion or takes the tick away, saved at once (found by its id, so a
    /// change made elsewhere in the meantime doesn't hit another one).
    private func toggleCriterion(_ c: Criterion, of item: WorkItem) {
        var now: Bool?
        guard poolWrite([item], { it in
            try ctx.pool.update(id: it.id, project: it.project) { w in
                guard let i = w.criteria.firstIndex(where: { $0.id == c.id }) else { return }
                w.criteria[i].checked.toggle()
                now = w.criteria[i].checked
            }
        }) else { return }
        if let p = selectedProject { changed(p) }
        reloadItems()
        if let now { say(.ok, "Kriterium \(detailCriterionIdx + 1): \(now ? "erfüllt" : "offen").") }
        else { say(.error, "Dieses Kriterium gibt es nicht mehr.") }
    }

    /// `-` and `j` in the detail view: removes the marked criterion.
    private func removeMarkedCriterion(of item: WorkItem) {
        guard detailCriterionIdx < item.criteria.count else { return }
        let c = item.criteria[detailCriterionIdx]
        var removed = false
        guard poolWrite([item], { it in
            try ctx.pool.update(id: it.id, project: it.project) { w in
                let before = w.criteria.count
                w.criteria.removeAll { $0.id == c.id }
                removed = w.criteria.count < before
            }
        }) else { return }
        if let p = selectedProject { changed(p) }
        reloadItems()
        if removed { say(.ok, "Kriterium \(detailCriterionIdx + 1) entfernt.") }
        else { say(.error, "Dieses Kriterium gibt es nicht mehr.") }
        detailCriterionIdx = max(0, min(detailCriterionIdx, (selectedItem?.criteria.count ?? 1) - 1))
    }

    /// Width of the detail view and the help: up to 76 columns.
    private static func wideOverlayWidth(cols: Int) -> Int { min(cols - 4, 76) }

    /// The lines of the detail view for this window and how many of them show at once (the frame, the two key lines
    /// and the bottom line take four rows more; the whole box is at most `rows - 4` high).
    private func detailLayout(_ it: WorkItem, cols: Int, rows: Int) -> (lines: [DetailLine], viewH: Int) {
        let textWidth = Self.wideOverlayWidth(cols: cols) - 4  // frame and one space on each side
        let lines = detailLines(it, width: textWidth)
        return (lines, max(1, min(lines.count, rows - 8)))
    }

    /// Everything about an item, wrapped to `width`: title, review state, description, acceptance criteria,
    /// attachments and notes (newest first).
    private func detailLines(_ it: WorkItem, width: Int) -> [DetailLine] {
        var out: [DetailLine] = []
        /// `text` wrapped; the first line starts with `lead`, the following ones are indented as far.
        func add(_ text: String, _ style: String, lead: String = "") {
            let indent = TerminalText.width(lead)
            let body = TerminalText.wrap(TerminalText.block(text), width: width - indent)
            for (i, line) in (body.isEmpty ? [""] : body).enumerated() {
                out.append(DetailLine(style: style, text: (i == 0 ? lead : String(repeating: " ", count: indent)) + line))
            }
        }
        func blank() { out.append(DetailLine(style: "", text: "")) }

        add(it.title, "\(pal.text)\(pal.bold)")
        switch it.reviewBadge {
        case .passed(let r, let s, let m): add("Geprüft (\(ItemNote.withModel(r, m))): \(s)", pal.ok, lead: "✓ ")
        case .rejected(let r, let s, let m): add("Zurückgegeben (\(ItemNote.withModel(r, m))): \(s)", pal.err, lead: "✗ ")
        case .unreviewed: add("Fertig gebaut – wartet auf Zweit-KI-Prüfung", pal.warn, lead: "? ")
        case .none: break
        }
        // the documentation in the project, as in `rb show` (RF-95)
        if let state = docState(it),
           let line = state.line(tag: it.tag, documentable: DocOverview.isDocumentable(it), projectHere: docIndex != nil) {
            if case .written = state { add(line, pal.muted) } else { add(line, pal.warn) }
        }
        if let me = workingMe(it), let line = it.workingLine(me: me) { add(line, pal.warn) }
        let dienst = DienstState.of(it)
        if let summary = dienst.summary { add(summary, dienstColor(dienst)) }
        blank()
        let details = it.details.trimmingCharacters(in: .whitespacesAndNewlines)
        if details.isEmpty { add("Keine Beschreibung.", pal.muted) } else { add(details, pal.text) }
        if !it.criteria.isEmpty {
            blank()
            let done = it.criteria.filter(\.checked).count
            add("Abnahmekriterien (\(done) von \(it.criteria.count) erfüllt)", "\(pal.acc)\(pal.bold)")
            for (i, c) in it.criteria.enumerated() {
                let from = out.count
                add(c.text, c.checked ? pal.ok : pal.text, lead: c.checked ? "✓ " : "○ ")
                for l in from..<out.count { out[l].criterion = i }
            }
        }
        if !it.attachments.isEmpty {
            blank()
            add("Anhänge: \(it.attachments.joined(separator: ", "))", pal.cyan)
        }
        // the verdict shown at the top isn't repeated here
        let shownVerdict = it.reviewBadgeNoteID
        let notes = it.notes.enumerated()
            .filter { $0.element.id != shownVerdict && !$0.element.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.element.date != $1.element.date ? $0.element.date > $1.element.date : $0.offset > $1.offset }
            .map(\.element)
        if !notes.isEmpty {
            blank()
            add("Verlauf & Notizen", "\(pal.acc)\(pal.bold)")
            for n in notes {
                let day = Calendar.current.dateComponents([.day, .month], from: n.date)
                let date = String(format: "%02d.%02d.", day.day ?? 0, day.month ?? 0)
                let who = n.byline.isEmpty ? date : "\(date) \(n.byline)"
                // the first line carries date and who (author and machine), the rest is indented
                let wrapped = TerminalText.wrap(TerminalText.block("\(who): \(n.displayText)"), width: width - 2)
                for (i, line) in wrapped.enumerated() {
                    out.append(DetailLine(style: i == 0 ? pal.muted : pal.text, text: (i == 0 ? "" : "  ") + line))
                }
            }
        }
        return out
    }

    /// The picker's title says what the AI starts for: the release, the focused item (its title cut with „…“ so the
    /// frame keeps at least one „─“ of `width`) or the project alone – the same choice `launchPickedAI` makes.
    private func aiPickerTitle(width: Int) -> String {
        let name = TerminalText.line(selectedProject?.name ?? "")
        if aiPickerForRelease { return " Neue Fassung veröffentlichen · \(name) " }
        guard let it = focusedItem else { return " KI starten · \(name) (ohne Vorhaben) " }
        let head = " KI starten · \(name) · \(it.tag) "
        let title = TerminalText.line(it.title)
        let room = width - 2 - TerminalText.width(head)  // a space and one „─“ after the title
        guard TerminalText.width(title) > room else { return head + title + " " }
        return head + (room > 1 ? TerminalText.prefix(title, width: room - 1) + "…" : "") + " "
    }

    /// One row of the AI picker in exactly `width` columns: number, AI, program, its model for building in the selected
    /// project (dimmed „Standard der KI“, red „Modell ungültig“) and, behind the project's build AI, dimmed „Bau-KI“ –
    /// or „nur <Projekt>“ when the project enters its own. A long model name (and if need be the mark) is cut with „…“.
    private func aiPickerRow(_ d: DriveKind, index: Int, width: Int) -> String {
        let lead = " \(index == aiPickerIdx ? "❯" : " ") [\(index + 1)] "
        let labelW = aiPickerDrives.map { TerminalText.width($0.label) }.max() ?? 0
        let slugW = aiPickerDrives.map { TerminalText.width($0.cliSlug) }.max() ?? 0
        let fixed = TerminalText.width(lead) + labelW + 2 + slugW + 2
        let model = pickerModelText(d)
        // the marks line up behind the widest model name (when there is room for it)
        let modelColW = aiPickerDrives.map { TerminalText.width(pickerModelText($0).text) }.max() ?? 0
        var mark = ""
        if d == aiPickerDefault {
            if case .project? = aiPickerProjectDrives?.sources[.bauen], let name = selectedProject?.name {
                mark = "nur \(TerminalText.line(name))"
            } else {
                mark = "Bau-KI"
            }
        }
        let rest = max(0, width - fixed)
        var markW = TerminalText.width(mark)
        let gap = mark.isEmpty ? 0 : 2
        var modelW = modelColW + gap + markW <= rest ? modelColW : TerminalText.width(model.text)
        if modelW + gap + markW > rest {
            // the mark keeps at most half the room, the model takes what is left
            markW = min(markW, max(0, rest / 2 - gap))
            modelW = max(0, rest - gap - markW)
        }
        var line = "\(pal.text)" + padPlain(lead, TerminalText.width(lead)) + padPlain(d.label, labelW) + "  "
            + "\(pal.muted)" + padPlain(d.cliSlug, slugW) + "  "
            + model.color + padPlain(model.text, modelW)
        if !mark.isEmpty, markW > 0 { line += "\(pal.muted)" + String(repeating: " ", count: gap) + padPlain(mark, markW) }
        let used = fixed + modelW + (mark.isEmpty || markW == 0 ? 0 : gap + markW)
        return line + String(repeating: " ", count: max(0, width - used))
    }

    /// The model column of the AI picker for `d`: the name, dimmed „Standard der KI“ or red „Modell ungültig“.
    private func pickerModelText(_ d: DriveKind) -> (text: String, color: String) {
        let resolved = pickerModel(d)
        if case .invalid = resolved.source { return ("Modell ungültig", pal.err) }
        return resolved.model.map { ($0.value, pal.text) } ?? (DriveOverview.standardModel, pal.muted)
    }

    private func renderOverlay(cols: Int, rows: Int) -> String {
        var boxLines: [String] = []
        var w = min(cols - 4, 62)
        let iw = w - 2
        switch overlay {
        case .aiPicker:
            w = Self.wideOverlayWidth(cols: cols)
            let iw = w - 2
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(aiPickerTitle(width: iw), iw, fill: "─"))╮\(pal.reset)")
            let project = TerminalText.line(selectedProject?.name ?? "")
            if aiPickerDefault == nil {
                let text = "Für Bauen ist in \(project) eine KI eingetragen, die hier nicht geht – bitte eine wählen."
                for line in TerminalText.wrap(text, width: iw - 2) {
                    boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.err) \(padPlain(line, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
                }
            }
            for (i, d) in aiPickerDrives.enumerated() {
                let sel = i == aiPickerIdx
                boxLines.append("\(pal.acc)│\(sel ? pal.selBG : pal.barBG)\(aiPickerRow(d, index: i, width: iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            }
            if let input = aiPickerModelInput, aiPickerDrives.indices.contains(aiPickerIdx) {
                let label = "Modell für \(aiPickerDrives[aiPickerIdx].label) in \(project) (leer = Standard der KI):"
                for line in TerminalText.wrap(label, width: iw - 2) {
                    boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.cyan) \(padPlain(line, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
                }
                boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.text)\(fieldView(" › ", input, active: true, width: iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
                // the suggestions (a help, never the only choice) and where the AI shows its names
                let drive = aiPickerDrives[aiPickerIdx]
                let suggestions = pickerSuggestions(drive)
                var notes: [String] = []
                if !suggestions.isEmpty { notes.append("Vorschläge (↑/↓): " + suggestions.joined(separator: " · ")) }
                if let hint = ModelSuggestions.hint(for: drive.cliSlug) { notes.append(hint) }
                for note in notes {
                    boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.muted) \(padPlain(TerminalText.fit(TerminalText.line(note), width: iw - 2), iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
                }
                let footer = suggestions.isEmpty ? "─ [Enter] Starten · [Esc] Zurück " : "─ [Enter] Starten · [↑/↓] Vorschläge · [Esc] Zurück "
                boxLines.append("\(pal.acc)╰\(padPlain(footer, iw, fill: "─"))╯\(pal.reset)")
            } else {
                let keys = aiPickerDrives.count == 1 ? "[Enter]" : "[1-\(aiPickerDrives.count)/Enter]"
                boxLines.append("\(pal.acc)╰\(padPlain("─ \(keys) Start · [m] Modell · [f] Merken · [Esc] Abbruch ", iw, fill: "─"))╯\(pal.reset)")
            }
        case .createType:
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(" Neu anlegen ", iw, fill: "─"))╮\(pal.reset)")
            for (i, k) in CreateKind.allCases.enumerated() {
                let sel = i == createKindIdx
                boxLines.append("\(pal.acc)│\(sel ? pal.selBG : pal.barBG)\(pal.text)\(padPlain(" \(sel ? "❯" : " ") [\(i + 1)] \(k.label)", iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            }
            boxLines.append("\(pal.acc)╰\(padPlain("─ [1-3/Enter] Weiter · [Esc] Abbruch ", iw, fill: "─"))╯\(pal.reset)")
        case .createForm, .editForm:
            let isEdit = overlay == .editForm
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(isEdit ? " Bearbeiten " : " Neu anlegen ", iw, fill: "─"))╮\(pal.reset)")
            boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.cyan)\(fieldView(" Titel: ", formTitle, active: formActiveField == 0, width: iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.text)\(fieldView(" Story: ", formDetails, active: formActiveField == 1, width: iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            if !isEdit && createKindIdx == 2 {
                boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.acc2)\(padPlain(" [\(formSplitFeature ? "x" : " ")] Direkt mit KI splitten (Leertaste)", iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            }
            boxLines.append("\(pal.acc)╰\(padPlain("─ [Tab] Feld · [Enter] Speichern · [Esc] Abbruch ", iw, fill: "─"))╯\(pal.reset)")
        case .itemDetail:
            if let it = selectedItem {
                w = Self.wideOverlayWidth(cols: cols)
                let iw = w - 2
                let layout = detailLayout(it, cols: cols, rows: rows)
                detailScroll = min(max(0, detailScroll), max(0, layout.lines.count - layout.viewH))
                let marks = (detailScroll > 0 ? " ▲" : "") + (detailScroll + layout.viewH < layout.lines.count ? " ▼" : "")
                boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(" \(it.tag) · \(it.stage.label)\(marks) ", iw, fill: "─"))╮\(pal.reset)")
                detailCriterionIdx = min(detailCriterionIdx, max(0, it.criteria.count - 1))
                for i in detailScroll..<(detailScroll + layout.viewH) {
                    let line = i < layout.lines.count ? layout.lines[i] : DetailLine(style: "", text: "")
                    let marked = line.criterion != nil && line.criterion == detailCriterionIdx
                    let lead = marked && (i == 0 || layout.lines[i - 1].criterion != line.criterion) ? "›" : " "
                    boxLines.append("\(pal.acc)│\(marked ? pal.selBG : pal.barBG)\(line.style)\(lead)\(padPlain(line.text, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
                }
                for keys in Self.detailKeys {
                    boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.muted) \(padPlain(keys, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
                }
                if confirmRemoveCriterion {
                    boxLines.append("\(pal.err)\(pal.bold)╰\(padPlain("─ Kriterium entfernen? [j] Ja · [Enter/Esc] Nein ", iw, fill: "─"))╯\(pal.reset)")
                } else {
                    boxLines.append("\(pal.acc)╰\(padPlain("─ [↑↓] Blättern · [Esc] Zurück ", iw, fill: "─"))╯\(pal.reset)")
                }
            }
        case .addCriterion:
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(" Abnahmekriterium hinzufügen ", iw, fill: "─"))╮\(pal.reset)")
            boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.text)\(fieldView(" ", criterionInput, active: true, width: iw))\(pal.reset)\(pal.acc)│\(pal.reset)")
            boxLines.append("\(pal.acc)╰\(padPlain("─ [Enter] Speichern · [Esc] Abbruch ", iw, fill: "─"))╯\(pal.reset)")
        case .confirmDelete:
            boxLines.append("\(pal.err)\(pal.bold)╭\(padPlain(" Löschen bestätigen ", iw, fill: "─"))╮\(pal.reset)")
            let what: String
            if pendingDelete.count == 1, let it = pendingDelete.first {
                what = " \(it.tag) \(it.title)"
            } else {
                let tags = pendingDelete.prefix(6).map(\.tag).joined(separator: ", ")
                what = " \(pendingDelete.count) Vorhaben: \(tags)\(pendingDelete.count > 6 ? " …" : "")"
            }
            for line in [what, " wirklich löschen?"] {
                boxLines.append("\(pal.err)│\(pal.barBG)\(pal.text)\(padPlain(line, iw))\(pal.reset)\(pal.err)│\(pal.reset)")
            }
            boxLines.append("\(pal.err)╰\(padPlain("─ [j] Löschen · [Enter/Esc] Abbrechen ", iw, fill: "─"))╯\(pal.reset)")
        case .confirmPark:
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(" Stand sichern ", iw, fill: "─"))╮\(pal.reset)")
            let name = selectedProject?.name ?? ""
            let files = parkDirtyCount == 1 ? "1 geänderte Datei wird" : "\(parkDirtyCount) geänderte Dateien werden"
            let text = "\(TerminalText.line(name)): \(files) als Zwischenstand festgehalten und für die anderen Rechner gesichert."
            for line in TerminalText.wrap(text, width: iw - 2) {
                boxLines.append("\(pal.acc)│\(pal.barBG)\(pal.text) \(padPlain(line, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
            }
            boxLines.append("\(pal.acc)╰\(padPlain("─ [j/Enter] Sichern · [Esc] Abbrechen ", iw, fill: "─"))╯\(pal.reset)")
        case .help:
            w = Self.wideOverlayWidth(cols: cols)
            let iw = w - 2
            let lines = helpView(cols: cols)
            let viewH = helpHeight(lines, rows: rows)
            helpScroll = min(max(0, helpScroll), max(0, lines.count - viewH))
            let marks = (helpScroll > 0 ? " ▲" : "") + (helpScroll + viewH < lines.count ? " ▼" : "")
            boxLines.append("\(pal.acc)\(pal.bold)╭\(padPlain(" Tasten im Cockpit\(marks) ", iw, fill: "─"))╮\(pal.reset)")
            for line in lines[helpScroll..<min(lines.count, helpScroll + viewH)] {
                let style = line.heading ? "\(pal.acc)\(pal.bold)" : pal.text
                boxLines.append("\(pal.acc)│\(pal.barBG)\(style) \(padPlain(line.text, iw - 1))\(pal.reset)\(pal.acc)│\(pal.reset)")
            }
            boxLines.append("\(pal.acc)╰\(padPlain("─ [↑↓] Blättern · [Esc] Schließen ", iw, fill: "─"))╯\(pal.reset)")
        case .none: break
        }
        let sr = max(2, (rows - boxLines.count) / 2)
        let sc = max(2, (cols - w) / 2)
        return boxLines.enumerated().map { "\u{1B}[\(sr + $0.offset);\(sc)H\($0.element)" }.joined()
    }

    // MARK: - Raw TTY & Key Reading

    private enum Key: Equatable {
        case up, down, left, right, enter, tab, escape, backspace, ctrlC, clearLine, char(Character)
        case pageUp, pageDown, home, end
        /// Pasted text (see `TerminalKey.paste`).
        case paste(String)
        /// Not keys: the window was resized / stdin is closed / something finished in the background.
        case resize, eof, wake

        init(_ k: TerminalKey) {
            switch k {
            case .up: self = .up
            case .down: self = .down
            case .left: self = .left
            case .right: self = .right
            case .enter: self = .enter
            case .tab: self = .tab
            case .escape: self = .escape
            case .backspace: self = .backspace
            case .ctrlC: self = .ctrlC
            case .clearLine: self = .clearLine
            case .pageUp: self = .pageUp
            case .pageDown: self = .pageDown
            case .home: self = .home
            case .end: self = .end
            case .char(let c): self = .char(c)
            case .paste(let t): self = .paste(t)
            }
        }
    }

    private func enterTUI() {
        guard !inRawMode else { return }
        terminal.enterRaw()
        inRawMode = true
    }

    private func leaveTUI() {
        guard inRawMode else { return }
        terminal.leaveRaw()
        inRawMode = false
    }

    /// Waits for a key or a resize. nil: nothing usable (ignored sequence, interrupted wait).
    /// `pasteFallback`: a text field is active. For terminals without bracketed paste, an Enter that is directly
    /// followed by more waiting bytes is the line break of a paste – it and everything waiting become one `.paste`,
    /// so a pasted line break can't save the form and send the rest through the key commands.
    private func readKey(pasteFallback: Bool) -> Key? {
        guard let input = terminal.read(timeoutMs: nil) else { return nil }
        let b: UInt8
        switch input {
        case .eof: return .eof
        case .resize: return .resize
        case .wake: return .wake
        case .byte(let byte): b = byte
        }
        let key = TerminalKey.decode(first: b, next: { self.readByte(timeoutMs: Self.sequenceWaitMs) },
                                     nextBlocking: { self.readByte(timeoutMs: 1000) })
        if pasteFallback, key == .enter, let rest = readPending(), !rest.isEmpty {
            return .paste(TerminalKey.pasteText([b] + rest))
        }
        return key.map(Key.init)
    }

    /// How long the rest of an escape sequence (arrow key …) may take before the ESC counts as the Escape key.
    /// Generous, so that over a slow connection an arrow key can't arrive as Escape plus stray letters.
    private static let sequenceWaitMs: Int32 = 100

    /// The bytes already waiting on stdin (without waiting for more), at most `TerminalKey.maxPasteBytes`.
    private func readPending() -> [UInt8]? {
        var bytes: [UInt8] = []
        while bytes.count < TerminalKey.maxPasteBytes, let b = readByte(timeoutMs: 0) { bytes.append(b) }
        return bytes
    }

    /// The next byte of stdin if it arrives within `timeoutMs` (the rest of an escape sequence or UTF-8 character).
    private func readByte(timeoutMs: Int32) -> UInt8? {
        if case .byte(let b)? = terminal.read(timeoutMs: timeoutMs) { return b }
        return nil
    }

    /// The window size; 80 × 24 only when the terminal doesn't tell (a small window stays small: see `tooSmall`).
    private func termSize() -> (Int, Int) {
        let size = terminal.size()
        return (size.cols, size.rows)
    }

    /// Plain text in exactly `width` columns (`TerminalText.fit`): control characters become spaces
    /// (`TerminalText.line`); cut text ends with „…“, except in a frame line (`fill` other than a space).
    private func padPlain(_ s: String, _ width: Int, fill: Character = " ") -> String {
        TerminalText.fit(TerminalText.line(s), width: width, fill: fill, ellipsis: fill == " ")
    }

    /// An input field in exactly `width` columns: `label`, the text (line breaks as „ ⏎ “, control characters as
    /// spaces) and, while it is active, the cursor „_“. An active field that is too long hides its start („…“), so
    /// the place being typed at always shows; an inactive one shows its start (ending with „…“ when cut).
    private func fieldView(_ label: String, _ text: String, active: Bool, width: Int) -> String {
        let shown = TerminalText.line(text.replacingOccurrences(of: "\n", with: " ⏎ ")) + (active ? "_" : "")
        let room = width - TerminalText.width(label) - 1  // columns after „…“
        guard active, TerminalText.width(label + shown) > width, room > 0 else {
            return TerminalText.fit(label + shown, width: width)
        }
        return TerminalText.fit(label + "…" + TerminalText.suffix(shown, width: room), width: width)
    }

    /// The selected row carries „›“ in its first column (also without colour, where the background can't show it).
    private func selectionMark(_ row: String, _ selected: Bool) -> String {
        selected ? "›" + row.dropFirst() : row
    }

    /// The first row of a pane, cut to `width` (a long project name must not run over the frame).
    private func paneHeader(_ text: String, active: Bool, width: Int) -> String {
        "\(pal.bg)\(active ? "\(pal.acc)\(pal.bold)" : pal.muted)\(padPlain(text, width))\(pal.reset)"
    }

    /// Lines of an empty state for a pane `width` wide: a line that doesn't fit is wrapped (indented by two).
    private func emptyLines(_ lines: [String], width: Int) -> [String] {
        lines.flatMap { line -> [String] in
            guard TerminalText.width(line) > width else { return [line] }
            return TerminalText.wrap(line.trimmingCharacters(in: .whitespaces), width: width - 2).map { "  " + $0 }
        }
    }

    /// „Keine Treffer für „…“. [Esc] hebt den Filter auf.“, wrapped at word boundaries to the pane width.
    private func noMatchLines(width: Int) -> [String] {
        let words = "Keine Treffer für „\(TerminalText.line(filterText))“. [Esc] hebt den Filter auf.".split(separator: " ")
        var lines: [String] = []
        var line = ""
        for w in words {
            if !line.isEmpty, TerminalText.width(line) + 1 + TerminalText.width(String(w)) > width - 2 { lines.append(line); line = "" }
            line += line.isEmpty ? String(w) : " \(w)"
        }
        if !line.isEmpty { lines.append(line) }
        return lines.map { "\(pal.bg)\(pal.muted)\(padPlain("  \($0)", width))\(pal.reset)" }
    }
}

/// Fetches and carries shared backlogs on its own thread (RF-25), so the cockpit's keys stay usable meanwhile – one
/// run after the other, in the order asked. A finished run waits in `finished` until the key loop takes it (`take`);
/// the cockpit's wake pipe tells the loop to look. Never prints anything.
private final class BacklogCarrier: @unchecked Sendable {
    struct Run: Sendable {
        var results: [(project: String, result: BacklogSyncResult)]
    }

    private let pool: TaskPool
    private let projectsDir: String
    private let queue = DispatchQueue(label: "relaybox.cockpit.backlog")
    private let lock = NSLock()
    private var finished: [Run] = []
    /// Projects with a run asked for that hasn't begun yet, and whether it is to fetch (true) or only to carry what
    /// waits (false). Asking again adds no run – that run carries all that waits by then, so many changes without
    /// network don't pile up runs of 20 seconds each; asking to fetch makes it fetch.
    private var waiting: [String: Bool] = [:]
    /// Runs asked for that haven't ended yet.
    private var unfinished = 0

    /// A run is waiting or under way.
    var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return unfinished > 0
    }

    /// Wakes the cockpit's key loop once a run finished (`TerminalDriver.wake`).
    private let wake: @Sendable () -> Void

    init(pool: TaskPool, projectsDir: String, wake: @escaping @Sendable () -> Void) {
        self.pool = pool
        self.projectsDir = projectsDir
        self.wake = wake
    }

    /// Fetches (`afterChange` false: start, `r`) or carries what waits (`afterChange` true: after writing) the shared
    /// backlogs of `projects` in the background. What keeps one from being fetched here (not fetched yet, a copy of
    /// another repository …) is said without asking the server.
    func run(_ projects: [ProjectEntry], afterChange: Bool) {
        lock.lock()
        var fresh: [ProjectEntry] = []
        for project in projects {
            if let fetches = waiting[project.name] {
                waiting[project.name] = fetches || !afterChange
            } else {
                waiting[project.name] = !afterChange
                fresh.append(project)
            }
        }
        if !fresh.isEmpty { unfinished += 1 }
        lock.unlock()
        guard !fresh.isEmpty else { return }
        queue.async { [self, fresh] in
            defer {
                lock.lock()
                unfinished -= 1
                lock.unlock()
            }
            lock.lock()
            var fetches: [String: Bool] = [:]
            for project in fresh { fetches[project.name] = waiting.removeValue(forKey: project.name) ?? !afterChange }
            lock.unlock()
            var results: [(project: String, result: BacklogSyncResult)] = []
            for project in fresh {
                let status = SharedBacklog.status(project: project.name, pool: pool)
                guard status.isShared else { continue }
                if fetches[project.name] != true, status.issue != nil || status.pending == 0 { continue }
                let result: BacklogSyncResult
                if status.issue != nil, status.issue != .newerFormat, let said = SharedBacklog.issueResult(status, project: project.name) {
                    result = said
                } else {
                    let folder = project.localPath(projectsDir: projectsDir)
                    result = SharedBacklog.sync(project: project.name,
                                                in: SharedBacklog.copyDir(project: project.name, stateDir: pool.stateDir),
                                                branch: status.branch, pool: pool,
                                                projectFolder: !project.hasUnsafePath && GitSync.isGitProject(at: folder)
                                                    ? URL(fileURLWithPath: folder) : nil)
                    pool.syncBacklogFile(project: project, projectsDir: projectsDir)
                }
                results.append((project.name, result))
            }
            guard !results.isEmpty else { return }
            lock.lock()
            finished.append(Run(results: results))
            lock.unlock()
            wake()
        }
    }

    /// The runs finished since the last call (oldest first).
    func take() -> [Run] {
        lock.lock()
        defer { lock.unlock() }
        let runs = finished
        finished = []
        return runs
    }
}
