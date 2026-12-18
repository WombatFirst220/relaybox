import Foundation
import RelayboxCore
import SwiftUI

/// The Relaybox-Dienst in the app (RF-64): its state is only shown, and only what `rb dienst` / `rb freigeben` write
/// is written – the permission of a project (`dienst.json`) and the notes at an item. The app never starts a build.
/// Without a dienst in the pool and without one allowed in the project nothing of it shows.
extension RelayboxStore {
    /// A question about the dienst that waits for an answer.
    enum DienstQuestion: Identifiable, Equatable {
        /// „Bauen auf „<Dienst>“ erlauben?“
        case allow(project: String, dienst: String)
        /// „Ausliefern auf „<Dienst>“ einschalten?“
        case deploy(project: String, dienst: String)
        /// „Bauen von V-12 abbrechen?“
        case stop(item: WorkItem, dienst: String)

        var id: String {
            switch self {
            case .allow(let p, let d): "allow-\(p)-\(d)"
            case .deploy(let p, let d): "deploy-\(p)-\(d)"
            case .stop(let item, _): "stop-\(item.id)"
            }
        }

        var title: String {
            switch self {
            case .allow(_, let d): "Bauen auf „\(d)“ erlauben?"
            case .deploy(_, let d): "Ausliefern auf „\(d)“ einschalten?"
            case .stop(let item, _): "Bauen von \(item.tag) abbrechen?"
            }
        }

        var message: String {
            switch self {
            case .allow: RelayboxStore.dienstAllowExplanation
            case .deploy(_, let d): "Nach jeder bestandenen Prüfung führt „\(d)“ seinen hinterlegten Befehl aus – ohne weitere Rückfrage."
            case .stop(_, let d):
                "„\(d)“ beendet die laufende KI-Sitzung und sichert den Zwischenstand. Das Vorhaben bleibt in „Bauen“; du kannst es danach neu freigeben."
            }
        }

        /// The button that says yes.
        var confirmTitle: String {
            switch self {
            case .allow: "Erlauben"
            case .deploy: "Einschalten"
            case .stop: "Bauen abbrechen"
            }
        }

        /// The button that says no.
        var cancelTitle: String {
            switch self {
            case .stop: "Weiterbauen lassen"
            default: "Abbrechen"
            }
        }
    }

    nonisolated static let dienstAllowExplanation = "Der Relaybox-Dienst baut freigegebene Vorhaben selbstständig auf seinem Server und legt das Ergebnis als Vorschlag zum Übernehmen ab. Auf dem Server muss das Projekt ebenfalls eingetragen sein."
    nonisolated static let dienstDeployHelp = "Führt den Befehl aus, der auf dem Server für dieses Projekt hinterlegt ist – vom noch nicht übernommenen Stand."
    /// The choice „Standard“ of „Bauen mit“ / „Prüfen mit“ / „Dokumentieren mit“ (the tag: no AI entered for the dienst).
    nonisolated static let dienstDefaultTag = DienstChoice.defaultWord

    /// A dienst left a sign of life in the pool.
    var hasDienst: Bool { !dienstStatuses.isEmpty }

    /// The dienste the project menu offers for `project`: those with a sign of life in the pool and those `dienst.json`
    /// allows (a dienst without a pool – RF-66 – never writes a sign of life). Empty: no menu.
    func menuDienste(in project: String) -> [String] {
        let found = dienstStatuses.map(\.name)
        return found + dienstPermission(project).allowedServices.filter { !found.contains($0) }.sorted()
    }

    /// What `project` enters for the dienst (nothing: nothing allowed).
    func dienstPermission(_ project: String) -> DienstPermission {
        dienstPermissions[project] ?? DienstPermission()
    }

    /// The dienste `dienst.json` of `project` allows – also one without a pool, which leaves no sign of life (RF-66);
    /// the same list `rb freigeben` and the cockpit use.
    func allowedDienste(in project: String) -> [String] {
        dienstPermission(project).allowedServices
    }

    /// `item` as the dienst state reads it – in the Debug build with the notes of `RELAYBOX_DEBUG_DIENST`.
    func dienstItem(_ item: WorkItem) -> WorkItem {
        #if DEBUG
        if let extra = DebugStart.dienstNotes(for: item, store: self) {
            var marked = item
            marked.notes += extra
            return marked
        }
        #endif
        return item
    }

    /// What the dienst does with `item`.
    func dienstState(_ item: WorkItem) -> DienstState {
        DienstState.of(dienstItem(item))
    }

    /// „„bauserver“ meldet sich nicht mehr (zuletzt 20:15).“ for every dienst allowed in `project` that stopped
    /// reporting (one that never reported says nothing here).
    func silentDienstNotices(in project: String, now: Date = Date()) -> [String] {
        let allowed = Set(allowedDienste(in: project))
        return dienstStatuses.filter { allowed.contains($0.name) && $0.heartbeat != nil }.compactMap { $0.silentNotice(now: now) }
    }

    /// The build AI of `project` when nothing is entered for the dienst (the project's AI roles).
    func projectBuildDrive(_ project: String) -> DriveKind? {
        let drives = drives(for: project)
        return drives.problem(.bauen) == nil ? drives.config.develop : nil
    }

    /// The AIs „Prüfen mit“ offers in `project`: only those of another vendor than the build AI.
    func dienstReviewChoices(_ project: String) -> [DriveKind] {
        DienstChoice.reviewDrives(build: dienstPermission(project).buildDriveKind ?? projectBuildDrive(project))
    }

    /// Reads the dienst statuses and every project's `dienst.json` – in the background; only the newest read is applied.
    /// A project whose file can't be read keeps what was shown.
    func refreshDienst() {
        guard let pool else {
            dienstStatuses = []
            dienstPermissions = [:]
            return
        }
        dienstGeneration += 1
        let generation = dienstGeneration
        let names = projects.map(\.name)
        Task {
            let read = await inBackground { () -> ([DienstStatus], [String: DienstPermission], Set<String>) in
                let statuses = (try? pool.dienstStatuses()) ?? []
                var permissions: [String: DienstPermission] = [:]
                var unreadable: Set<String> = []
                for name in names {
                    if let permission = try? pool.dienstPermission(project: name) {
                        permissions[name] = permission
                    } else {
                        unreadable.insert(name)
                    }
                }
                return (statuses, permissions, unreadable)
            }
            guard generation == dienstGeneration else { return }
            var statuses = read.0
            var permissions = read.1
            for name in read.2 { permissions[name] = dienstPermissions[name] }
            #if DEBUG
            DebugStart.overrideDienst(&statuses, &permissions, store: self)
            #endif
            dienstStatuses = statuses.sorted { $0.name < $1.name }
            dienstPermissions = permissions
        }
    }

    /// Changes `dienst.json` of `project` (read-modify-write in the background, like `rb dienst …`) and says `done`'s
    /// sentence; a `DienstSentence` thrown by `change` is said as it is.
    func changeDienstPermission(_ project: String, _ change: @escaping @Sendable (inout DienstPermission) throws -> String?) {
        guard let pool else { return }
        Task {
            let outcome = await inBackground { () -> Result<String?, Error> in
                var said: String?
                return Result {
                    _ = try pool.updateDienstPermission(project: project) { said = try change(&$0) }
                    return said
                }
            }
            switch outcome {
            case .success(let sentence?): showToast(sentence)
            case .success(nil): break
            case .failure(let error as DienstSentence): showToast(error.sentence)
            case .failure(let error):
                showToast(Self.saveFailed("Konnte die Einstellung des Relaybox-Dienstes nicht speichern", error,
                                          suffix: " – ist der Pool-Ordner erreichbar?"))
            }
            refreshDienst()
        }
    }

    /// The switch „Bauen auf „<Dienst>“ erlauben“: on asks first (`dienstQuestion`), off forbids at once.
    func setDienstAllowed(_ on: Bool, project: String, dienst: String) {
        if on {
            dienstQuestion = .allow(project: project, dienst: dienst)
            return
        }
        let machine = currentMachineName
        changeDienstPermission(project) { permission in
            permission.forbid(dienst, by: machine)
            return "\(project): „\(dienst)“ darf hier nicht mehr bauen."
        }
    }

    /// The switch „Nach bestandener Prüfung ausliefern“: on asks first, off switches off at once.
    func setDienstDeploy(_ on: Bool, project: String, dienst: String) {
        if on {
            dienstQuestion = .deploy(project: project, dienst: dienst)
            return
        }
        changeDienstPermission(project) { permission in
            _ = permission.setDeploy(false, for: dienst)
            return "\(project): „\(dienst)“ liefert nicht mehr aus."
        }
    }

    /// „Bauen mit“ / „Prüfen mit“ / „Dokumentieren mit“: `value` is an AI's short name or `standard` – the same checks as
    /// `rb dienst ki`.
    func setDienstDrive(_ role: DriveRole, to value: String, project: String) {
        let projectBuild = projectBuildDrive(project)
        changeDienstPermission(project) { permission in
            let change = try permission.setDrive(role, to: value, projectBuild: projectBuild).get()
            var text = DienstChoice.driveSaved(project: project, role: role, drive: change.drive)
            if let switched = change.switchedReviewer, let build = change.drive {
                text += " " + DienstChoice.reviewerSwitched(from: switched.old, to: switched.new, build: build)
            }
            return text
        }
    }

    /// „Nach bestandener Prüfung Doku schreiben“ – the same switch as `rb dienst doku an|aus`.
    func setDienstDocument(_ on: Bool, project: String) {
        changeDienstPermission(project) { permission in
            permission.documentEnabled = on
            return DienstChoice.documentSaved(project: project, on: on)
        }
    }

    /// „Ergebnis“: a proposal to take over, or only the branch.
    func setDienstTarget(_ target: DienstPermission.Target, project: String) {
        changeDienstPermission(project) { permission in
            permission.target = target
            return target == .vorschlag ? "\(project): Der Dienst legt einen Vorschlag zum Übernehmen an."
                : "\(project): Der Dienst lädt nur einen Zweig hoch."
        }
    }

    /// The answer „Erlauben“ / „Einschalten“ / „Bauen abbrechen“ to `dienstQuestion`.
    func confirmDienstQuestion(_ question: DienstQuestion) {
        dienstQuestion = nil
        let machine = currentMachineName
        switch question {
        case .allow(let project, let dienst):
            changeDienstPermission(project) { permission in
                guard permission.allow(dienst, by: machine) else { return nil }
                return "\(project): „\(dienst)“ darf hier bauen. Auf dem Server muss das Projekt ebenfalls eingetragen sein."
            }
        case .deploy(let project, let dienst):
            changeDienstPermission(project) { permission in
                guard permission.isAllowed(dienst) else {
                    throw DienstSentence("„\(dienst)“ darf in \(project) nicht bauen – erst das Bauen erlauben.")
                }
                _ = permission.setDeploy(true, for: dienst)
                return "\(project): „\(dienst)“ liefert nach bestandener Prüfung aus."
            }
        case .stop(let item, _):
            applyDienstAction(.stop, to: item)
        }
    }

    /// „Zum Bauen freigeben“ / „Freigabe zurücknehmen“ / „Bauen abbrechen“ (after its question): writes the note at
    /// the item as it is on disk now – checked again there – and says what happened. The stage never changes.
    func applyDienstAction(_ action: DienstItemAction, to item: WorkItem) {
        guard let pool, let cfg = config, let project = item.project else { return }
        let entry = projects.first { $0.name == project }
        let machine = cfg.machineName
        Task {
            let outcome = await inBackground { () -> Result<(item: WorkItem, dienst: String)?, Error> in
                Result {
                    let done = try pool.applyDienstAction(action, id: item.id, project: project, machine: machine)
                    if done != nil, let entry { pool.syncBacklogFile(project: entry, projectsDir: cfg.projectsDir) }
                    return done
                }
            }
            switch outcome {
            case .success(let done?): showToast(DienstActions.doneText(action, tag: done.item.tag, dienst: done.dienst))
            case .success(nil): showToast("\(item.tag) ist nicht mehr im Pool.")
            case .failure(let error as DienstSentence): showToast(error.sentence)
            case .failure(let error): showToast(Self.saveFailed("Konnte \(item.tag) nicht ändern", error))
            }
            reloadItems(of: project)
            backlogChanged([project])
        }
    }
}

/// The questions about the dienst (`RelayboxStore.dienstQuestion`) as an alert on the main window.
struct DienstQuestionAlert: ViewModifier {
    @Environment(RelayboxStore.self) private var store

    func body(content: Content) -> some View {
        content
            .alert(store.dienstQuestion?.title ?? "", isPresented: Binding(
                get: { store.dienstQuestion != nil },
                set: { if !$0 { store.dienstQuestion = nil } }
            ), presenting: store.dienstQuestion) { question in
                switch question {
                case .allow:
                    Button(question.confirmTitle) { store.confirmDienstQuestion(question) }
                        .keyboardShortcut(.defaultAction)
                    Button(question.cancelTitle, role: .cancel) { store.dienstQuestion = nil }
                case .deploy:
                    // Return and Esc both keep things as they are: running a command needs a deliberate click
                    Button(question.confirmTitle) { store.confirmDienstQuestion(question) }
                    Button(question.cancelTitle, role: .cancel) { store.dienstQuestion = nil }
                        .keyboardShortcut(.defaultAction)
                case .stop:
                    Button(question.confirmTitle, role: .destructive) { store.confirmDienstQuestion(question) }
                    Button(question.cancelTitle, role: .cancel) { store.dienstQuestion = nil }
                        .keyboardShortcut(.defaultAction)
                }
            } message: { question in
                Text(question.message)
            }
    }
}
