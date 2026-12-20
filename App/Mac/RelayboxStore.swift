import AppKit
import Foundation
import Observation
import RelayboxCore
import SwiftUI

/// The outcome of an action started in the settings: shown right under its button until the next action runs.
struct ActionResult: Equatable {
    var ok: Bool
    var text: String

    static func failed(_ error: Error) -> ActionResult {
        ActionResult(ok: false, text: "Das hat nicht geklappt: \(error.localizedDescription)")
    }
}

/// What the inspector shows about an item's documentation (`RelayboxStore.docLook`, RF-96).
struct DocLook: Equatable, Sendable {
    /// The item's feature: tag, title and its documentation file in the project folder (nil: none).
    struct FeatureLook: Equatable, Sendable {
        var tag: String
        var title: String
        var file: URL?
    }

    var state: DocItemState
    /// The documentation file in the project folder (written or outdated), nil otherwise.
    var file: URL?
    /// The item is done or reviewed (`DocOverview.isDocumentable`).
    var documentable: Bool
    var feature: FeatureLook?
    /// Why the project's documentation settings can't be read (nil: fine).
    var problem: String?
    /// The documentation folder of the project (for the tooltips).
    var folder: String
}

@Observable
@MainActor
final class RelayboxStore {
    static let appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? RelayboxVersion.current

    var config: RelayboxConfig?
    var projects: [ProjectEntry] = []
    var organization: Organization = Organization()
    var selectedProjectName: String? {
        didSet {
            // the details belong to what is selected: an item of another project (or of the „Eingang“) closes them
            guard selectedProjectName != oldValue, let id = inspectedItemID else { return }
            let shown = isInboxSelected ? inboxItems : selectedProject.map { items(of: $0.name) } ?? []
            if !shown.contains(where: { $0.id == id }) { inspectedItemID = nil }
        }
    }
    var inspectedItemID: String?
    var itemsByProject: [String: [WorkItem]] = [:]
    var inboxItems: [WorkItem] = []
    var gitStatuses: [String: GitSync.ProjectGitStatus] = [:]
    /// Archived projects whose folder still lies on this Mac (archived on another machine, or the trash failed).
    var archiveLeftoverCount = 0
    var busyMessage: String?
    /// „Hole Stand …“ / „Sichere Stand …“ runs and can be stopped: „Abbrechen“ stands next to it.
    var canCancelBusy = false
    /// Set by „Abbrechen“; the loop over the projects (in the background) looks at it before every project.
    private let cancelSwitch = CancelSwitch()
    var toastMessage: String?
    /// The button next to the toast (nil: none). Reset with every other toast and when the toast goes away.
    var toastAction: ToastAction?
    /// The items deleted last (everything „Löschen widerrufen“ brings back); empty: nothing to bring back.
    var lastDiscarded: [WorkItem] = []

    enum ToastAction: Equatable {
        /// „Widerrufen“: brings back `lastDiscarded`.
        case undoDiscard
        /// „Wiederherstellen …“: the shared backlog of the project is gone from the server (RF-26).
        case restoreBacklog(String)
        /// „Im Terminal anmelden“: the git server of the project's shared backlog wants a login.
        case loginBacklog(String)
        /// „Neu verbinden …“: the copy of the project's shared backlog belongs to another repository.
        case reconnectBacklog(String)
        /// „Im Finder zeigen“: a folder (the own items left in the pool after „Nur verbinden“).
        case showFolder(URL)
    }

    // MARK: Shared backlog (RF-26) – state

    /// Where the backlog of each shared project lies and what waits in it (local git, no network) – only shared ones.
    var backlogStatuses: [String: BacklogStatus] = [:]
    /// Private projects whose repository offers a shared backlog (`SharedBacklog.isOffered`, no network).
    var offeredBacklogs: Set<String> = []
    /// Projects whose address is on github.com (only those can be archived).
    var gitHubProjects: Set<String> = []
    /// The sheet about the shared backlog that is open (nil: none).
    var backlogSheet: BacklogSheet?
    /// Counts the changes per shared project: a carry 2 s after the last one runs only if no newer one came.
    var backlogChangeGeneration: [String: Int] = [:]
    /// Shared projects being carried in the background right now (another change waits for the next round).
    var backlogCarrying: Set<String> = []

    enum BacklogSheet: Identifiable, Equatable {
        /// „Gemeinsam führen“ – no branch on the server yet.
        case adopt(AdoptPlan)
        /// The branch is there and something of one's own lies in the pool: „Dazulegen“ / „Nur verbinden“.
        case addOwn(AdoptPlan)
        /// „Privat führen“ – `items` in the copy, `pending` changes not carried yet (then the button is greyed out).
        case leave(project: String, items: Int, pending: Int)
        /// „Neu verbinden“ – the copy belongs to another repository.
        case reconnect(project: String)

        var id: String {
            switch self {
            case .adopt(let plan): "adopt-\(plan.project)"
            case .addOwn(let plan): "add-\(plan.project)"
            case .leave(let project, _, _): "leave-\(project)"
            case .reconnect(let project): "reconnect-\(project)"
            }
        }
    }
    // MARK: Relaybox-Dienst (RF-64) – state

    /// The dienste with a sign of life in the pool (`dienst/<Name>/status.json`), read with the pool. Empty: no dienst
    /// in the pool – nothing about the dienst shows.
    var dienstStatuses: [DienstStatus] = []
    /// `dienst.json` of every project (missing: nothing allowed), read with the statuses.
    var dienstPermissions: [String: DienstPermission] = [:]
    /// The question about the dienst that waits for an answer (allow, deliver, stop); nil: none.
    var dienstQuestion: DienstQuestion?
    /// Counts the reads of the dienst files: only the newest one is applied.
    @ObservationIgnored var dienstGeneration = 0

    var availableUpdate: GitHubUpdater.ReleaseInfo?
    /// What the last update search gave (nil: none yet) – the settings show it under „Nach neuer Fassung suchen“.
    var updateCheck: GitHubUpdater.CheckResult?
    /// An update search is running.
    var isCheckingUpdate = false
    /// Key of „Beim Start nach einer neuen Fassung suchen“ (`UserDefaults`, missing: on).
    static let checkUpdatesOnStartKey = "checkUpdatesOnStart"

    /// A program that can run `rb` for the app („Sitzungen öffnen in“): Terminal or another terminal program.
    struct TerminalChoice: Identifiable, Hashable {
        let name: String
        let bundleID: String
        let url: URL
        var id: String { bundleID }
    }
    /// Key of „Sitzungen öffnen in“ (`UserDefaults`: the bundle ID; missing: Terminal).
    static let terminalAppKey = "terminalApp"
    nonisolated static let appleTerminalID = "com.apple.Terminal"
    /// Terminal first, then every other installed program that runs `.command` files (read once at the start).
    var terminalChoices: [TerminalChoice] = []

    /// Whether the app asks GitHub at its start: switched on in the settings, never in a test run (`RELAYBOX_POOL`
    /// set) and never in a Debug build.
    nonisolated static func asksForUpdatesAtStart(setting: Bool?, environment: [String: String]) -> Bool {
        #if DEBUG
        return false
        #else
        return (setting ?? true) && environment["RELAYBOX_POOL"] == nil
        #endif
    }
    /// Sync folders found on this Mac (kDrive, OneDrive, iCloud Drive …) – looked for once at the start, in the
    /// background (at most 2 seconds); offered as starting points for the pool on the welcome screen and in the
    /// settings as soon as they are there.
    private(set) var detectedSyncFolders: [PoolMigration.DetectedFolder] = []
    /// Where the pool lies (sync service, kind of drive) – found with every read of the pool (`PoolFile.location`).
    private(set) var poolLocation = PoolLocation()

    /// „OneDrive“, or „OneDrive (OneDrive-Firma)“ when more than one OneDrive folder was found.
    func label(for folder: PoolMigration.DetectedFolder) -> String {
        PoolMigration.displayName(of: folder, among: detectedSyncFolders)
    }
    /// The configured pool is in the older roam/Signalbox layout: its Vorhaben aren't visible until imported.
    var isLegacyPool = false
    /// The configured pool moved away on some machine (`UMGEZOGEN.json`): it is only read, nothing is written there.
    var movedMarker: PoolMigration.MovedMarker?
    /// Why the pool's project list can't be read right now (nil: readable). Shown once as a toast when it appears –
    /// unless it lies only online or didn't answer: the notice at the top says that.
    var projectsProblem: String?
    /// What the sync service keeps only online in the pool (as of the last read): the yellow notice at the top.
    private(set) var poolAvailability = TaskPool.PoolAvailability()
    /// The pool folder is set to stay on this Mac already (`PoolFile.keptLocal`; nil: unknown).
    private(set) var poolKeptLocal: Bool?
    /// The last read ran into a time limit: „Der Pool antwortet nicht“ at the top until the next „Neu einlesen“.
    private(set) var poolNotAnswering = false
    /// The pool notice VoiceOver was told about last (each one once, when it appears).
    private var announcedPoolNotice: String?
    /// Item files in the pool that can't be read right now (all projects and the inbox). Told once per change.
    var unreadableItemCount = 0
    /// Board layout set by a Debug start value (`DebugStart`): used instead of the saved one and never saved.
    /// Always nil in a Release build.
    var debugLayout: String?
    /// Settings tab (`ki`/`pool`) a Debug start value opens at start (`DebugStart`). Always nil in a Release build.
    var debugSettingsTab: String?
    /// Settings button a Debug start value clicks once the settings appear (`DebugStart`). Always nil in a Release build.
    var debugSettingsClick: String?
    /// A Debug start value opens „Neue Idee“ in the „Eingang“ (`DebugStart`). Always false in Release.
    var debugOpenNewIdea = false
    /// A Debug start value opens „Neues Feature“ on the first board shown (`DebugStart`). Always false in Release.
    var debugOpenNewFeature = false
    /// A Debug start value opens „Bild erzeugen“ on the first board shown (`DebugStart`). Always false in Release.
    var debugOpenAssetSheet = false
    /// A Debug start value opens „Neue Kategorie“ (`DebugStart`). Always false in Release.
    var debugOpenNewCategory = false
    /// Project whose „Aus Relaybox entfernen …“ question a Debug start value opens (`DebugStart`). Nil in Release.
    var debugRemoveProject: String?
    /// Project whose sheet „KI und Modelle für dieses Projekt …“ a Debug start value opens (`DebugStart`). Nil in Release.
    var debugProjectDrives: String?
    /// `RELAYBOX_DEBUG_BLATT=doku:<Projekt>`: the sheet „Doku …“ of this project opens once.
    var debugDocSheet: String?
    /// Items (`V-1`, `B-2`) a Debug start value marks on the first board shown (`DebugStart`). Always nil in Release.
    var debugMarks: [String]?
    /// Filter text a Debug start value puts into the first board shown (`DebugStart`). Always nil in Release.
    var debugFilter: String?
    /// Archive entry (name or owner/repo) whose „… wieder aktivieren?“ question a Debug start value opens once the
    /// archive is loaded (`DebugStart`). Always nil in Release.
    var debugReactivate: String?
    /// Why the last change of the AI roles wasn't saved (shown in the settings next to them); nil after a save.
    var settingsError: String?

    /// „Neue Idee“ (⌘N) / „Neuer Bug“ (⇧⌘N) from the menu: the board or the „Eingang“ on screen opens its sheet
    /// and sets this back to nil. A new id per request, so the same kind twice in a row is seen twice.
    var createRequest: CreateRequest?
    /// Counts „Filtern …“ (⌘F) from the menu: the board on screen puts the insertion point into its filter field.
    var focusFilterTick = 0

    struct CreateRequest: Equatable {
        enum Kind: Equatable { case idea, bug }
        let kind: Kind
        let id = UUID()
    }

    /// „Neue Idee“ can be created where the user looks: a pool, and a project's board or the „Eingang“ on screen
    /// (not the archive, not without a project).
    var canCreate: Bool {
        config != nil && !isArchiveSelected && (isInboxSelected || selectedProject != nil)
    }

    /// „Neuer Bug“ needs a project: the „Eingang“ only takes ideas.
    var canCreateBug: Bool { canCreate && !isInboxSelected }

    /// A project's board is on screen (filter and layout commands act on it).
    var showsBoard: Bool { config != nil && selectedProject != nil }

    /// „Als Spalten“ / „Als Liste“ from the menu: saved like the picker on the board does (a Debug start layout is
    /// replaced instead, never saved).
    func setBoardLayout(_ layout: String) {
        if debugLayout != nil {
            debugLayout = layout
        } else {
            UserDefaults.standard.set(layout, forKey: "boardLayout")
        }
    }

    var pool: TaskPool? {
        config.map { TaskPool(config: $0) }
    }

    /// Sidebar selection value of the „Eingang“ (ideas without a project, e.g. from `rb neu` outside a project).
    static let inboxSelection = "\u{1}eingang"

    var isInboxSelected: Bool { selectedProjectName == Self.inboxSelection }

    /// Sidebar selection value of the „Archiv“ (archived GitHub repositories, like `rb archiv`).
    static let archiveSelection = "\u{1}archiv"

    var isArchiveSelected: Bool { selectedProjectName == Self.archiveSelection }

    var selectedProject: ProjectEntry? {
        guard let name = selectedProjectName else { return projects.first }
        if name == Self.inboxSelection || name == Self.archiveSelection { return nil }
        return projects.first { $0.name == name } ?? projects.first
    }

    var inspectedItem: WorkItem? {
        guard let id = inspectedItemID else { return nil }
        if let hit = inboxItems.first(where: { $0.id == id }) { return hit }
        for list in itemsByProject.values {
            if let hit = list.first(where: { $0.id == id }) { return hit }
        }
        return nil
    }

    init() {
        #if DEBUG
        // no access to the pool may hold up the window: in the Debug build every one on the main thread stops here
        PoolFile.onMainThread = { name in
            assertionFailure("Zugriff auf den Pool auf dem Haupt-Thread („\(name)“) – bitte im Hintergrund (inBackground).")
        }
        let firstLoad = reload()
        #else
        reload()
        #endif
        Task {
            detectedSyncFolders = await Task.detached { PoolMigration.detectSyncFolders() }.value
        }
        Task {
            terminalChoices = await Task.detached { Self.findTerminalChoices() }.value
            #if DEBUG
            if DebugStart.logsTerminalCommands { DebugStart.logTerminalProgram(terminalChoices.map(\.name).joined(separator: ", "), choices: true) }
            #endif
            // the program chosen earlier is gone: back to Terminal
            if let chosen = UserDefaults.standard.string(forKey: Self.terminalAppKey),
               !terminalChoices.contains(where: { $0.bundleID == chosen }) {
                UserDefaults.standard.removeObject(forKey: Self.terminalAppKey)
            }
        }
        if Self.asksForUpdatesAtStart(setting: UserDefaults.standard.object(forKey: Self.checkUpdatesOnStartKey) as? Bool,
                                      environment: ProcessInfo.processInfo.environment) {
            Task { await checkForUpdates() }
        }
        // `rb` (in the Terminal, on another machine via the sync folder) changes the pool behind our back:
        // read it again whenever the user comes back to the app.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            // at launch the app becomes active while the first read still runs: that one is fresh enough
            MainActor.assumeIsolated { _ = self?.reload(unlessReading: true) }
        }
        #if DEBUG
        // the start values pick projects and items: only once the first state of the pool is there (`reloadPool`
        // applies them in the same step as that state); without a pool right away
        if firstLoad == nil { applyDebugStartOnce() }
        #endif
    }

    #if DEBUG
    private var debugStartPending = true

    private func applyDebugStartOnce() {
        guard debugStartPending else { return }
        debugStartPending = false
        DebugStart.apply(to: self)
    }
    #endif

    /// Pool, Git status and AI CLIs – all read in the background; nothing here blocks the window. Returns the
    /// pool's read (nil without a pool, or – `unlessReading` – when a read of the same pool is running already).
    @discardableResult
    func reload(unlessReading: Bool = false) -> Task<Void, Never>? {
        if unlessReading, isLoadingPool, pendingPoolPath != nil, RelayboxConfig.load()?.poolPath == pendingPoolPath {
            return nil
        }
        refreshInstalledDrives()
        authorNames = [:]  // the git name may have changed meanwhile
        // the Git status needs the project list: it follows the pool's read
        return reloadPool()
    }

    // MARK: „in Arbeit bei <Name>“ (RF-29)

    /// The name this person writes with in each project (`TaskPool.author(of:)`, the git name) – looked up in the
    /// background the first time an item of the project needs it, then kept until „Neu einlesen“.
    private var authorNames: [String: String] = [:]
    /// Projects whose name is being looked up right now.
    @ObservationIgnored private var authorLookups: Set<String> = []

    /// The own name in `item`'s project when the item's newest build session names a person; nil otherwise – also
    /// while the name is still looked up (the badge then appears a moment later; `rb` in the Terminal still asks).
    private func me(for item: WorkItem) -> String? {
        guard item.workingAuthor != nil, let project = item.project else { return nil }
        if let known = authorNames[project] { return known }
        lookUpAuthor(of: project)
        return nil
    }

    /// Asks git for the own name in `project` – in the background: it reads the project list and starts git.
    private func lookUpAuthor(of project: String) {
        guard let cfg = config, !authorLookups.contains(project) else { return }
        authorLookups.insert(project)
        Task {
            let name = await Task.detached { TaskPool(config: cfg).author(of: project) }.value
            authorLookups.remove(project)
            authorNames[project] = name
        }
    }

    /// „bei Anna“ when someone else last built on `item` (shared backlogs only – only there notes carry a name).
    func workingBadge(_ item: WorkItem) -> String? { me(for: item).flatMap { item.workingBadge(me: $0) } }
    /// „In Arbeit bei Anna seit 15.12.“ – the badge's help.
    func workingHelp(_ item: WorkItem) -> String? { me(for: item).flatMap { item.workingHelp(me: $0) } }
    /// „in Arbeit bei Anna“ – what VoiceOver says.
    func workingAccessibilityLabel(_ item: WorkItem) -> String? { me(for: item).flatMap { item.workingAccessibilityLabel(me: $0) } }
    /// „In Arbeit bei Anna (buero-mac) seit 15.12.“ – the inspector's line.
    func workingLine(_ item: WorkItem) -> String? { me(for: item).flatMap { item.workingLine(me: $0) } }

    /// An AI start that waits for „Trotzdem starten“: someone else last built on the item.
    struct StartConfirmation: Identifiable {
        let id = UUID()
        let project: ProjectEntry
        let args: [String]
        let title: String
        let message: String
    }

    var startConfirmation: StartConfirmation?

    /// Starts an AI on `item` (`args` for `rb`) – first asks when someone else last built on it; confirmed, `rb` gets
    /// `--trotzdem` and doesn't ask again in the Terminal.
    func startAI(project: ProjectEntry, args: [String], item: WorkItem) {
        if let me = me(for: item), let text = item.startAnywayAppText(me: me) {
            startConfirmation = StartConfirmation(project: project, args: args + ["--trotzdem"], title: text.title,
                                                  message: text.message)
        } else {
            runRB(project: project, args: args)
        }
    }

    /// The AI CLIs found on this Mac (`AIRunner.installedDrives()` – a file search; looked up at the start and with
    /// every „Neu einlesen“, not with every redraw). Empty until the first search is done (`drivesChecked`).
    private(set) var installedDrives: [DriveKind] = []
    /// The first search for the AI CLIs is done: only then does an empty `installedDrives` mean „none found“.
    private(set) var drivesChecked = false

    /// The AI every „Mit KI bearbeiten“/„KI starten“ button of `project` starts: the project's build AI when it is
    /// installed, otherwise the first installed one; with none found the one set – `rb` in the Terminal may still find
    /// it (the app sees fewer search paths) and says so if not.
    func preferredDrive(for project: String) -> DriveKind {
        let set = drives(for: project).config.develop
        return installedDrives.contains(set) ? set : (installedDrives.first ?? set)
    }

    /// What `rb` gets to start the build AI of `project` (with `item`): the AI by name – or, when the project enters a
    /// build AI that can't be used, `rb start`, which says so in the Terminal and starts nothing (never another AI
    /// silently).
    func startArgs(for project: String, item: String? = nil) -> [String] {
        let first = drives(for: project).problem(.bauen) == nil ? preferredDrive(for: project).cliSlug : "start"
        return [first] + (item.map { [$0] } ?? [])
    }

    // MARK: - AIs and models per role and project (like `rb antriebe`)

    /// The AIs for all projects, all rules applied – from the settings read last (nothing is read here).
    var globalDrives: EffectiveDrives {
        DriveChoice.effective(cli: organization.cli, project: nil, settings: organization.drives)
    }

    /// The AIs that apply in `project`: the function `TaskPool.drives(project:)` calls, on the settings read last – the
    /// main thread never reads the pool.
    func drives(for project: String) -> EffectiveDrives {
        DriveChoice.effective(cli: organization.cli, project: project, settings: organization.drives)
    }

    /// The projects (in the order of the list) that enter AIs or models of their own.
    var projectsWithOwnDrives: [String] {
        projects.map(\.name).filter { organization.hasOwnDrivesOrModels($0) }
    }

    /// Like `rb antriebe modell <Rolle> <Modell|standard|wie-alle> [--ki <KI>] [-p <Projekt>]`: enters the model of `role`
    /// for the AI `drive` (its short name). nil removes the entry, `""` (only with a project) is the AI's own default.
    /// Returns why it wasn't saved (nil: saved); for all projects the sentence also goes to `settingsError`.
    func setModel(role: DriveRole, drive: String, model: String?, project: String? = nil) async -> String? {
        guard let pool else { return nil }
        let outcome = await inBackground { Result { try pool.setModel(model, role: role, drive: drive, project: project) } }
        reloadItems(of: [], organization: true)
        return settingsOutcome(outcome, inSettings: project == nil)
    }

    /// Like `rb antriebe rechte <Rolle> <Stufe>` for all projects (V-4).
    func setRights(role: DriveRole, level: RightsLevel) {
        guard let pool else { return }
        Task {
            let outcome = await inBackground { Result { try pool.setRights(level, role: role, project: nil) } }
            reloadItems(of: [], organization: true)
            _ = settingsOutcome(outcome, inSettings: true)
        }
    }

    /// Like `rb antriebe setzen doku <KI|bau-ki>` for all projects: nil = the builder documents.
    func setDocumentDrive(_ value: DriveKind?) {
        changeOrganization { $0.cli.document = value }
    }

    /// Like `rb antriebe setzen <Rolle> <KI|wie-alle> -p <Projekt>`: `drive` is the AI's short name (for `doku` also
    /// `bau-ki`), nil removes the project's entry. Setting `bauen` switches a reviewer of the same vendor in the same step
    /// (returned as `switched`). `error`: why nothing was saved.
    func setProjectDrive(role: DriveRole, project: String, drive: String?) async -> (error: String?, switched: DriveKind?) {
        guard let pool else { return (nil, nil) }
        let installed = installedDrives
        let outcome = await inBackground {
            Result { try pool.setProjectDrive(drive, role: role, project: project, installed: installed) }
        }
        reloadItems(of: [], organization: true)
        let switched = (try? outcome.get()) ?? nil
        return (settingsOutcome(outcome.map { _ in () }, inSettings: false), switched)
    }

    /// „Alle zurücksetzen“ in the sheet of a project: every AI and model of the project goes (`rb antriebe … wie-alle`
    /// for each). Returns why it wasn't saved.
    func resetProjectDrives(project: String) async -> String? {
        guard let pool else { return nil }
        let outcome = await inBackground { Result { try pool.resetProjectSettings(project: project) } }
        reloadItems(of: [], organization: true)
        return settingsOutcome(outcome, inSettings: false)
    }

    /// nil when saved; otherwise the sentence (in the settings also next to the AI roles and as a toast).
    private func settingsOutcome<T>(_ outcome: Result<T, Error>, inSettings: Bool) -> String? {
        switch outcome {
        case .success:
            if inSettings { settingsError = nil }
            return nil
        case .failure(let error):
            // a wrong model name or a forbidden AI is said as it is; otherwise the pool couldn't be written
            if case TaskPool.PoolError.invalidModel = error { return error.localizedDescription }
            if case TaskPool.PoolError.invalidDrive = error { return error.localizedDescription }
            let text = Self.saveFailed("Konnte Einstellungen nicht speichern", error, suffix: " – ist der Pool-Ordner erreichbar?")
            if inSettings {
                settingsError = text
                showToast(text)
            }
            return text
        }
    }

    /// An AI in the „Mit KI bearbeiten“/„Andere KI wählen“ menus: the project's build AI is marked.
    static func driveMenuTitle(_ kind: DriveKind, builder: EffectiveDrives) -> String {
        builder.problem(.bauen) == nil && kind == builder.config.develop ? "\(kind.label) (Bau-KI)" : kind.label
    }

    /// The AIs the „Mit KI bearbeiten“ menus offer: the installed ones – or, with none found, all of them.
    var offeredDrives: [DriveKind] {
        installedDrives.isEmpty ? DriveKind.allCases : installedDrives
    }

    /// The grey line under the AI menus when the app found none of them.
    static let noDriveFoundNote = "Auf diesem Mac nicht gefunden – das Terminal meldet es, falls sie fehlt"

    private func refreshInstalledDrives() {
        Task {
            let found = await Task.detached { AIRunner.installedDrives() }.value
            if found != installedDrives { installedDrives = found }
            drivesChecked = true
        }
    }

    /// Everything the app shows from the pool, read in one go off the main thread (`readPool`).
    struct PoolSnapshot: Sendable {
        var projects: [ProjectEntry]
        var organization: Organization
        var inboxItems: [WorkItem]
        var itemsByProject: [String: [WorkItem]]
        var isLegacyPool: Bool
        var movedMarker: PoolMigration.MovedMarker?
        var projectsProblem: String?
        /// Unreadable item files per list (key `""`: the inbox).
        var unreadable: [String: Int]
        var location: PoolLocation
        /// What the sync service keeps only online (counted like `rb` does, without opening anything).
        var availability: TaskPool.PoolAvailability
        /// The pool folder is set to stay on this Mac already (asked only when something lies only online).
        var keptLocal: Bool?
        /// A time limit ran out while reading: the pool doesn't answer.
        var notAnswering: Bool
        /// `projectsProblem` says the list lies only online or didn't answer (then the notice says it, not a toast).
        var projectsProblemIsPresence: Bool
    }

    /// Reads the whole pool – every item of every project, file by file. Slow on a big pool or a sync folder that
    /// downloads files only on demand: never call it on the main thread.
    nonisolated static func readPool(_ cfg: RelayboxConfig) -> PoolSnapshot {
        #if DEBUG
        DebugStart.slowPoolRead()
        #endif
        let pool = TaskPool(config: cfg)
        // knock first: a pool that doesn't answer makes this read `stalled` before anything else touches it
        try? PoolFile.probe(pool.rootURL)
        var projectsProblemIsPresence = PoolFile.stalled
        do {
            _ = try pool.readProjects()
        } catch TaskPool.PoolError.notLocal, TaskPool.PoolError.timedOut {
            projectsProblemIsPresence = true
        } catch {}
        let projects = pool.loadProjects()
        let inbox = pool.scanItems(project: nil)
        var unreadable: [String: Int] = ["": inbox.unreadable.count]
        var map: [String: [WorkItem]] = [:]
        for p in projects {
            let scan = pool.scanItems(project: p.name)
            map[p.name] = scan.items.filter { !$0.isDiscarded }
            unreadable[p.name] = scan.unreadable.count
        }
        let organization = pool.loadOrganization()
        // counted like `rb` does (the notice at the top of the window); after a time limit nothing more is asked
        let availability = PoolFile.stalled ? TaskPool.PoolAvailability() : pool.availability()
        let keptLocal = availability.notLocalCount > 0 && !PoolFile.stalled ? PoolFile.keptLocal(folder: pool.rootURL) : nil
        return PoolSnapshot(
            projects: projects,
            organization: organization,
            inboxItems: inbox.items.filter { !$0.isDiscarded },
            itemsByProject: map,
            isLegacyPool: LegacyPoolImport.isLegacyPool(cfg.poolPath),
            movedMarker: PoolMigration.movedMarker(in: cfg.poolPath),
            projectsProblem: pool.projectsProblem(),
            unreadable: unreadable,
            location: PoolFile.location(of: pool.rootURL, availability: availability),
            availability: availability,
            keptLocal: keptLocal,
            notAnswering: PoolFile.stalled,
            projectsProblemIsPresence: projectsProblemIsPresence
        )
    }

    /// A read of the whole pool is running (the window shows „Lade Pool …“ the first time, later „Lese Pool …“).
    private(set) var isLoadingPool = false
    /// A read after the first one has taken longer than 1 s: the toolbar says „Lese Pool …“.
    private(set) var showsSlowPoolRead = false
    /// The pool set now has been read once: until then the detail area shows „Lade Pool …“.
    private(set) var poolLoadedOnce = false

    /// „Stand holen“ / „Stand sichern“ for all projects can start: a pool is set, its projects are read (before that the
    /// list is empty, and nothing would be fetched or saved) and nothing else runs.
    var canSync: Bool { config != nil && poolLoadedOnce && busyMessage == nil }

    /// Said when „Stand holen“ / „Stand sichern“ comes before the first read of the pool is done.
    static let poolStillLoadingMessage = "Der Pool wird noch gelesen – gleich nochmal."
    /// Counts the reads: only the newest one is applied, an older one finishing later is dropped.
    private var poolGeneration = 0
    /// The pool folder the data on screen comes from (another one: nothing of it is shown while the new one loads).
    private var loadedPoolPath: String?
    /// The pool folder the running read is for (nil: none running).
    private var pendingPoolPath: String?
    /// Unreadable item files per list (key `""`: the inbox) – `unreadableItemCount` is their sum.
    private var unreadableCounts: [String: Int] = [:]

    /// Reads the configuration and then the whole pool in the background; the data on screen stays until the new
    /// state is there. Returns the read (nil without a pool), which also refreshes the Git status when done.
    @discardableResult
    func reloadPool() -> Task<Void, Never>? {
        config = RelayboxConfig.load()
        poolGeneration += 1
        let generation = poolGeneration
        guard let cfg = config else {
            projects = []
            itemsByProject = [:]
            inboxItems = []
            organization = Organization()
            isLegacyPool = false
            movedMarker = nil
            poolLocation = PoolLocation()
            unreadableCounts = [:]
            unreadableItemCount = 0
            isLoadingPool = false
            showsSlowPoolRead = false
            pendingPoolPath = nil
            poolLoadedOnce = false
            loadedPoolPath = nil
            dienstStatuses = []
            dienstPermissions = [:]
            refreshGitStatus()
            return nil
        }
        if loadedPoolPath != cfg.poolPath {
            // another pool: nothing of the old one stays on screen while the new one loads (and no item reload of the
            // old one still on its way lands)
            for key in Array(itemsGeneration.keys) { itemsGeneration[key, default: 0] += 1 }
            pendingReloads = [:]
            poolLoadedOnce = false
            projects = []
            itemsByProject = [:]
            inboxItems = []
            organization = Organization()
            isLegacyPool = false
            movedMarker = nil
            poolLocation = PoolLocation()
            dienstStatuses = []
            dienstPermissions = [:]
        }
        isLoadingPool = true
        pendingPoolPath = cfg.poolPath
        if poolLoadedOnce {
            Task {
                try? await Task.sleep(for: .seconds(1))
                if generation == poolGeneration, isLoadingPool { showsSlowPoolRead = true }
            }
        }
        return Task {
            let snapshot = await Task.detached {
                // „Neu einlesen“ tries the pool again, also after a time limit ran out (`PoolFile.stalled`)
                PoolFile.resetStall()
                return Self.readPool(cfg)
            }.value
            // a newer read started meanwhile (another reload, or an edit during this one): its result wins
            guard generation == poolGeneration else { return }
            apply(snapshot, poolPath: cfg.poolPath)
            #if DEBUG
            applyDebugStartOnce()
            #endif
            isLoadingPool = false
            showsSlowPoolRead = false
            pendingPoolPath = nil
            poolLoadedOnce = true
            announcePoolNotice()
            refreshGitStatus()
            refreshBacklogStatuses()
            refreshDienst()
            // the shared backlogs are fetched once at the start (later: „Stand holen“, „Neu einlesen“)
            if !fetchedBacklogsOnce {
                fetchedBacklogsOnce = true
                fetchSharedBacklogs()
            }
        }
    }

    private func apply(_ snap: PoolSnapshot, poolPath: String) {
        loadedPoolPath = poolPath
        poolLocation = snap.location
        isLegacyPool = snap.isLegacyPool
        movedMarker = snap.movedMarker
        // tell about an unreadable project list once, not with every read – lying only online or not answering is
        // said by the notice at the top instead
        if let problem = snap.projectsProblem, problem != projectsProblem, !snap.projectsProblemIsPresence { showToast(problem) }
        projectsProblem = snap.projectsProblem
        poolAvailability = snap.availability
        poolKeptLocal = snap.keptLocal
        poolNotAnswering = snap.notAnswering
        // a full read replaces the lists – except those an item reload after an edit is still reading: their result
        // is at least as new as the edit, this read may be older (see `pendingReloads`)
        let pending = Set(pendingReloads.filter { itemsGeneration[$0.key] == $0.value }.keys)
        for key in Array(itemsGeneration.keys) where !pending.contains(key) { itemsGeneration[key, default: 0] += 1 }
        if !pending.contains(Self.projectListKey) { projects = snap.projects }
        if !pending.contains(Self.organizationKey) { organization = snap.organization }
        if !pending.contains("") { inboxItems = snap.inboxItems }
        var byProject = snap.itemsByProject
        var unreadable = snap.unreadable
        for key in pending where !key.isEmpty && !key.hasPrefix("\u{1}") {
            byProject[key] = itemsByProject[key]
            unreadable[key] = unreadableCounts[key]
        }
        if pending.contains("") { unreadable[""] = unreadableCounts[""] }
        itemsByProject = byProject
        unreadableCounts = unreadable
        updateUnreadableCount()
        if selectedProjectName == nil, let first = projects.first {
            selectedProjectName = first.name
        }
    }

    /// The notice at the top about the pool (nil: none): it doesn't answer, or files lie only online.
    var poolNotice: (title: String, detail: String)? {
        guard config != nil, poolLoadedOnce else { return nil }
        if poolNotAnswering { return PoolPresenceNotice.appNotAnswering(location: poolLocation) }
        return PoolPresenceNotice.appNotice(availability: poolAvailability, keptLocal: poolKeptLocal)
    }

    /// How the pool folder stays on this Mac, in the words of its sync service („So geht’s“).
    var poolHowTo: String {
        PoolPresenceNotice.howToKeepLocal(service: poolAvailability.service ?? poolLocation.service)
    }

    /// The pool folder (for „Im Finder zeigen“).
    var poolFolderURL: URL? {
        config.map { URL(fileURLWithPath: RelayboxConfig.expandTilde($0.poolPath)) }
    }

    /// VoiceOver hears a pool notice once, when it first appears (not again with every read).
    private func announcePoolNotice() {
        let title = poolNotice?.title
        defer { announcedPoolNotice = title }
        guard let title, title != announcedPoolNotice else { return }
        let text = "\(title). \(poolNotice?.detail ?? "")"
        Task {
            // once the notice is drawn (and a listener of the Debug build is set up)
            try? await Task.sleep(for: .milliseconds(600))
            AccessibilityNotification.Announcement(text).post()
        }
    }

    /// Sums `unreadableCounts`; a new, non-zero total is told once – not while the pool doesn't answer: then the files
    /// ran into the time limit, and the notice at the top says so already (a toast „nicht lesbar“ would blame the files).
    private func updateUnreadableCount() {
        let unreadable = unreadableCounts.values.reduce(0, +)
        if unreadable > 0, unreadable != unreadableItemCount, !poolNotAnswering {
            showToast(unreadable == 1
                ? "1 Vorhaben im Pool ist gerade nicht lesbar (noch nicht fertig synchronisiert?)."
                : "\(unreadable) Vorhaben im Pool sind gerade nicht lesbar (noch nicht fertig synchronisiert?).")
        }
        unreadableItemCount = unreadable
    }

    /// After an edit of its own: reads again only what it touched – the items of these projects (`nil`: the
    /// „Eingang“), with `organization` also `organize.json`, with `projectList` also the project list. In the
    /// background, after the pool work asked for before (`inBackground`); an older result never replaces a newer one
    /// (a counter per list, also bumped by a full read). A full read running meanwhile may have read the state
    /// before the edit: it is replaced by a new one.
    func reloadItems(of projects: Set<String?>, organization reloadOrganization: Bool = false, projectList: Bool = false) {
        guard let pool else { return }
        var started: [String: Int] = [:]
        let keys = projects.map { $0 ?? "" } + (projectList ? [Self.projectListKey] : []) + (reloadOrganization ? [Self.organizationKey] : [])
        for key in keys {
            itemsGeneration[key, default: 0] += 1
            started[key] = itemsGeneration[key]
            pendingReloads[key] = itemsGeneration[key]
        }
        let lists = Array(projects)
        Task {
            let read = await inBackground { () -> ItemsRead in
                var read = ItemsRead()
                if projectList { read.projects = pool.loadProjects() }
                if reloadOrganization { read.organization = pool.loadOrganization() }
                for project in lists { read.scans[project ?? ""] = pool.scanItems(project: project) }
                return read
            }
            let generations = itemsGeneration
            func current(_ key: String) -> Bool { generations[key] == started[key] }
            for key in keys where pendingReloads[key] == started[key] { pendingReloads[key] = nil }
            if let list = read.projects, current(Self.projectListKey) {
                self.projects = list
                let names = Set(list.map(\.name))
                itemsByProject = itemsByProject.filter { names.contains($0.key) }
                unreadableCounts = unreadableCounts.filter { $0.key.isEmpty || names.contains($0.key) }
            }
            if let org = read.organization, current(Self.organizationKey) {
                organization = org
            }
            for (key, scan) in read.scans where current(key) {
                // a folder that couldn't be listed says nothing about its items: the board keeps what it showed
                // (never „empty“ instead of „not readable“); a time limit shows the notice at the top at once
                if let problem = scan.folderProblem {
                    if case .timedOut = problem, !poolNotAnswering {
                        poolNotAnswering = true
                        announcePoolNotice()
                    }
                    continue
                }
                let items = scan.items.filter { !$0.isDiscarded }
                if key.isEmpty {
                    inboxItems = items
                } else {
                    guard self.projects.contains(where: { $0.name == key }) else { continue }
                    itemsByProject[key] = items
                }
                unreadableCounts[key] = scan.unreadable.count
            }
            updateUnreadableCount()
            if isLoadingPool { reloadPool() }
        }
    }

    /// What `reloadItems` read in the background.
    private struct ItemsRead: Sendable {
        var projects: [ProjectEntry]?
        var organization: Organization?
        var scans: [String: TaskPool.ItemScan] = [:]
    }

    /// Counts the item reloads per list (key `""`: the „Eingang“, `projectListKey`, `organizationKey`).
    private var itemsGeneration: [String: Int] = [:]
    /// The newest reload of a list that hasn't come back yet (its generation). It reads after the edit that asked
    /// for it (`inBackground`), so a full read finished meanwhile – it may have read the state before the edit –
    /// neither replaces that list nor stops the reload's result.
    private var pendingReloads: [String: Int] = [:]
    private static let projectListKey = "\u{1}projekte"
    private static let organizationKey = "\u{1}einstellungen"

    /// The tail of the pool work asked for so far: `inBackground` runs each piece after the one before.
    private var poolWorkTail: Task<Void, Never>?

    /// Runs `work` off the main thread – after every piece of pool work asked for before it (so a save and the
    /// reading after it, or two saves of the same item, never overtake each other). No access to the pool runs on
    /// the main thread: a sync folder that doesn't hand out a file never holds up the window.
    func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        let previous = poolWorkTail
        let task = Task.detached { () -> T in
            await previous?.value
            return work()
        }
        poolWorkTail = Task { _ = await task.value }
        return await task.value
    }

    /// `reloadItems` for a single list.
    func reloadItems(of project: String?) {
        reloadItems(of: [project])
    }

    private var gitRefreshGeneration = 0

    /// Asks Git for every project's branch and open changes (4 git calls each) off the main thread.
    func refreshGitStatus() {
        guard let cfg = config else { gitStatuses = [:]; archiveLeftoverCount = 0; return }
        let targets = projects
        gitRefreshGeneration += 1
        let generation = gitRefreshGeneration
        Task {
            let (statuses, leftovers) = await Task.detached {
                let statuses = Dictionary(targets.map { ($0.name, GitSync.status(of: $0, projectsDir: cfg.projectsDir)) }, uniquingKeysWith: { a, _ in a })
                // reads only the pool's archive records and local folders (no `gh`); nothing to do without records
                return (statuses, ProjectArchive.system(config: cfg).leftoverFolders().count)
            }.value
            // a newer refresh started meanwhile: its result wins
            guard generation == gitRefreshGeneration else { return }
            gitStatuses = statuses
            archiveLeftoverCount = leftovers
        }
    }

    func items(of project: String) -> [WorkItem] {
        itemsByProject[project] ?? []
    }

    func openCount(of project: String) -> Int {
        items(of: project).filter { $0.stage != .done }.count
    }

    /// The project's folder is on this Mac. True while its Git status is still loading (no flicker at start).
    func isLocal(_ project: ProjectEntry) -> Bool {
        gitStatuses[project.name]?.existsLocally ?? true
    }

    /// Tooltip of everything that needs the project's folder (AI, Terminal, Finder) while it isn't on this Mac.
    static let notLocalHelp = "Erst holen – das Projekt liegt auf diesem Mac noch nicht vor"

    // MARK: - Pool & Projects

    /// Connects this Mac with an existing pool folder. Nil: cancelled at the question about a moved-away folder.
    @discardableResult
    func setPool(path: String) async -> ActionResult? {
        // looked at in the background, within the time limit: a folder that doesn't answer is not connected
        let look = await inBackground { () -> ChosenFolder in
            let url = URL(fileURLWithPath: RelayboxConfig.expandTilde(path))
            PoolFile.resetStall()  // a new folder is tried afresh, also after another one didn't answer
            do {
                try PoolFile.probe(url)
            } catch TaskPool.PoolError.timedOut {
                return ChosenFolder(answers: false)
            } catch {}
            if PoolFile.stalled { return ChosenFolder(answers: false) }
            let availability = TaskPool(poolPath: url.path).availability()
            return ChosenFolder(answers: !PoolFile.stalled, marker: PoolMigration.movedMarker(in: path),
                                notLocal: availability.notLocalCount > 0, service: availability.service)
        }
        guard look.answers else {
            PoolFile.resetStall()  // the pool set before is tried afresh with the next read
            return ActionResult(ok: false, text: PoolPresenceNotice.chosenFolderNotAnswering)
        }
        // like `rb pool setzen`: a folder marked as moved away is only used again after asking
        if let marker = look.marker {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = marker.reuseQuestion
            alert.addButton(withTitle: "Abbrechen")
            alert.addButton(withTitle: "Wieder benutzen")
            guard alert.runModal() == .alertSecondButtonReturn else { return nil }
        }
        let clearMarker = look.marker != nil
        let outcome = await inBackground { () -> Result<Void, Error> in
            Result {
                if clearMarker { try PoolMigration.clearMovedMarker(in: path) }
                try PoolMigration.setPool(path: path)
            }
        }
        if case .failure(let error) = outcome { return .failed(error) }
        reload()
        let connected = "Pool verbunden: \(path)"
        return look.notLocal
            ? ActionResult(ok: true, text: connected + "\n" + PoolPresenceNotice.chosenFolderNotLocal(service: look.service))
            : ActionResult(ok: true, text: connected)
    }

    /// What the background look at a chosen pool folder found.
    private struct ChosenFolder: Sendable {
        var answers: Bool
        var marker: PoolMigration.MovedMarker?
        var notLocal = false
        var service: OnDemandService?
    }

    /// Like `rb pool setzen <neu> && rb pool importieren <alt>`: connects this Mac with `newPath` and takes the
    /// older-format pool over into it. The old pool is never written; when anything fails, the old one stays set.
    /// The result (or why it failed) comes as the alert `syncReport`.
    func importLegacyPool(into newPath: String) async {
        guard let cfg = config, busyMessage == nil else { return }
        let old = cfg.poolPath
        let target = URL(fileURLWithPath: RelayboxConfig.expandTilde(newPath)).standardizedFileURL
        // looked at in the background (links resolved, files read): no access to a folder on the main thread
        let (usable, marker) = await inBackground { () -> (Bool, PoolMigration.MovedMarker?) in
            let samePlace = URL(fileURLWithPath: old).resolvingSymlinksInPath().standardizedFileURL.path
                == target.resolvingSymlinksInPath().path
            // the old pool itself, or another pool in the older layout, can't take anything over
            guard !samePlace, !LegacyPoolImport.isLegacyPool(target.path) else { return (false, nil) }
            return (true, PoolMigration.movedMarker(in: target.path))
        }
        guard usable else {
            syncReport = SyncReport(title: "Übernehmen hat nicht geklappt",
                                    lines: ["Bitte einen anderen Ordner wählen – dieser ist selbst ein Pool im älteren Format."])
            return
        }
        // like „Pool wählen“: a folder marked as moved away is only used again after asking
        if let marker {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = marker.reuseQuestion
            alert.addButton(withTitle: "Abbrechen")
            alert.addButton(withTitle: "Wieder benutzen")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            let targetPath = target.path
            if case .failure(let error) = await inBackground({ Result { try PoolMigration.clearMovedMarker(in: targetPath) } }) {
                syncReport = SyncReport(title: "Übernehmen hat nicht geklappt", lines: [error.localizedDescription])
                return
            }
        }
        busyMessage = "Übernehme älteren Pool …"
        defer { busyMessage = nil }
        let machine = cfg.machineName
        let path = target.path
        let result: Result<LegacyPoolImport.Report, Error> = await Task.detached {
            do {
                try PoolMigration.setPool(path: path)
                return .success(try LegacyPoolImport.run(from: old, into: TaskPool(poolPath: path, machineName: machine)))
            } catch {
                // the old pool stays set: nothing of this Mac points to a half-filled new folder
                try? PoolMigration.setPool(path: old)
                return .failure(error)
            }
        }.value
        inspectedItemID = nil
        selectedProjectName = nil
        reload()
        switch result {
        case .success(let report):
            syncReport = SyncReport(title: "Älterer Pool übernommen", lines: Self.legacyImportLines(report, oldPath: old))
        case .failure(let error):
            syncReport = SyncReport(title: "Übernehmen hat nicht geklappt", lines: [error.localizedDescription])
        }
    }

    /// The lines of „Älterer Pool übernommen“: counts, that the old folder is untouched, what to do on other
    /// machines, and (at most 10) entries that weren't taken over.
    nonisolated static func legacyImportLines(_ report: LegacyPoolImport.Report, oldPath: String) -> [String] {
        func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
        var lines = [count(report.projects, "Projekt", "Projekte") + ", " + count(report.items, "Vorhaben", "Vorhaben") + ", "
            + count(report.features, "Feature", "Features") + ", " + count(report.categories, "Kategorie", "Kategorien")
            + " übernommen, \(report.unchanged) schon vorhanden – unverändert. "
            + "Der alte Ordner \(oldPath) ist unverändert. "
            + "Auf deinen anderen Rechnern wählst du in den Einstellungen unter „Pool & Rechner“ den neuen Ordner."]
        let shown = 10
        lines += report.skipped.prefix(shown).map { "Nicht übernommen: \($0)" }
        if report.skipped.count > shown {
            lines.append("… und \(report.skipped.count - shown) weitere nicht übernommen.")
        }
        return lines
    }

    static let movingPoolMessage = "Ziehe Pool um …"

    /// Copies the pool to `target` (in the background – the window stays usable, the toolbar says „Ziehe Pool um …“)
    /// and connects this Mac with it. Nil: there is no pool yet, or something else is running.
    @discardableResult
    func movePool(to target: String) async -> ActionResult? {
        guard let from = config?.poolPath else { return nil }
        guard busyMessage == nil else {
            return ActionResult(ok: false, text: "Relaybox ist gerade beschäftigt – bitte gleich nochmal.")
        }
        busyMessage = Self.movingPoolMessage
        defer { busyMessage = nil }
        let outcome: Result<PoolMigration.MoveReport, Error> = await Task.detached {
            Result { try PoolMigration.movePool(from: from, to: target) }
        }.value
        do {
            let report = try outcome.get()
            reload()
            let files = report.copiedFiles == 1 ? "1 Datei" : "\(report.copiedFiles) Dateien"
            return ActionResult(ok: true, text: "\(files) umgezogen nach \(report.to). " + (report.markerWritten
                ? "Der alte Ordner ist als umgezogen markiert; die anderen Rechner bekommen dort einen Hinweis."
                : "Der alte Ordner bleibt liegen – du kannst ihn löschen, wenn alle Rechner umgestellt sind."))
        } catch {
            return .failed(error)
        }
    }

    // MARK: - This Mac (name and projects folder)

    static let renamingMessage = "Benenne Rechner um …"

    /// This Mac's name as „Stand sichern“ uses it: from the configuration – or, without a pool yet, from its file
    /// (`MACHINE=`) or the host name.
    var currentMachineName: String {
        if let config { return config.machineName }
        let fileName = RelayboxConfig.loadFile()["MACHINE"].map(RelayboxConfig.sanitizedMachineName) ?? ""
        return fileName.isEmpty ? RelayboxConfig.defaultMachineName() : fileName
    }

    /// The projects folder is given from outside for this start (`RELAYBOX_PROJECTS`): the settings can't change it.
    var projectsFolderFromEnvironment: Bool {
        ProcessInfo.processInfo.environment["RELAYBOX_PROJECTS"] != nil
    }

    /// Like `rb rechner <Name>`: gives this Mac a new name and moves the parked states of its projects along
    /// (`MachineRename`, in the background – the git servers are asked). The result is said in app words.
    func renameMachine(to name: String) async -> ActionResult {
        guard busyMessage == nil else {
            return ActionResult(ok: false, text: "Relaybox ist gerade beschäftigt – bitte gleich nochmal.")
        }
        busyMessage = Self.renamingMessage
        defer { busyMessage = nil }
        let outcome: Result<MachineRename.Report, PoolListProblem> = await Task.detached {
            // like `rb rechner`: without a pool there are no projects, but the name can still be set
            let loaded = RelayboxConfig.load()
            let fileName = RelayboxConfig.loadFile()["MACHINE"].map(RelayboxConfig.sanitizedMachineName) ?? ""
            let cfg = loaded ?? RelayboxConfig(poolPath: "", projectsDir: "", machineName: fileName)
            var list: [ProjectEntry] = []
            if let loaded, loaded.poolFolderExists {
                let pool = TaskPool(poolPath: loaded.poolPath, machineName: loaded.machineName)
                // without the list nobody knows which states to move: change nothing
                if let problem = pool.projectsProblem() { return .failure(PoolListProblem(text: problem)) }
                list = pool.loadProjects()
            }
            return .success(MachineRename.run(config: cfg, projects: list, newName: name))
        }.value
        switch outcome {
        case .failure(let problem):
            return ActionResult(ok: false, text: "\(problem.text) Es wurde nichts geändert.")
        case .success(let report):
            reload()
            return Self.renameResult(report)
        }
    }

    /// The pool's project list can't be read (its message): a rename changes nothing then.
    private struct PoolListProblem: Error { let text: String }

    /// The line under „Ändern“ after a rename (`MachineRename.Report`), without terminal commands.
    nonisolated static func renameResult(_ report: MachineRename.Report) -> ActionResult {
        switch report.problem {
        case .emptyName?:
            return ActionResult(ok: false, text: "Der Name darf nicht leer sein.")
        case .nameTaken(let project)?:
            return ActionResult(ok: false, text: "Unter dem Namen „\(report.name)“ liegen schon gesicherte Stände (Projekt \(project)) – "
                + "heißt ein anderer Rechner so? Bitte einen anderen Namen wählen. Es wurde nichts geändert.")
        case .saveFailed(let reason)?:
            return ActionResult(ok: false, text: "Konnte den Namen nicht speichern (\(reason)). Es wurde nichts geändert.")
        case .notOwnName?:
            // only `rb rechner … --von` gives this; the app never passes an old name
            return ActionResult(ok: false, text: "Es wurde nichts geändert.")
        case nil:
            break
        }
        if report.unchanged {
            return ActionResult(ok: true, text: "Dieser Mac heißt schon „\(report.name)“.")
        }
        let moved = report.projects.reduce(0) { sum, p in
            if case .moved(let n) = p.outcome { return sum + n }
            return sum
        }
        var lines = ["Dieser Mac heißt jetzt „\(report.name)“. "
            + (moved == 1 ? "1 gesicherter Stand wurde auf den neuen Namen übertragen."
                          : "\(moved) gesicherte Stände wurden auf den neuen Namen übertragen.")]
        for p in report.projects {
            switch p.outcome {
            case .failed(let reason):
                // „Server nicht erreichbar (<englischer git-Text>)“: the app says only the first part
                let short = reason.components(separatedBy: " (").first ?? reason
                lines.append("\(p.name): \(short) – der Stand bleibt unter „\(report.previous)“ liegen.")
            case .moved:
                // the server without --atomic didn't let the old refs go: the states lie under both names
                if p.oldKept > 0 {
                    lines.append("\(p.name): " + GitSync.oldParkedRefsKeptMessage(new: report.name, old: report.previous, reason: nil))
                }
                if p.notOurs > 0 {
                    lines.append("\(p.name): " + (p.notOurs == 1
                        ? "1 gesicherter Stand stammt nicht aus diesem Ordner und bleibt unter „\(report.previous)“."
                        : "\(p.notOurs) gesicherte Stände stammen nicht aus diesem Ordner und bleiben unter „\(report.previous)“."))
                }
            default:
                break
            }
            if p.nameUnchecked {
                lines.append("\(p.name): Ob „\(report.name)“ dort schon ein anderer Rechner nutzt, ließ sich nicht prüfen – "
                    + "falls ja, meldet „Stand sichern“ das und überschreibt nichts.")
            }
        }
        return ActionResult(ok: !report.hasFailures, text: lines.joined(separator: "\n"))
    }

    /// Like `rb pool projekte <Ordner>`: where the projects lie on this Mac (and where projects of other machines are
    /// fetched to). Only `PROJECTS=` of the configuration changes; no project is moved.
    func setProjectsFolder(_ path: String) -> ActionResult {
        do {
            let written = try PoolMigration.setProjectsDir(path)
            reload()
            return ActionResult(ok: true, text: "Projekte-Ordner: \(RelayboxPaths.tildePath(written))")
        } catch {
            return .failed(error)
        }
    }

    func addProject(folder: URL) {
        guard let pool, let cfg = config else { return }
        let path = folder.standardizedFileURL.path
        let name = folder.lastPathComponent
        // the name becomes a folder in the pool – like `rb projekt add`, the same sentence
        guard PoolPath.isSafeComponent(name) else {
            showToast(PoolPath.invalidNameMessage(name))
            return
        }
        // like `rb projekt add`: only Git projects (a dropped file or plain folder would land in every machine's pool)
        guard GitSync.isGitProject(at: path) else {
            showToast("„\(name)“ ist kein Git-Projekt (kein .git-Ordner).")
            return
        }
        let remote = GitSync.remoteURL(in: path)
        let entry = ProjectEntry(name: name, remote: remote, relativePath: ProjectEntry.portablePath(for: path, name: name, projectsDir: cfg.projectsDir))
        Task {
            let outcome = await inBackground { () -> Result<Void, Error> in
                Result {
                    try pool.addProject(entry)
                    pool.syncBacklogFile(project: entry, projectsDir: cfg.projectsDir)
                }
            }
            switch outcome {
            case .success:
                selectedProjectName = name
                reloadItems(of: [name], organization: true, projectList: true)
                refreshGitStatus()
                showToast("Projekt „\(name)“ hinzugefügt.")
            case .failure(let error):
                showToast(Self.saveFailed("Fehler", error))
            }
        }
    }

    /// „<prefix>: <why>“ – or, when saving started but the pool didn't answer in time, only the sentence of
    /// `PoolError.writeUnclear` (whether it was saved is open).
    nonisolated static func saveFailed(_ prefix: String, _ error: Error, suffix: String = "") -> String {
        if case TaskPool.PoolError.writeUnclear = error { return error.localizedDescription }
        // the app's words (no `rb` commands), e.g. for a backlog not fetched yet or an attachment too large for it
        let text = (error as? TaskPool.PoolError)?.appMessage ?? error.localizedDescription
        return "\(prefix): \(text)\(suffix)"
    }

    /// Like `rb projekt entfernen`: takes the project off the list on every machine; folder, repository and the
    /// backlog in the pool stay. The sidebar asks first.
    func removeProject(_ name: String) {
        guard let pool else { return }
        Task {
            let outcome = await inBackground { Result { try pool.removeProject(named: name) } }
            let removed: Bool
            switch outcome {
            case .success(let done): removed = done
            case .failure(let error):
                showToast(Self.saveFailed("Konnte „\(name)“ nicht entfernen", error))
                return
            }
            if selectedProjectName == name { selectedProjectName = nil }
            reloadItems(of: [], organization: true, projectList: true)
            refreshGitStatus()
            // gone already (e.g. removed on another machine meanwhile): nothing was written
            showToast(removed ? "„\(name)“ ist aus Relaybox entfernt." : "„\(name)“ stand schon nicht mehr in der Projektliste.")
        }
    }

    func addCategory(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        changeOrganization { org in
            // checked against the fresh file, not against what was loaded last
            guard !org.categories.contains(where: { $0.name.lowercased() == clean.lowercased() }) else { return }
            org.categories.append(ProjectCategory(name: clean))
        }
    }

    func assignProject(_ project: String, toCategory categoryName: String?) {
        changeOrganization { org in
            for i in org.categories.indices {
                org.categories[i].projects.removeAll { $0 == project }
            }
            if let cat = categoryName, let idx = org.categories.firstIndex(where: { $0.name == cat }) {
                org.categories[idx].projects.append(project)
            }
        }
    }

    /// Sets one AI role (plan, review); only that role is written. Design has its own type: `setDesignDrive`.
    func setDrive(_ keyPath: WritableKeyPath<CLIDriveConfig, DriveKind> & Sendable, _ value: DriveKind) {
        changeOrganization { $0.cli[keyPath: keyPath] = value }
    }

    /// Like `rb antriebe setzen design`.
    func setDesignDrive(_ value: DesignDrive) {
        changeOrganization { $0.cli.design = value }
    }

    func setAutoMerge(_ on: Bool) {
        changeOrganization { $0.cli.autoMergeAfterGreenReview = on }
    }

    /// Like `rb antriebe setzen pruef-befehle an|aus`.
    func setReviewMayRunCommands(_ on: Bool) {
        changeOrganization { $0.cli.reviewMayRunCommands = on }
    }

    /// Like `rb antriebe setzen bauen`: a reviewer the new builder rules out is switched in the same step and named.
    func setDevelopDrive(_ kind: DriveKind) {
        Task {
            let installed = await Task.detached { AIRunner.installedDrives() }.value
            let switched = await changeOrganization { org -> (from: DriveKind, to: DriveKind)? in
                let before = org.cli.review
                let result = org.cli.settingDevelop(kind, installed: installed)
                org.cli = result.config
                return result.changedReviewer.map { (before, $0) }
            }
            if let switched = switched ?? nil {
                showToast(CLIDriveConfig.reviewerSwitchedMessage(from: switched.from, to: switched.to, developer: kind))
            }
        }
    }

    /// `changeOrganization` for a setting nobody waits for.
    private func changeOrganization(_ change: @escaping @Sendable (inout Organization) -> Void) {
        Task { _ = await changeOrganization { org -> Bool in change(&org); return true } }
    }

    /// Changes `organize.json` like `rb` does: reads it fresh right before, applies `change` and writes only what
    /// changed – so a setting another machine or `rb antriebe setzen` stored meanwhile isn't overwritten with the
    /// state loaded last. In the background. Returns what `change` gave – nil when it wasn't saved (then says so;
    /// reloading shows what is really stored).
    private func changeOrganization<T: Sendable>(_ change: @escaping @Sendable (inout Organization) -> T) async -> T? {
        guard let pool else { return nil }
        let outcome = await inBackground { () -> Result<T, Error> in
            Result {
                var result: T?
                try pool.updateOrganization { org in result = change(&org) }
                guard let result else { throw TaskPool.PoolError.unreadable("organize.json", "nicht geändert") }
                return result
            }
        }
        reloadItems(of: [], organization: true)
        switch outcome {
        case .success(let result):
            settingsError = nil
            return result
        case .failure(let error):
            let text = Self.saveFailed("Konnte Einstellungen nicht speichern", error, suffix: " – ist der Pool-Ordner erreichbar?")
            // the toast is drawn only in the main window: the settings show it next to the AI roles as well
            settingsError = text
            showToast(text)
            return nil
        }
    }

    // MARK: - Archive (like `rb archivieren`, `rb archiv`, `rb reaktivieren`)

    /// A checked archiving waiting for confirmation (shown as a sheet).
    var archivePlan: ArchivePlan?
    var archiveListing: ArchiveListing?
    var isLoadingArchive = false

    private func archiver() -> ProjectArchive? {
        config.map { ProjectArchive.system(config: $0) }
    }

    /// Checks everything first (GitHub, `gh`, unsaved work on this Mac); only then the confirmation appears.
    func prepareArchive(_ project: ProjectEntry) async {
        await prepareArchive(named: project.name)
    }

    /// From the Archiv: finishes an archiving that stopped half-way, or puts a folder left on this Mac in the
    /// trash – the same checked way, with the same confirmation.
    func finishArchiving(_ entry: ArchiveEntry) async {
        await prepareArchive(named: entry.name)
    }

    /// Also used by `DebugStart` (the confirmation as a window picture without a click).
    func prepareArchive(named name: String) async {
        guard let archiver = archiver() else { return }
        guard busyMessage == nil else {
            showToast("Relaybox ist gerade beschäftigt – bitte gleich nochmal.")
            return
        }
        busyMessage = "Prüfe „\(name)“ …"
        defer { busyMessage = nil }
        let result: Result<ArchivePlan, ArchiveError> = await Task.detached {
            do {
                return .success(try archiver.prepareArchive(name))
            } catch let e as ArchiveError {
                return .failure(e)
            } catch {
                return .failure(ArchiveError(error.localizedDescription))
            }
        }.value
        switch result {
        case .success(let plan):
            archivePlan = plan
        case .failure(let e):
            syncReport = SyncReport(title: "„\(name)“ lässt sich noch nicht archivieren", lines: [e.appText, e.appHint].filter { !$0.isEmpty },
                                    archiveAfterPark: e.kind == .parkHelps ? name : nil)
        }
    }

    /// „Stand sichern und archivieren“: saves the project's state (to GitHub), then checks again – the confirmation
    /// comes as usual. Did saving fail, its report stays and nothing is archived.
    func parkThenArchive(_ name: String) async {
        await parkProjects(projectName: name)
        guard syncReport == nil else { return }
        await prepareArchive(named: name)
    }

    func performArchive(_ plan: ArchivePlan) async {
        guard let archiver = archiver() else { return }
        guard busyMessage == nil else {
            // the confirmation stays open: nothing happened yet
            showToast("Relaybox ist gerade beschäftigt – bitte gleich nochmal.")
            return
        }
        archivePlan = nil
        busyMessage = "Archiviere „\(plan.project.name)“ …"
        defer { busyMessage = nil }
        let result: Result<ArchiveReport, ArchiveError> = await Task.detached {
            do {
                return .success(try archiver.archive(plan))
            } catch let e as ArchiveError {
                return .failure(e)
            } catch {
                return .failure(ArchiveError(error.localizedDescription))
            }
        }.value
        if selectedProjectName == plan.project.name { selectedProjectName = nil }
        inspectedItemID = nil
        reload()
        switch result {
        case .success(let report):
            syncReport = SyncReport(
                title: report.complete ? "„\(plan.project.name)“ ist archiviert" : "„\(plan.project.name)“ ist noch nicht ganz archiviert",
                lines: report.lines + report.appProblems.map { "Noch offen: \($0)" }
            )
        case .failure(let e):
            syncReport = SyncReport(title: "„\(plan.project.name)“ wurde nicht archiviert", lines: [e.appText, e.appHint].filter { !$0.isEmpty })
        }
        if archiveListing != nil { await loadArchive() }
    }

    /// All archived GitHub repositories of the account, merged with the pool's records.
    func loadArchive() async {
        guard let archiver = archiver(), !isLoadingArchive else { return }
        isLoadingArchive = true
        defer { isLoadingArchive = false }
        archiveListing = await Task.detached { archiver.listArchived() }.value
    }

    func reactivate(_ entry: ArchiveEntry) async {
        guard let archiver = archiver() else { return }
        guard busyMessage == nil else {
            // confirmed in the question while something else started meanwhile: nothing happened yet
            showToast("Relaybox ist gerade beschäftigt – bitte gleich nochmal.")
            return
        }
        busyMessage = "Aktiviere „\(entry.name)“ wieder …"
        defer { busyMessage = nil }
        let query = entry.slug.full
        let result: Result<ReactivationReport, ArchiveError> = await Task.detached {
            do {
                return .success(try archiver.reactivate(query))
            } catch let e as ArchiveError {
                return .failure(e)
            } catch {
                return .failure(ArchiveError(error.localizedDescription))
            }
        }.value
        reload()
        switch result {
        case .success(let report):
            syncReport = SyncReport(
                title: report.complete ? "„\(report.name)“ ist wieder aktiv" : "„\(report.name)“ ist noch nicht ganz zurück",
                lines: report.lines + report.appProblems.map { "Noch offen: \($0)" }
            )
        case .failure(let e):
            syncReport = SyncReport(title: "„\(entry.name)“ wurde nicht wieder aktiviert", lines: [e.appText, e.appHint].filter { !$0.isEmpty })
        }
        await loadArchive()
    }

    // MARK: - WorkItem CRUD

    /// Saves a new idea, bug or feature (in the background). Nil: not saved – the toast says why.
    func createItem(project: String?, title: String, details: String, isBug: Bool, isFeature: Bool = false) async -> WorkItem? {
        guard let pool, let cfg = config else { return nil }
        let entry = projects.first(where: { $0.name == project })
        let outcome = await inBackground { () -> Result<WorkItem, Error> in
            Result {
                if isFeature, let proj = project {
                    try pool.createFeature(project: proj, title: title, details: details)
                }
                let item = try pool.createItem(project: project, title: title, details: details, stage: .ideas, isBug: isBug)
                if let entry { pool.syncBacklogFile(project: entry, projectsDir: cfg.projectsDir) }
                return item
            }
        }
        reloadItems(of: project)
        switch outcome {
        case .success(let item):
            backlogChanged([project])
            return item
        case .failure(let error):
            showToast(Self.saveFailed("Konnte „\(title)“ nicht speichern", error, suffix: " – ist der Pool-Ordner erreichbar?"))
            return nil
        }
    }

    /// Applies `change` to the item as it is on disk right now (read-modify-write) and saves it – in the background.
    /// Never writes back a cached copy: notes, stage or verdicts that `rb` added in the meantime survive.
    func mutateItem(_ item: WorkItem, _ change: @escaping @Sendable (inout WorkItem) -> Void) {
        Task { await mutateItems([item], change) }
    }

    /// Same as `mutateItem` for several items, with a single reload at the end. Returns the ids of the items that
    /// weren't saved (the toast already said so).
    @discardableResult
    func mutateItems(_ targets: [WorkItem], _ change: @escaping @Sendable (inout WorkItem) -> Void) async -> Set<String> {
        guard let pool, let cfg = config, !targets.isEmpty else { return Set(targets.map(\.id)) }
        let entries = projects.filter { p in targets.contains { $0.project == p.name } }
        let (failed, lastError) = await inBackground { () -> ([WorkItem], Error?) in
            var failed: [WorkItem] = []
            var lastError: Error?
            for it in targets {
                do {
                    if try pool.update(id: it.id, project: it.project, change) == nil { failed.append(it) }
                } catch {
                    failed.append(it)
                    lastError = error
                }
            }
            for p in entries { pool.syncBacklogFile(project: p, projectsDir: cfg.projectsDir) }
            return (failed, lastError)
        }
        if !failed.isEmpty {
            let tags = failed.map(\.tag).joined(separator: ", ")
            showToast(lastError.map { Self.saveFailed("Konnte \(tags) nicht speichern", $0) } ?? "Konnte \(tags) nicht speichern (nicht mehr im Pool)")
        }
        reloadItems(of: Set(targets.map(\.project)))
        backlogChanged(targets.map(\.project))
        return Set(failed.map(\.id))
    }

    /// Like `rb zuordnen`: gives an inbox idea to a project (it gets that project's next number).
    func assignInboxItem(_ item: WorkItem, to projectName: String) {
        guard let pool, let cfg = config else { return }
        let entry = projects.first(where: { $0.name == projectName })
        Task {
            let outcome = await inBackground { () -> Result<WorkItem?, Error> in
                Result {
                    let moved = try pool.moveItem(id: item.id, from: nil, to: projectName)
                    if moved != nil, let entry { pool.syncBacklogFile(project: entry, projectsDir: cfg.projectsDir) }
                    return moved
                }
            }
            switch outcome {
            case .success(let moved?):
                showToast("„\(moved.title)“ ist jetzt \(moved.tag) in \(projectName).")
            case .success(nil):
                showToast("\(item.tag) liegt nicht mehr im Eingang.")
            case .failure(let error):
                showToast(Self.saveFailed("Konnte \(item.tag) nicht verschieben", error))
            }
            reloadItems(of: [nil, projectName])
            backlogChanged([projectName])
        }
    }

    /// Deletes without asking (only `isDiscarded` is set) and offers „Widerrufen“ for 8 seconds; the menu keeps
    /// „Löschen widerrufen“ until the next delete.
    func discardItems(_ targets: [WorkItem]) {
        guard !targets.isEmpty else { return }
        for it in targets where inspectedItemID == it.id { inspectedItemID = nil }
        Task {
            let failed = await mutateItems(targets) { $0.isDiscarded = true }
            let gone = targets.filter { !failed.contains($0.id) }
            // nothing deleted: the toast about what failed stays, there is nothing to bring back
            guard !gone.isEmpty else { return }
            lastDiscarded = gone
            showToast(Self.discardedText(gone), seconds: 8, action: .undoDiscard)
        }
    }

    /// Brings back the items deleted last – read fresh from the pool, so changes made meanwhile are kept.
    func undoDiscard() {
        let targets = lastDiscarded
        guard !targets.isEmpty else { return }
        lastDiscarded = []
        Task {
            let failed = await mutateItems(targets) { $0.isDiscarded = false }
            let back = targets.filter { !failed.contains($0.id) }
            guard !back.isEmpty else { return }
            showToast(back.count == 1 ? "\(back[0].tag) ist wieder da." : "\(back.count) Vorhaben sind wieder da.")
        }
    }

    nonisolated static func discardedText(_ items: [WorkItem]) -> String {
        items.count == 1 ? "\(items[0].tag) gelöscht." : "\(items.count) Vorhaben gelöscht."
    }

    /// Whether „Öffnen“ may hand an attachment to its app: only images and PDFs, judged by the file a symlink points
    /// to, and only when that file lies inside the item's attachment folder (both paths resolved).
    /// Resolves links – a look at the pool: call it off the main thread.
    nonisolated static func attachmentIsViewable(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let target = url.resolvingSymlinksInPath().standardizedFileURL
        guard target.path.hasPrefix(folder + "/") else { return false }
        return TaskPool.isViewableAttachment(filename: target.lastPathComponent)
    }

    func attachClipboardScreenshot(to item: WorkItem) {
        guard let pool else { return }
        let pb = NSPasteboard.general
        let png: Data? = {
            if let d = pb.data(forType: .png) { return d }
            if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
                return rep.representation(using: .png, properties: [:])
            }
            return nil
        }()
        guard let data = png, !data.isEmpty else {
            showToast("Kein Bild in der Zwischenablage.")
            return
        }
        // a file name, not a text: fixed digits whatever the Mac's language
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "screenshot-\(df.string(from: Date())).png"
        Task {
            let outcome = await inBackground { Result { try pool.saveAttachment(data: data, filename: name, to: item) } }
            switch outcome {
            case .success: showToast("Screenshot angehängt: \(name)")
            case .failure(let error): showToast(Self.saveFailed("Screenshot konnte nicht gespeichert werden", error))
            }
            reloadItems(of: item.project)
            backlogChanged([item.project])
        }
    }

    /// Writes only the edited fields (title, description) onto the item as it is on disk now – never onto one that
    /// was deleted (here or elsewhere) or is gone meanwhile. In the background.
    func saveItemText(_ item: WorkItem, title newTitle: String?, details newDetails: String?) {
        guard let pool, let cfg = config, newTitle != nil || newDetails != nil else { return }
        let entry = projects.first(where: { $0.name == item.project })
        Task {
            // looked at and written in one piece of pool work: a delete asked for meanwhile can't slip in between
            let outcome = await inBackground { () -> Result<Bool, Error> in
                Result {
                    guard let fresh = pool.loadItem(id: item.id, project: item.project), !fresh.isDiscarded else { return false }
                    let saved = try pool.update(id: item.id, project: item.project) { u in
                        guard !u.isDiscarded else { return }
                        if let newTitle { u.title = newTitle }
                        if let newDetails { u.details = newDetails }
                    }
                    if saved != nil, let entry { pool.syncBacklogFile(project: entry, projectsDir: cfg.projectsDir) }
                    return saved != nil
                }
            }
            if case .failure(let error) = outcome {
                showToast(Self.saveFailed("Konnte \(item.tag) nicht speichern", error))
            } else {
                backlogChanged([item.project])
            }
            reloadItems(of: item.project)
        }
    }

    // MARK: - Git Sync

    /// Per-project messages of the last sync/park that need attention; shown as an alert.
    struct SyncReport: Equatable {
        var title: String
        var lines: [String]
        /// Projects „Stand holen“ skipped because of unsaved changes: the alert offers „Stand sichern“ for them.
        var parkTargets: [String] = []
        /// Archiving stopped only because the open branch isn't on GitHub yet: the alert offers „Stand sichern und
        /// archivieren“ for this project.
        var archiveAfterPark: String?
    }

    var syncReport: SyncReport?

    /// A project's line in the sync/park report: the core's sentence, for a missing git login with the app's advice
    /// instead of the terminal's git command.
    nonisolated static func reportLine(_ res: GitSync.SyncResult) -> String {
        res.issue == .needsLogin ? res.message + " " + GitSync.loginAppHint : res.message
    }

    /// A project's line after „Stand holen“ or „Stand sichern“, in the app's words (the terminal keeps the core's
    /// sentences with `rb` commands): what happened and which button helps. Anything else: the core's sentence as in
    /// `reportLine`.
    nonisolated static func appLine(for res: GitSync.SyncResult) -> String {
        switch res.issue {
        case .dirty:
            return "\(res.project): Hier liegen ungesicherte Änderungen. Erst „Stand sichern“, dann nochmal „Stand holen“."
        case .diverged:
            return "\(res.project): Der Stand hier und der gemeinsame Stand sind auseinandergelaufen. "
                + "Das muss in einer KI-Sitzung zusammengeführt werden."
        case .parkDiffers(let machine):
            return "\(res.project): Der gesicherte Stand von \(machine) passt nicht zu diesem – er wurde nicht übernommen. "
                + "Dort erneut „Stand sichern“, dann passt es wieder."
        case .sameMachineName(let machine):
            return "\(res.project): Unter dem Namen „\(machine)“ liegt schon ein gesicherter Stand, den dieser Mac nicht kennt – "
                + "heißen zwei Rechner gleich? Gib einem davon einen eigenen Namen (Einstellungen › Pool & Rechner › "
                + "Dieser Rechner), dann nochmal „Stand sichern“. Es wurde nichts überschrieben. War es dieser Mac selbst "
                + "(Ordner neu geholt)? Dann ebenso diesem Mac einen neuen Namen geben und „Stand holen“."
        case .foreignFolder:
            return res.appMessage ?? reportLine(res)
        case .needsLogin, .unreachable, .cancelled, .other, .none:
            return reportLine(res)
        }
    }

    /// „Abbrechen“ next to „Hole Stand …“ / „Sichere Stand …“: ends the running git call that talks to the server and
    /// skips the projects still to come.
    func cancelBusy() {
        guard canCancelBusy else { return }
        cancelSwitch.set()
        Shell.cancel(group: GitSync.networkCancelGroup)
    }

    /// Starts a run that „Abbrechen“ can stop; `endCancellable` ends it (also lets git calls start again).
    private func beginCancellable() {
        cancelSwitch.reset()
        Shell.resetCancel(group: GitSync.networkCancelGroup)
        canCancelBusy = true
    }

    private func endCancellable() {
        canCancelBusy = false
        Shell.resetCancel(group: GitSync.networkCancelGroup)
    }

    /// The toast after „Abbrechen“: how many projects were done before (`done`), of how many (`all`).
    nonisolated static func cancelledText(done: Int, all: Int) -> String {
        "Abgebrochen – \(done) von \(all) \(all == 1 ? "Projekt" : "Projekten") bearbeitet."
    }

    /// Like `rb sync`: fetches every project (or one), fast-forwards it and refreshes its `.relaybox/backlog.md`.
    func syncProjects(projectName: String? = nil) async {
        guard let cfg = config, let pool, busyMessage == nil else { return }
        // before the first read the project list is empty: „0/0 Projekte aktuell“ would be a false success
        guard poolLoadedOnce else {
            showToast(Self.poolStillLoadingMessage)
            return
        }
        let targets = projectName.flatMap { n in projects.filter { $0.name == n } } ?? projects
        busyMessage = "Hole Stand …"
        beginCancellable()
        defer {
            busyMessage = nil
            endCancellable()
        }
        let stop = cancelSwitch
        let allProjects = projectName == nil
        let (merged, results, cleanups, backlogs) = await Task.detached {
            // like `rb sync`; in an older-format pool saving throws `legacyPool` – then skip quietly
            let merged = (try? pool.mergeProjectConflictCopies()) ?? []
            var results: [GitSync.SyncResult] = []
            var backlogs: [ProjectBacklogResult] = []
            for p in targets {
                if stop.isOn { break }
                let res = GitSync.sync(project: p, projectsDir: cfg.projectsDir, machine: cfg.machineName)
                results.append(res)
                if res.issue == .cancelled { break }
                // like `rb sync`: a shared backlog is fetched when it isn't here yet, else carried – right after the
                // same server didn't answer for the code it says so without waiting a second time
                if res.issue == .unreachable, let offline = SharedBacklog.unreachableResult(project: p.name, pool: pool) {
                    backlogs.append(ProjectBacklogResult(project: p.name, result: offline))
                } else if !stop.isOn, let backlog = SharedBacklog.bringUpToDate(
                    project: p.name, pool: pool, projectFolder: Self.gitFolder(p, projectsDir: cfg.projectsDir)) {
                    backlogs.append(ProjectBacklogResult(project: p.name, result: backlog))
                }
                // like `rb sync` (blocked while a file lies only online; private projects only – a shared backlog
                // renumbers only what isn't carried yet, `SharedBacklog.renumber`)
                _ = try? pool.renumberDuplicates(project: p.name)
                pool.syncBacklogFile(project: p, projectsDir: cfg.projectsDir)
            }
            // like `rb sync` over all projects: folders of projects archived elsewhere go to the trash once all is saved
            let cleanups = allProjects && !stop.isOn ? ProjectArchive.system(config: cfg).cleanUpLeftoverFolders() : []
            return (merged, results, cleanups, backlogs)
        }.value
        reload()
        refreshBacklogStatuses()
        let cleanupLines = cleanups.map(\.line)
        let mergedLine = (merged.isEmpty ? "" : "\n" + TaskPool.projectConflictMergedMessage(merged))
            + cleanupLines.map { "\n" + $0 }.joined() + backlogLines(backlogs)
        // parked work that differs comes back as ok, but the user has to know about it
        let problems = results.filter { (!$0.ok || $0.issue != .none) && $0.issue != .cancelled }
        let current = results.count - problems.count
        if cancelSwitch.isOn {
            let done = results.filter { $0.issue != .cancelled }.count
            showToast(Self.cancelledText(done: done, all: targets.count) + mergedLine, action: backlogToastAction(backlogs))
            // only projects that had a problem before „Abbrechen“
            if !problems.isEmpty {
                syncReport = SyncReport(
                    title: "Stand holen: \(problems.count == 1 ? "1 Projekt braucht" : "\(problems.count) Projekte brauchen") dich",
                    lines: problems.map(Self.appLine),
                    parkTargets: problems.filter { $0.issue == .dirty }.map(\.project)
                )
            }
        } else if problems.isEmpty {
            showToast("Stand geholt: \(current)/\(results.count) Projekte aktuell.\(mergedLine)", action: backlogToastAction(backlogs))
        } else {
            showToast("Stand geholt: \(current)/\(results.count) aktuell – \(problems.count) mit Hinweis.\(mergedLine)",
                      action: backlogToastAction(backlogs))
            syncReport = SyncReport(
                title: "Stand holen: \(problems.count == 1 ? "1 Projekt braucht" : "\(problems.count) Projekte brauchen") dich",
                lines: problems.map(Self.appLine),
                parkTargets: problems.filter { $0.issue == .dirty }.map(\.project)
            )
        }
    }

    /// Like `rb park`: saves open work of every project that is cloned on this Mac (others are skipped).
    func parkProjects(projectName: String? = nil) async {
        guard let cfg = config, busyMessage == nil else { return }
        guard poolLoadedOnce else {
            showToast(Self.poolStillLoadingMessage)
            return
        }
        let all = projectName.flatMap { n in projects.filter { $0.name == n } } ?? projects
        let targets = all.filter { FileManager.default.fileExists(atPath: $0.localPath(projectsDir: cfg.projectsDir)) }
        let skipped = all.count - targets.count
        busyMessage = "Sichere Stand …"
        beginCancellable()
        defer {
            busyMessage = nil
            endCancellable()
        }
        let stop = cancelSwitch
        let (results, backlogs) = await Task.detached {
            var results: [GitSync.SyncResult] = []
            for p in targets {
                if stop.isOn { break }
                let res = GitSync.park(project: p, projectsDir: cfg.projectsDir, machine: cfg.machineName)
                results.append(res)
                if res.issue == .cancelled { break }
            }
            // like `rb park`: what waits in shared backlogs goes along – also for projects not cloned here
            var backlogs: [ProjectBacklogResult] = []
            let pool = TaskPool(config: cfg)
            for p in all where !stop.isOn {
                let status = SharedBacklog.status(project: p.name, pool: pool)
                guard status.isShared, status.issue == nil, status.pending > 0 else { continue }
                let result = SharedBacklog.sync(project: p.name, in: SharedBacklog.copyDir(project: p.name, stateDir: pool.stateDir),
                                                branch: status.branch, pool: pool,
                                                projectFolder: Self.gitFolder(p, projectsDir: cfg.projectsDir))
                pool.syncBacklogFile(project: p, projectsDir: cfg.projectsDir)
                backlogs.append(ProjectBacklogResult(project: p.name, result: result))
            }
            return (results, backlogs)
        }.value
        reload()
        refreshBacklogStatuses()
        let failed = results.filter { !$0.ok && $0.issue != .cancelled }
        let notHere = skipped > 0 ? " (\(skipped) liegen auf diesem Mac nicht vor)" : ""
        if cancelSwitch.isOn {
            let done = results.filter { $0.issue != .cancelled }.count
            showToast(Self.cancelledText(done: done, all: targets.count) + backlogLines(backlogs),
                      action: backlogToastAction(backlogs))
        } else {
            showToast("Stand gesichert: \(results.count - failed.count)/\(results.count) Projekte\(notHere)."
                      + backlogLines(backlogs), action: backlogToastAction(backlogs))
        }
        if !failed.isEmpty {
            syncReport = SyncReport(title: "Stand sichern: \(failed.count == 1 ? "1 Projekt" : "\(failed.count) Projekte") nicht gesichert", lines: failed.map(Self.appLine))
        }
    }

    // MARK: - Shared backlog (RF-26)

    /// One project's outcome of fetching or carrying its shared backlog.
    struct ProjectBacklogResult: Sendable {
        var project: String
        var result: BacklogSyncResult
    }

    /// What the background learned about one project's backlog (`refreshBacklogStatuses`).
    private struct BacklogLook: Sendable {
        var project: String
        var status: BacklogStatus?
        var offered: Bool
        var onGitHub: Bool
    }

    /// The app may talk to a git server on its own (fetch at the start and on „Neu einlesen“, carry after a change):
    /// never under XCTest and never in a Debug build on a test pool (`RELAYBOX_POOL`).
    nonisolated static func carriesOnItsOwn(environment: [String: String]) -> Bool {
        if environment["XCTestConfigurationFilePath"] != nil { return false }
        #if DEBUG
        if environment["RELAYBOX_POOL"] != nil { return false }
        #endif
        return true
    }

    private var carriesOnItsOwn: Bool { Self.carriesOnItsOwn(environment: ProcessInfo.processInfo.environment) }

    /// The project's backlog lies in its repository.
    func isSharedBacklog(_ project: String) -> Bool { backlogStatuses[project]?.isShared == true }

    /// Changes in the project's shared backlog not carried yet.
    func pendingBacklogChanges(of project: String) -> Int { backlogStatuses[project]?.pending ?? 0 }

    /// The item lies in a shared backlog and isn't carried yet (its number may still change).
    func isWaiting(_ item: WorkItem) -> Bool {
        backlogStatuses[item.project ?? ""]?.pendingItemIDs.contains(item.id) == true
    }

    /// The project's folder on this Mac when it is a git project there (its git settings serve the backlog copy).
    nonisolated static func gitFolder(_ project: ProjectEntry, projectsDir: String) -> URL? {
        let path = project.localPath(projectsDir: projectsDir)
        guard !project.hasUnsafePath, GitSync.isGitProject(at: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private var backlogRefreshGeneration = 0

    /// Looks in the background where every backlog lies (local git only, no network): shared ones with what waits,
    /// private ones whether their repository offers a shared one, and which projects are on github.com. `only`: just
    /// these projects (after a change).
    func refreshBacklogStatuses(only names: Set<String>? = nil) {
        guard let cfg = config else {
            backlogStatuses = [:]
            offeredBacklogs = []
            gitHubProjects = []
            return
        }
        let targets = names.map { wanted in projects.filter { wanted.contains($0.name) } } ?? projects
        backlogRefreshGeneration += 1
        let generation = backlogRefreshGeneration
        let whole = names == nil
        Task {
            let looks = await Task.detached { () -> [BacklogLook] in
                let pool = TaskPool(config: cfg)
                return targets.map { project in
                    let folder = Self.gitFolder(project, projectsDir: cfg.projectsDir)
                    let onGitHub = GitHubSlug.parse(remote: project.remote) != nil
                        || folder.map { ProjectArchive.originSlug(in: $0.path) != nil } == true
                    guard SharedBacklog.isShared(project: project.name, pool: pool) else {
                        let offered = folder.map { SharedBacklog.isOffered(inProjectFolder: $0) } ?? false
                        return BacklogLook(project: project.name, status: nil, offered: offered, onGitHub: onGitHub)
                    }
                    return BacklogLook(project: project.name, status: SharedBacklog.status(project: project.name, pool: pool),
                                       offered: false, onGitHub: onGitHub)
                }
            }.value
            // a newer look at all projects started meanwhile: its result wins (a look at single projects always lands)
            if whole, generation != backlogRefreshGeneration { return }
            var statuses = whole ? [:] : backlogStatuses
            var offered = whole ? [] : offeredBacklogs
            var gitHub = whole ? [] : gitHubProjects
            for look in looks {
                statuses[look.project] = look.status
                if look.offered { offered.insert(look.project) } else { offered.remove(look.project) }
                if look.onGitHub { gitHub.insert(look.project) } else { gitHub.remove(look.project) }
            }
            backlogStatuses = statuses
            offeredBacklogs = offered
            gitHubProjects = gitHub
            #if DEBUG
            DebugStart.overrideBacklog(&backlogStatuses, store: self)
            #endif
        }
    }

    /// The shared backlog was fetched once since the start (the first read of the pool triggers it).
    private var fetchedBacklogsOnce = false

    /// „Neu einlesen“: reads the pool and the projects again, then fetches every shared backlog in the background.
    func reloadAndFetch() {
        let read = reload()
        Task {
            await read?.value
            fetchSharedBacklogs()
        }
    }

    /// Fetches every shared backlog in the background (the start, „Neu einlesen“) – the window stays usable; what
    /// came in shows on the boards, a problem as a toast.
    func fetchSharedBacklogs() {
        guard carriesOnItsOwn, config != nil, !projects.isEmpty else { return }
        let targets = projects
        Task { await carryInBackground(targets, fetching: true) }
    }

    /// After writing into the pool: the marks „wartet“ follow at once, and a shared backlog is carried 2 s after the
    /// last change (in the background).
    func backlogChanged(_ names: [String?]) {
        let shared = Set(names.compactMap { $0 }.filter { isSharedBacklog($0) })
        guard !shared.isEmpty else { return }
        refreshBacklogStatuses(only: shared)
        guard carriesOnItsOwn else { return }
        for name in shared { scheduleCarry(name) }
    }

    private func scheduleCarry(_ name: String) {
        backlogChangeGeneration[name, default: 0] += 1
        let generation = backlogChangeGeneration[name]
        Task {
            try? await Task.sleep(for: .seconds(2))
            // a newer change carries this one along
            guard backlogChangeGeneration[name] == generation else { return }
            // „Stand holen“ runs or the project is being carried: try again in a moment
            guard busyMessage == nil, !backlogCarrying.contains(name) else {
                scheduleCarry(name)
                return
            }
            guard let entry = projects.first(where: { $0.name == name }) else { return }
            await carryInBackground([entry], fetching: false)
        }
    }

    /// Fetches (`fetching`) or carries what waits in the shared backlogs of `targets` off the main thread. What keeps
    /// one from being fetched here (not fetched yet, a copy of another repository …) is said without the server.
    private func carryInBackground(_ targets: [ProjectEntry], fetching: Bool) async {
        guard let cfg = config else { return }
        let names = targets.map(\.name)
        backlogCarrying.formUnion(names)
        let results = await Task.detached { () -> [ProjectBacklogResult] in
            let pool = TaskPool(config: cfg)
            var out: [ProjectBacklogResult] = []
            for project in targets where SharedBacklog.isShared(project: project.name, pool: pool) {
                let folder = Self.gitFolder(project, projectsDir: cfg.projectsDir)
                if fetching {
                    // a copy that isn't here yet is fetched; a copy of another repository says so without the server
                    if let result = SharedBacklog.bringUpToDate(project: project.name, pool: pool, projectFolder: folder) {
                        pool.syncBacklogFile(project: project, projectsDir: cfg.projectsDir)
                        out.append(ProjectBacklogResult(project: project.name, result: result))
                    }
                    continue
                }
                let status = SharedBacklog.status(project: project.name, pool: pool)
                if status.issue != nil || status.pending == 0 { continue }
                let result = SharedBacklog.sync(project: project.name,
                                                in: SharedBacklog.copyDir(project: project.name, stateDir: pool.stateDir),
                                                branch: status.branch, pool: pool, projectFolder: folder)
                pool.syncBacklogFile(project: project, projectsDir: cfg.projectsDir)
                out.append(ProjectBacklogResult(project: project.name, result: result))
            }
            return out
        }.value
        backlogCarrying.subtract(names)
        afterCarrying(results)
    }

    /// What follows fetching or carrying: the marks, the boards (when something came in or got a new number), the
    /// toast.
    private func afterCarrying(_ results: [ProjectBacklogResult]) {
        guard !results.isEmpty else { return }
        refreshBacklogStatuses(only: Set(results.map(\.project)))
        let changed = results.filter { $0.result.received > 0 || !$0.result.renumbered.isEmpty }.map(\.project)
        if !changed.isEmpty { reloadItems(of: Set(changed.map { Optional($0) })) }
        showBacklogToast(results)
    }

    /// The toast after fetching or carrying (`appMessage`, column „App“ of the plan's table): problems, and a success
    /// only when something came in or went out. With the button that helps (login, restore, reconnect).
    func showBacklogToast(_ results: [ProjectBacklogResult]) {
        let lines = Self.backlogToastLines(results)
        guard !lines.isEmpty else { return }
        showToast(lines.joined(separator: "\n"), action: backlogToastAction(results))
    }

    /// The lines about shared backlogs worth saying, for the end of another toast („Stand geholt …“).
    private func backlogLines(_ results: [ProjectBacklogResult]) -> String {
        Self.backlogToastLines(results).map { "\n" + $0 }.joined()
    }

    /// The button for the first of `results` that needs one.
    private func backlogToastAction(_ results: [ProjectBacklogResult]) -> ToastAction? {
        results.lazy.filter { BacklogCockpitLine.worthSaying($0.result) }.compactMap { Self.backlogAction($0) }.first
    }

    /// One line per shared backlog worth saying (`BacklogCockpitLine.worthSaying`): the app's sentence, its advice,
    /// renumbered items – with the project in front when the sentence doesn't name it.
    nonisolated static func backlogToastLines(_ results: [ProjectBacklogResult]) -> [String] {
        let said = results.filter { BacklogCockpitLine.worthSaying($0.result) }
        return said.map { entry -> String in
            var text = entry.result.appMessage
            if let hint = entry.result.appHint { text += " " + hint }
            for change in entry.result.renumbered {
                text += " " + SharedBacklog.renumberedMessage(project: entry.project, from: change.from, to: change.to)
            }
            return text.contains(entry.project) ? text : "\(entry.project): \(text)"
        }
    }

    /// The button of a toast about a shared backlog (nil: none).
    nonisolated static func backlogAction(_ entry: ProjectBacklogResult) -> ToastAction? {
        switch entry.result.issue {
        case .needsLogin: .loginBacklog(entry.project)
        case .branchGone: .restoreBacklog(entry.project)
        case .foreignCopy: .reconnectBacklog(entry.project)
        default: nil
        }
    }

    /// „Gemeinsam im Projekt-Repo …“ / „Gemeinsames Backlog verwenden …“: asks the server whether the project has a
    /// shared backlog already, then opens the matching sheet – with nothing of one's own it connects at once (as
    /// `rb projekt backlog <Projekt> gemeinsam` does).
    func askSharedBacklog(_ project: ProjectEntry) async {
        guard let cfg = config, let pool, busyMessage == nil else { return }
        busyMessage = "Frage den Git-Server …"
        beginCancellable()
        let folder = Self.gitFolder(project, projectsDir: cfg.projectsDir)
        let outcome = await inBackground { SharedBacklog.adoptPlan(project: project.name, pool: pool, projectFolder: folder) }
        busyMessage = nil
        endCancellable()
        switch outcome {
        case .failure(let failure):
            showBacklogToast([ProjectBacklogResult(project: project.name, result: failure.result)])
        case .success(let plan):
            if !plan.branchExists {
                backlogSheet = .adopt(plan)
            } else if plan.hasOwnItems {
                backlogSheet = .addOwn(plan)
            } else {
                await adoptBacklog(plan, addOwn: false)
            }
        }
    }

    /// „Gemeinsam führen“ / „Dazulegen“ (`addOwn`) / „Nur verbinden“ in the sheets.
    func adoptBacklog(_ plan: AdoptPlan, addOwn: Bool) async {
        backlogSheet = nil
        guard let cfg = config, let pool, busyMessage == nil else { return }
        busyMessage = plan.branchExists ? "Verbinde das gemeinsame Backlog …" : "Lege das Backlog ins Projekt-Repo …"
        beginCancellable()
        let folder = projects.first { $0.name == plan.project }.flatMap { Self.gitFolder($0, projectsDir: cfg.projectsDir) }
        let result = await inBackground { SharedBacklog.adopt(plan: plan, pool: pool, addOwn: addOwn, projectFolder: folder) }
        busyMessage = nil
        endCancellable()
        reload()
        guard result.ok else {
            showBacklogToast([ProjectBacklogResult(project: plan.project, result: result)])
            return
        }
        if plan.branchExists, plan.hasOwnItems, !addOwn {
            showToast(SharedBacklog.keptAsideAppMessage(items: plan.items, features: plan.features),
                      action: result.backupFolder.map { .showFolder($0) })
        } else {
            showToast(result.appMessage + (plan.branchExists ? " " + SharedBacklog.nameAppNotice : ""))
        }
    }

    /// „Abbrechen“ in the sheets: a copy fetched while asking the server goes again.
    func cancelBacklogSheet() {
        switch backlogSheet {
        case .adopt(let plan)?, .addOwn(let plan)?:
            Task.detached { SharedBacklog.discard(plan) }
        default:
            break
        }
        backlogSheet = nil
    }

    /// „Privat (nur meine Rechner)“: the sheet „wieder privat führen?“ (greyed out while changes wait).
    func askPrivateBacklog(_ project: String) {
        backlogSheet = .leave(project: project, items: items(of: project).count, pending: pendingBacklogChanges(of: project))
    }

    /// „Privat führen“ in the sheet: the shared backlog's state is copied into the pool.
    func leaveBacklog(_ project: String) async {
        backlogSheet = nil
        await backlogAction(project, busy: "Lege das Backlog in den Pool …") { pool, _ in
            SharedBacklog.leave(project: project, pool: pool)
        }
    }

    /// „Neu verbinden“ in its sheet (the copy belongs to another repository).
    func reconnectBacklog(_ project: String) async {
        backlogSheet = nil
        await backlogAction(project, busy: "Verbinde das gemeinsame Backlog neu …") { pool, folder in
            SharedBacklog.reconnect(project: project, pool: pool, projectFolder: folder)
        }
    }

    /// „Wiederherstellen …“ in the toast: the copy goes up as the shared backlog again.
    func restoreBacklog(_ project: String) async {
        await backlogAction(project, busy: "Stelle das gemeinsame Backlog wieder her …") { pool, _ in
            SharedBacklog.restore(project: project, pool: pool)
        }
    }

    /// Runs one switch or repair of a shared backlog in the background with `busy` in the toolbar, then reads again and
    /// says how it went.
    private func backlogAction(_ project: String, busy: String,
                               _ work: @escaping @Sendable (TaskPool, URL?) -> BacklogSyncResult) async {
        guard let cfg = config, let pool, busyMessage == nil else { return }
        busyMessage = busy
        beginCancellable()
        let folder = projects.first { $0.name == project }.flatMap { Self.gitFolder($0, projectsDir: cfg.projectsDir) }
        let result = await inBackground { work(pool, folder) }
        busyMessage = nil
        endCancellable()
        reload()
        if result.ok { showToast(result.appMessage) } else {
            showBacklogToast([ProjectBacklogResult(project: project, result: result)])
        }
    }

    /// „Im Terminal anmelden“: `git ls-remote -- <Adresse>` in the Terminal – git asks for the login there and keeps it.
    func loginForBacklog(_ project: String) {
        guard let cfg = config, let entry = projects.first(where: { $0.name == project }) else { return }
        let remote = SharedBacklog.address(projectFolder: Self.gitFolder(entry, projectsDir: cfg.projectsDir), entry: entry)
        guard !remote.isEmpty else { return }
        runInTerminal("git ls-remote -- \(TerminalLaunch.shellQuote(remote))")
    }

    // MARK: - Doku (like `rb doku`, RF-96)

    /// The project's folder on this Mac, when it is there and its path may be used (like `rb doku`).
    nonisolated static func docFolder(_ project: ProjectEntry, projectsDir: String) -> URL? {
        guard !project.hasUnsafePath else { return nil }
        let path = project.localPath(projectsDir: projectsDir)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// What the inspector shows about `item`'s documentation: its state (file in the project folder and notes), the file,
    /// the item's feature with its documentation, and why the project's documentation settings can't be read. Read in
    /// the background (`doku.json` and the features lie in the pool). Nil: the item belongs to no project of the list.
    func docLook(for item: WorkItem) async -> DocLook? {
        guard let pool, let cfg = config, let name = item.project,
              let entry = projects.first(where: { $0.name == name }) else { return nil }
        var look = await inBackground { () -> DocLook in
            let dir = Self.docFolder(entry, projectsDir: cfg.projectsDir)
            var settings: DocSettings?
            var problem: String?
            do {
                settings = try pool.loadDocSettings(project: name)
            } catch TaskPool.PoolError.invalidDocFolder {
                problem = DocAppText.storedFolderInvalidHere
            } catch {
                problem = DocAppText.settingsUnreadable(error.localizedDescription)
            }
            // a folder that can't be used is never read as `docs`: then only the notes tell
            let state = DocOverview.state(of: item, projectDir: settings == nil ? nil : dir, settings: settings ?? DocSettings())
            var file: URL?
            if let dir, case .written(let path, _) = state { file = dir.appendingPathComponent(path) }
            if let dir, case .outdated(let path, _) = state { file = dir.appendingPathComponent(path) }
            var feature: DocLook.FeatureLook?
            if let id = item.featureID, let found = pool.loadFeatures(project: name).first(where: { $0.id == id && !$0.isDiscarded }) {
                let featureFile = dir.flatMap { dir in
                    settings.flatMap { DocPaths.existing(id: found.id, kind: .feature, projectDir: dir, settings: $0) }
                }
                feature = DocLook.FeatureLook(tag: found.tag, title: found.title, file: featureFile)
            }
            return DocLook(state: state, file: file, documentable: DocOverview.isDocumentable(item), feature: feature,
                           problem: problem, folder: settings?.folder ?? DocPaths.defaultFolder)
        }
        #if DEBUG
        DebugStart.overrideDoc(&look, item: item, projectDir: Self.docFolder(entry, projectsDir: cfg.projectsDir))
        #endif
        return look
    }

    /// Opens a documentation file with the program for Markdown files; says so when that didn't work.
    func openDoc(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path), NSWorkspace.shared.open(url) else {
            showToast(DocAppText.cannotOpen)
            return
        }
    }

    /// The sheet „Doku …“: the folder stored for the project (for everyone) – or why it can't be read.
    func docFolderSetting(project: String) async -> (folder: String, problem: String?, readable: Bool) {
        guard let pool else { return (DocPaths.defaultFolder, nil, false) }
        return await inBackground {
            do {
                return (try pool.loadDocSettings(project: project).folder, nil, true)
            } catch TaskPool.PoolError.invalidDocFolder {
                // a new folder can be entered over it
                return (DocPaths.defaultFolder, DocAppText.storedFolderInvalid, true)
            } catch {
                return (DocPaths.defaultFolder, DocAppText.settingsUnreadable(error.localizedDescription), false)
            }
        }
    }

    /// Like `rb doku ordner <Ordner>`: enters the documentation folder of `project` (`doku.json`, for everyone working on
    /// it). Returns the sentence for the sheet: saved (and whether documentation stays in the old folder), or why not.
    func saveDocFolder(_ folder: String, project: String) async -> ActionResult? {
        guard let pool, let cfg = config, let entry = projects.first(where: { $0.name == project }) else { return nil }
        if let sentence = DocPaths.folderProblem(folder) { return ActionResult(ok: false, text: sentence) }
        let outcome = await inBackground { () -> Result<(folder: String, old: String?), Error> in
            Result {
                let before = try? pool.loadDocSettings(project: project)
                try pool.saveDocFolder(folder, project: project)
                let now = DocPaths.normalizedFolder(folder)
                var old: String?
                if let before, before.folder != now, let dir = Self.docFolder(entry, projectsDir: cfg.projectsDir),
                   DocOverview.hasAnyDoc(projectDir: dir, settings: before) {
                    old = before.folder
                }
                return (now, old)
            }
        }
        backlogChanged([project])
        switch outcome {
        case .success(let saved):
            return ActionResult(ok: true, text: DocAppText.savedFolder(folder: saved.folder, oldFolderWithDocs: saved.old))
        case .failure(let error):
            if case TaskPool.PoolError.invalidDocFolder(let sentence) = error { return ActionResult(ok: false, text: sentence) }
            return ActionResult(ok: false, text: Self.saveFailed("Konnte den Doku-Ordner nicht speichern", error,
                                                                 suffix: " – ist der Pool-Ordner erreichbar?"))
        }
    }

    /// Like `rb doku wann <fragen|immer|nie>`: when `rb pruefen` writes the documentation after a passed review – for
    /// this person only (`organize.json › dokuWann`). The app itself never starts a documentation run. Returns why it
    /// wasn't saved.
    func setDocWhen(_ when: DocSettings.When, project: String) async -> String? {
        guard let pool else { return nil }
        let outcome = await inBackground { Result { try pool.setDocWhen(when, project: project) } }
        reloadItems(of: [], organization: true)
        return settingsOutcome(outcome, inSettings: false)
    }

    // MARK: - Terminal / `rb` Launcher (1:1 CLI Parity)

    func rbBinaryPath() -> String {
        if let bundled = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("rb").path,
           FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        let localBin = URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/bin/rb").path
        if FileManager.default.isExecutableFile(atPath: localBin) { return localBin }
        return "rb"
    }

    func runRB(project: ProjectEntry, args: [String]) {
        guard let cfg = config else { return }
        let folder = project.localPath(projectsDir: cfg.projectsDir)
        guard FileManager.default.fileExists(atPath: folder) else {
            showToast("„\(project.name)“ liegt auf diesem Mac nicht vor – erst „Stand holen“.")
            return
        }
        runInTerminal(TerminalLaunch.commandLine(rbPath: rbBinaryPath(), folder: folder, project: project.name, args: args))
    }

    /// The installed programs that run `.command` files, Terminal first: macOS is asked which programs open such a
    /// file (an empty one in the temp folder, deleted again); text programs that only show it are left out.
    nonisolated static func findTerminalChoices() -> [TerminalChoice] {
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-probe-\(UUID().uuidString).command")
        guard FileManager.default.createFile(atPath: probe.path, contents: Data()) else { return [] }
        defer { try? FileManager.default.removeItem(at: probe) }
        var choices: [TerminalChoice] = []
        for url in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                  !choices.contains(where: { $0.bundleID == id }) else { continue }
            let types = (bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]]) ?? []
            guard id == appleTerminalID || TerminalLaunch.runsCommandFiles(documentTypes: types) else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            choices.append(TerminalChoice(name: name, bundleID: id, url: url))
        }
        if !choices.contains(where: { $0.bundleID == appleTerminalID }),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appleTerminalID) {
            choices.append(TerminalChoice(name: "Terminal", bundleID: appleTerminalID, url: url))
        }
        return choices.sorted { a, b in a.bundleID == appleTerminalID && b.bundleID != appleTerminalID }
    }

    /// The program chosen under „Sitzungen öffnen in“, when it isn't Terminal and is still installed (nil: Terminal).
    private func chosenOtherTerminal() -> (name: String, url: URL)? {
        guard let id = UserDefaults.standard.string(forKey: Self.terminalAppKey), id != Self.appleTerminalID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let name = terminalChoices.first { $0.bundleID == id }?.name ?? url.deletingPathExtension().lastPathComponent
        return (name, url)
    }

    /// Runs a fixed command line in a new terminal window (e.g. the login of the GitHub CLI). In Terminal through
    /// Apple Events, otherwise a `.command` file; in another program chosen in the settings through a `.command` file
    /// opened with it. If that fails: a `.command` file in the default program, as a last resort the clipboard.
    func runInTerminal(_ cmd: String) {
        let other = chosenOtherTerminal()
        #if DEBUG
        if DebugStart.logsTerminalCommands {
            if let other { DebugStart.logTerminalProgram(other.name) }
            DebugStart.logTerminalCommand(cmd)
            return
        }
        #endif
        Task {
            if let other {
                if await openCommandFile(cmd, with: other.url) { return }
            } else {
                let script = TerminalLaunch.appleScript(running: cmd)
                let result = await Task.detached {
                    Shell.run(executable: "/usr/bin/osascript", arguments: ["-e", script])
                }.value
                if result.ok { return }
            }
            // Apple Events refused (e.g. no automation permission), Terminal or the chosen program missing: open a
            // .command file in the default program, which needs no Apple Events; as a last resort hand the command
            // over via the clipboard.
            if await openCommandFile(cmd) { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(cmd, forType: .string)
            showToast("Terminal ließ sich nicht öffnen – der Befehl liegt in der Zwischenablage.")
        }
    }

    /// Opens `cmd` through a self-deleting `.command` file: with `app`, otherwise in the default program for such files.
    private func openCommandFile(_ cmd: String, with app: URL? = nil) async -> Bool {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-\(UUID().uuidString).command")
        do {
            try TerminalLaunch.commandFile(running: cmd).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        let opened: Bool
        if let app {
            opened = await withCheckedContinuation { done in
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { running, error in
                    done.resume(returning: running != nil && error == nil)
                }
            }
        } else {
            opened = NSWorkspace.shared.open(url)
        }
        if !opened {
            // no program took the file: it never ran (and so never deleted itself)
            try? FileManager.default.removeItem(at: url)
        }
        return opened
    }

    /// Links `~/.local/bin/rb` to the `rb` inside this app; the settings show the result under the button.
    @discardableResult
    func installCLISymlink() -> ActionResult {
        let binDir = URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/bin")
        let target = binDir.appendingPathComponent("rb")
        let found = rbBinaryPath()
        guard PathRules.isAbsolute(found) else {
            return ActionResult(ok: false, text: "In dieser App fehlt der eingebettete Terminal-Befehl „rb“ – bitte Relaybox neu installieren.")
        }
        let exe = URL(fileURLWithPath: found).resolvingSymlinksInPath().path
        // never replace the link with a link to itself (rbBinaryPath falls back to ~/.local/bin/rb)
        if FileManager.default.fileExists(atPath: target.path), target.resolvingSymlinksInPath().path == exe {
            return ActionResult(ok: true, text: "Der Terminal-Befehl „rb“ war schon eingerichtet.")
        }
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil { try FileManager.default.removeItem(at: target) }
            try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: exe)
            return ActionResult(ok: true, text: "Der Terminal-Befehl „rb“ ist eingerichtet (~/.local/bin/rb).")
        } catch {
            return .failed(error)
        }
    }

    /// Asks GitHub for the newest release (`GitHubUpdater.check`); `updateCheck` holds the answer, `availableUpdate`
    /// the newer release for the hint in the window and the menu bar.
    func checkForUpdates() async {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        #if DEBUG
        // a Debug start value answers instead of GitHub (`DebugStart`)
        let result: GitHubUpdater.CheckResult
        if let simulated = await DebugStart.updateAnswer() {
            result = simulated
        } else {
            result = await GitHubUpdater.check(currentVersion: Self.appVersion)
        }
        #else
        let result = await GitHubUpdater.check(currentVersion: Self.appVersion)
        #endif
        updateCheck = result
        switch result {
        case .available(let info): availableUpdate = info
        case .upToDate: availableUpdate = nil
        // GitHub didn't answer: a newer release found before stays offered
        case .failed: break
        }
    }

    private var toastGeneration = 0

    /// How long a toast stays: at least 3.5 s, 0.06 s more for every character over 40, at most 10 s – long texts
    /// (error messages up to about 120 characters) can be read to the end.
    static func toastDuration(for text: String) -> Double {
        min(10, 3.5 + Double(max(0, text.count - 40)) * 0.06)
    }

    /// Shows `msg` at the bottom of the main window and has VoiceOver say it; `action` adds a button (e.g.
    /// „Widerrufen“) for as long. `seconds` given: that long, otherwise by length (`toastDuration`).
    func showToast(_ msg: String, seconds: Double? = nil, action: ToastAction? = nil) {
        toastGeneration += 1
        let generation = toastGeneration
        toastMessage = msg
        toastAction = action
        AccessibilityNotification.Announcement(msg).post()
        let duration = seconds ?? Self.toastDuration(for: msg)
        Task {
            try? await Task.sleep(for: .seconds(duration))
            // a newer toast (even with the same text) keeps its own time
            guard generation == toastGeneration else { return }
            toastMessage = nil
            toastAction = nil
        }
    }
}

/// „Abbrechen“ for a loop in the background: set on the main thread, read before every project; under a lock.
final class CancelSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func set() { lock.lock(); on = true; lock.unlock() }
    func reset() { lock.lock(); on = false; lock.unlock() }
    var isOn: Bool { lock.lock(); defer { lock.unlock() }; return on }
}
