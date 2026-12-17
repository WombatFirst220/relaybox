import Foundation
import RelayboxCore

/// One build of the dienst for a claimed item (RF-58a/b): prepare the working copy, let the AI build without questions,
/// check the result itself, commit it locally on the branch `relaybox/dienst/<V-Nr>`, then let an AI of another vendor
/// review it and – when the review gives it back – let the building AI rework it (`NACHBESSERN` rounds). Uploading
/// follows (RF-58c); until then a run ends with that local branch and the verdict.
///
/// Every program goes through exchangeable runners – git and the status calls of the CLIs through `DienstPrograms`,
/// the build itself through `aiRun` (`Shell.runLogged`, log `bauen.log`) – so tests use stubs and local bare
/// repositories and never reach a real AI CLI. What happened is written into the run's journal
/// (`DATEN/protokolle/<Projekt>/<Lauf>/lauf.json`); the item gets `[dienst:fehler:<Dienst>] …` when the run can't go on
/// (then the run file in the pool is removed – the run has ended).
///
/// Preparing: one fixed working copy per project (`DATEN/arbeit/<Projekt>`, cloned once), the dienst's identity for
/// commits set locally in it (`GIT_NAME`/`GIT_EMAIL`), `git fetch`, the base is the default branch of `origin`, a new
/// branch `relaybox/dienst/<V-Nr>` (`…-2` when that name is taken locally or on the server). A working copy that isn't
/// clean is rescued first – committed with everything (untracked files too) and uploaded to the dienst's own park ref
/// (`refs/relaybox/<Dienst>/<Zweig>`, never with `--force`); when the server refuses that or can't be reached, the
/// commit stays as the local branch `relaybox/dienst/rettung-<JJJJMMTT-HHMMSS>` and the item is told. Only when not
/// even the local commit works is nothing reset (the run ends). Local rescue branches older than 30 days are removed.
///
/// Building: the AI must be installed, signed in, allowed to build unattended (Copilot never) and its call tried in a
/// real run (`AIRunner.isBuildVerified`) – or `UNBELEGTE_KI="ja"`. The prompt is `BuildPrompt.text(…, unattended: true)`
/// in `AIMode.build` (claude without settings from the repository, with `KOSTEN_MAX_USD`), the AI gets the cleaned
/// environment (no `RELAYBOX_DIENST_*`). Afterwards the dienst checks for itself and never trusts the exit code alone:
/// the folder named in `ORDNER:` must be the working copy, and there must be commits after the base or changed files
/// (those are committed as `<V-Nr>: <Titel>`).
///
/// Reviewing (RF-58b): `ReviewRun` in the working copy (log `pruefen.log`), the reviewer through
/// `ReviewRun.chooseReviewer` among the AIs that are installed and signed in here – wished for is `dienst.json › pruefen`,
/// else the reviewer that applies to the project in the dienst's pool (`TaskPool.drives(project:)`); one of the same
/// vendor as a builder is never taken (another allowed one is). Passed → `[pruefung:ok:…]`, the item stays in „Bauen“.
/// Given back → `[pruefung:zurueck:…]`, then up to `NACHBESSERN` rounds: the building AI gets the reason
/// (`BuildPrompt.text(…, reviewFeedback:)`), its new commit brings a new `[entwickelt-mit:…]` note, and the review runs
/// again; after the last round the run goes on with the verdict „zurückgegeben“. No allowed reviewer ready, or the
/// review gave no verdict → `[ungeprueft] …` and `[dienst:fehler:<Dienst>] …`; the run goes on „ungeprüft“ (no proposal,
/// no deploy – RF-58c/RF-60).
///
/// AIs and models (RF-84, `DienstDrives`): the builder and its model come with the claim (`dienst.json` → the project's
/// AI roles and models in the dienst's pool → all projects → the AI's own default); the reviewer's model follows the
/// reviewer that really runs. Each goes to its AI as an argument of its own; a broken name or one `MODELLE_ERLAUBT`
/// doesn't allow never runs (for the reviewer: „ungeprüft“). Run file and journal name both (`bauModell`,
/// `pruefModell`), the notes carry `(Modell: …)`.
public final class DienstRun: @unchecked Sendable {
    /// The cancel group of the building AI (`Shell.cancel(group:)` ends it with every helper).
    public static let cancelGroup = "rb-dienst-bau"
    /// Every branch of the dienst starts with this (uploads go nowhere else – RF-58c).
    public static let branchPrefix = "relaybox/dienst/"
    /// Local branches holding a rescued intermediate state.
    public static let rescuePrefix = "relaybox/dienst/rettung-"
    /// Rescue branches older than this are removed.
    public static let rescueMaxAge: TimeInterval = 30 * 24 * 3600
    /// The folder of the working copies below `DATEN`.
    public static let workFolderName = "arbeit"

    /// What the AI is started with: program, arguments, working folder, its whole environment, the log and the time
    /// limit; the result as `Shell.runLogged` gives it.
    public typealias AIRun = @Sendable (_ executable: String, _ arguments: [String], _ cwd: String,
                                        _ environment: [String: String], _ log: URL, _ timeout: TimeInterval) -> GitSync.ShellResult

    public static let loggedAIRun: AIRun = { executable, arguments, cwd, environment, log, timeout in
        Shell.runLogged(executable: executable, arguments: arguments, cwd: cwd, environment: environment,
                        replaceEnvironment: true, logURL: log, timeout: timeout, cancelGroup: DienstRun.cancelGroup)
    }

    /// What the review of a run came to.
    public enum Review: Equatable, Sendable {
        /// `[pruefung:ok:<KI>]` – the summary as the reviewer wrote it.
        case passed(reviewer: DriveKind, summary: String)
        /// `[pruefung:zurueck:<KI>]` after the last rework round – the reason as the reviewer wrote it.
        case rejected(reviewer: DriveKind, summary: String)
        /// No verdict counts (`[ungeprueft]`): the sentence of the `[dienst:fehler:<Dienst>]` note.
        case unreviewed(String)
    }

    /// A run that ended with a local commit and a verdict – uploading may follow (RF-58c).
    public struct Built: Equatable, Sendable {
        public var project: String
        public var item: WorkItem
        public var drive: DriveKind
        /// The working copy (`DATEN/arbeit/<Projekt>`).
        public var folder: String
        /// The default branch of `origin` and its commit the build started from.
        public var base: String
        public var baseCommit: String
        /// The local branch with the build (`relaybox/dienst/<V-Nr>`) and its last commit.
        public var branch: String
        public var head: String
        /// What the AI answered (`ORDNER:`, `FERTIG:`, `OFFEN:`).
        public var answer: BuildPrompt.Result
        /// The run file as it is in the pool now (phase `bauen`, the branch).
        public var record: DienstRunRecord
        /// The run's journal folder (`DATEN/protokolle/<Projekt>/<Lauf>`).
        public var journal: URL
        /// The verdict of the review.
        public var review: Review
        /// Rework rounds made after „zurückgegeben“.
        public var rounds: Int
    }

    public enum Outcome: Equatable, Sendable {
        case built(Built)
        /// The run ended; the sentence went to the item as `[dienst:fehler:<Dienst>] …`.
        case failed(String)
    }

    public let name: String
    public let config: DienstConfig
    public let pool: TaskPool
    public let data: URL
    let programs: DienstPrograms
    let clock: () -> Date
    let isShared: (String) -> Bool
    let carry: (String) -> Void
    let aiRun: AIRun
    /// The environment of the dienst itself – the AI gets it without `RELAYBOX_DIENST_*`.
    let environment: [String: String]
    let calendar: Calendar

    public init(name: String, config: DienstConfig, pool: TaskPool, data: URL, programs: DienstPrograms,
                clock: @escaping () -> Date = Date.init, isShared: ((String) -> Bool)? = nil,
                carry: ((String) -> Void)? = nil, aiRun: @escaping AIRun = DienstRun.loggedAIRun,
                environment: [String: String] = ProcessInfo.processInfo.environment, calendar: Calendar = .current) {
        self.name = name
        self.config = config
        self.pool = pool
        self.data = data
        self.programs = programs
        self.clock = clock
        self.isShared = isShared ?? DienstQueue.sharedCheck(pool: pool)
        self.carry = carry ?? DienstQueue.carrier(pool: pool)
        self.aiRun = aiRun
        self.environment = environment
        self.calendar = calendar
    }

    // MARK: The run

    /// Runs the build of `claim` up to the local commit.
    public func run(_ claim: DienstQueue.Claim) -> Outcome {
        let project = claim.project
        let item = claim.item
        var record = claim.record
        let started = clock()
        let runName = record.run ?? DienstQueue.runName(started, tag: item.tag)
        guard let folder = DienstRunJournal.folder(data: data, project: project, run: runName) else {
            return fail("Für diesen Lauf lässt sich kein Protokoll-Ordner anlegen.", claim: claim, journal: nil)
        }
        let journal = DienstRunJournal(folder: folder, entry: DienstRunJournal.Entry(
            lauf: runName, projekt: project, vorhaben: item.id, kennung: item.tag, dienst: name, bauKI: claim.drive.cliSlug,
            bauModell: claim.model?.value, versuch: record.attempt, begonnen: started,
            phase: DienstRunRecord.Phase.vorbereiten.rawValue, schritte: [], notizen: []))

        // checked before anything is cloned: identity for the commits, the AI ready to build
        guard let gitName = config.gitName, let gitEmail = config.gitEmail else {
            return fail("Auf „\(name)“ fehlen Name und E-Mail für Commits (rb-dienst einrichten).", claim: claim, journal: journal)
        }
        let executable: String
        switch readiness(claim.drive) {
        case .failure(let problem): return fail(problem.sentence, claim: claim, journal: journal)
        case .success(let path): executable = path
        }

        journal.begin(DienstRunRecord.Phase.vorbereiten.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.vorbereiten.rawValue
        record.run = runName
        writeRecord(record, project: project)
        let prepared: Prepared
        switch prepare(project: project, item: item, gitName: gitName, gitEmail: gitEmail, journal: journal) {
        case .failure(let problem): return fail(problem.sentence, claim: claim, journal: journal)
        case .success(let value): prepared = value
        }
        if case .localBranch(let branch) = prepared.rescue {
            note(DienstMarker.failed(dienst: name, sentence: "Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem Server "
                + "unter dem lokalen Zweig \(branch) (nicht hochgeladen)."), claim: claim, journal: journal)
        }

        journal.begin(DienstRunRecord.Phase.bauen.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
        record.branch = prepared.branch
        record.heartbeat = clock()
        writeRecord(record, project: project)
        switch build(claim: claim, item: item, executable: executable, prepared: prepared, journal: journal) {
        case .failure(let problem):
            return fail(problem.sentence, claim: claim, journal: journal, cancelled: problem.cancelled)
        case .success(let result):
            journal.finishStep("ok", at: clock())
            journal.update { entry in
                entry.ergebnis = "ok"
                entry.commit = result.head
                entry.ordner = result.answer.folder
                entry.fertig = result.answer.done
                entry.offen = result.answer.open
            }
            return review(claim: claim, executable: executable, prepared: prepared, first: result, record: record,
                          journal: journal)
        }
    }

    // MARK: Reviewing and reworking

    /// Reviews the build, reworks it after „zurückgegeben“ (`NACHBESSERN` rounds) and ends with the verdict.
    func review(claim: DienstQueue.Claim, executable: String, prepared: Prepared, first: BuildResult,
                record startRecord: DienstRunRecord, journal: DienstRunJournal) -> Outcome {
        var record = startRecord
        var result = first
        var round = 0
        // asked once per run: which AIs could review here
        let ready = readyReviewers()

        func finish(_ review: Review) -> Outcome {
            journal.update { entry in
                entry.ergebnis = "ok"
                entry.runde = round
                switch review {
                case .passed: entry.pruefung = "bestanden"
                case .rejected: entry.pruefung = "zurückgegeben"
                case .unreviewed: entry.pruefung = "ungeprüft"
                }
            }
            let current = pool.loadItem(id: claim.item.id, project: claim.project) ?? claim.item
            return .built(Built(project: claim.project, item: current, drive: claim.drive, folder: prepared.folder.path,
                                base: prepared.base, baseCommit: prepared.baseCommit, branch: prepared.branch,
                                head: result.head, answer: result.answer, record: record, journal: journal.folder,
                                review: review, rounds: round))
        }

        /// `[ungeprueft] …` and `[dienst:fehler:<Dienst>] <sentence>` – the run goes on without a verdict.
        func unreviewed(_ sentence: String) -> Outcome {
            journal.finishStep(sentence, at: clock())
            note(Self.unreviewedNote(drive: claim.drive), claim: claim, journal: journal)
            note(DienstMarker.failed(dienst: name, sentence: sentence), claim: claim, journal: journal)
            return finish(.unreviewed(sentence))
        }

        while true {
            let item = pool.loadItem(id: claim.item.id, project: claim.project) ?? claim.item
            let sessions = DriveRules.reviewedSessions(recorded: item.developerSessions,
                                                       session: DeveloperSession(drive: claim.drive, model: claim.model?.value),
                                                       override: nil, configured: claim.drive)
            journal.begin(DienstRunRecord.Phase.pruefen.rawValue, at: clock())
            record.phaseValue = DienstRunRecord.Phase.pruefen.rawValue
            record.round = round
            record.heartbeat = clock()

            let reviewer: DriveKind
            switch chooseReviewer(project: claim.project, sessions: sessions, ready: ready) {
            case .failure(let problem):
                record.reviewDrive = nil
                writeRecord(record, project: claim.project)
                return unreviewed(problem.sentence)
            case .success(let chosen):
                reviewer = chosen
            }
            record.reviewDrive = reviewer.cliSlug
            // the model follows the reviewer that really runs
            let model: ModelName?
            switch reviewModel(project: claim.project, reviewer: reviewer) {
            case .failure(let problem):
                record.reviewModel = nil
                writeRecord(record, project: claim.project)
                return unreviewed(problem.sentence)
            case .success(let chosen):
                model = chosen
            }
            record.reviewModel = model?.value
            writeRecord(record, project: claim.project)
            journal.update {
                $0.pruefKI = reviewer.cliSlug
                $0.pruefModell = model?.value
            }

            var devDrives: [DriveKind] = []
            for s in sessions where !devDrives.contains(s.drive) { devDrives.append(s.drive) }
            let path = ready[reviewer]?.path ?? ""
            let log = round == 0 ? "pruefen" : "pruefen-\(round + 1)"
            let timeout = TimeInterval(config.reviewMinutes * 60)
            var raw: GitSync.ShellResult?
            let report = ReviewRun.run(item: item, folder: prepared.folder.path, reviewer: reviewer, developedWith: devDrives,
                                       model: model, allowCommands: true, isInstalled: { ready[$0] != nil },
                                       runner: { drive, folder, prompt, _, model in
                let arguments = Self.reviewArguments(drive: drive, prompt: prompt, model: model)
                let result = self.aiRun(path, arguments, folder, self.aiEnvironment(), journal.logURL(log), timeout)
                raw = result
                return result
            })
            if raw?.cancelled == true {
                secureIntermediate(in: prepared.folder, branch: prepared.branch, journal: journal)
                return fail("Bauen abgebrochen. Der Zwischenstand ist gesichert.", claim: claim, journal: journal, cancelled: true)
            }

            switch report.outcome {
            case .notRun(let reason):
                return unreviewed(notRunSentence(reviewer, reason, timedOut: raw?.timedOut == true))
            case .passed(let summary):
                if let verdict = ReviewRun.note(for: report.outcome, reviewer: reviewer, model: model, machine: name) {
                    note(verdict.text, claim: claim, journal: journal)
                }
                journal.finishStep("bestanden", at: clock())
                return finish(.passed(reviewer: reviewer, summary: summary))
            case .rejected(let summary):
                if let verdict = ReviewRun.note(for: report.outcome, reviewer: reviewer, model: model, machine: name) {
                    note(verdict.text, claim: claim, journal: journal)
                }
                journal.finishStep("zurückgegeben", at: clock())
                guard round < config.reworkRounds else { return finish(.rejected(reviewer: reviewer, summary: summary)) }

                // rework: the building AI gets the reason; its new commit is reviewed again
                round += 1
                journal.begin(DienstRunRecord.Phase.bauen.rawValue, at: clock())
                record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
                record.round = round
                record.heartbeat = clock()
                writeRecord(record, project: claim.project)
                let fresh = pool.loadItem(id: claim.item.id, project: claim.project) ?? item
                switch build(claim: claim, item: fresh, executable: executable, prepared: prepared, journal: journal,
                             feedback: summary, since: result.head, log: "bauen-\(round + 1)") {
                case .failure(let problem) where problem.unchanged:
                    // nothing new to review: the verdict stands
                    journal.finishStep(problem.sentence, at: clock())
                    return finish(.rejected(reviewer: reviewer, summary: summary))
                case .failure(let problem):
                    return fail(problem.sentence, claim: claim, journal: journal, cancelled: problem.cancelled)
                case .success(let reworked):
                    result = reworked
                    journal.finishStep("ok", at: clock())
                    journal.update { entry in
                        entry.commit = reworked.head
                        entry.ordner = reworked.answer.folder
                        entry.fertig = reworked.answer.done
                        entry.offen = reworked.answer.open
                    }
                    // the new code was built in a session of its own: the cross review counts it
                    note(WorkItem.sessionNote(drive: claim.drive, machine: name, model: claim.model).text, claim: claim,
                         journal: journal)
                }
            }
        }
    }

    /// The AIs that could review here: installed and signed in (Copilot never reviews).
    func readyReviewers() -> [DriveKind: AIRunner.FoundTool] {
        var ready: [DriveKind: AIRunner.FoundTool] = [:]
        for drive in DriveKind.allCases where drive != .copilot {
            guard let program = DienstLoginProgram(rawValue: drive.cliSlug), let path = programs.find(drive.cliSlug),
                  case .loggedIn = program.state(programs: programs) else { continue }
            ready[drive] = AIRunner.FoundTool(path: path, kind: .executable)
        }
        return ready
    }

    /// The reviewer for work built in `sessions`: wished for is `dienst.json › pruefen`, else the reviewer that applies
    /// to the project in the dienst's pool (`DienstDrives.resolve`); one that may not review these sessions or isn't
    /// ready here gives way to another allowed one that is (`ReviewRun.chooseReviewer`). An AI the project names that
    /// this version doesn't know is never replaced silently: the sentence for the item.
    func chooseReviewer(project: String, sessions: [DeveloperSession],
                        ready: [DriveKind: AIRunner.FoundTool]) -> Result<DriveKind, DienstRunProblem> {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        let wished: DriveKind?
        switch DienstDrives.resolve(project: project, permission: permission, poolDrives: pool.drives(project: project)).review {
        case .failure(let problem): return .failure(problem)
        case .success(let kind): wished = kind
        }
        let none = DienstRunProblem("Keine Prüf-KI eines anderen Herstellers einsatzbereit.")
        switch ReviewRun.chooseReviewer(developerSessions: sessions, configured: wished, installed: ready, explicit: nil) {
        case .success(let reviewer): return .success(reviewer)
        case .failure(.notInstalled(_, let others)):
            guard let other = others.first(where: { ready[$0] != nil }) else { return .failure(none) }
            return .success(other)
        case .failure:
            return .failure(none)
        }
    }

    /// The model of the reviewer that runs (`DienstDrives.checkedModel`, role `pruefen`).
    func reviewModel(project: String, reviewer: DriveKind) -> Result<ModelName?, DienstRunProblem> {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        return DienstDrives.checkedModel(role: .pruefen, drive: reviewer, project: project, permission: permission,
                                         poolModels: pool.loadOrganization().models, config: config)
    }

    /// The review call of the dienst: `AIRunner.arguments(…, mode: .answer(allowCommands: true, writableSandbox: true))`
    /// – the reviewer may run the tests, `codex` in a sandbox it may write in – and for `claude` no settings, hooks or
    /// MCP servers from the repository (`--setting-sources user --strict-mcp-config` before `-p`, as in the build).
    static func reviewArguments(drive: DriveKind, prompt: String, model: ModelName?) -> [String] {
        var arguments = AIRunner.arguments(for: drive, prompt: prompt, mode: .answer(allowCommands: true, writableSandbox: true),
                                           model: model)
        if drive == .claude, let p = arguments.firstIndex(of: "-p") {
            arguments.insert(contentsOf: ["--setting-sources", "user", "--strict-mcp-config"], at: p)
        }
        return arguments
    }

    /// `[ungeprueft] Fertig gebaut mit <KI-Label> – wartet auf Zweit-KI-Prüfung` (the same words as `rb start`).
    static func unreviewedNote(drive: DriveKind) -> String {
        "[ungeprueft] Fertig gebaut mit \(drive.label) – wartet auf Zweit-KI-Prüfung"
    }

    /// Why a review gave no verdict, in one sentence for `[dienst:fehler:<Dienst>]`.
    func notRunSentence(_ reviewer: DriveKind, _ reason: ReviewRun.NotRunReason, timedOut: Bool) -> String {
        let label = reviewer.label
        switch reason {
        case .notInstalled:
            return "Nicht geprüft: \(label) ist auf „\(name)“ nicht installiert."
        case .interrupted:
            return "Nicht geprüft: Das Prüfen wurde unterbrochen."
        case .failed(let exitCode, let firstError):
            if timedOut {
                return "Nicht geprüft: Das Prüfen hat länger als \(config.reviewMinutes) Minuten gedauert und wurde beendet."
            }
            var why = firstError.map { TerminalText.line($0).trimmingCharacters(in: .whitespaces) } ?? ""
            while why.hasSuffix(".") { why.removeLast() }
            if why.count > 160 { why = String(why.prefix(159)) + "…" }
            return "Nicht geprüft: \(label) hat das Prüfen mit Code \(exitCode) beendet" + (why.isEmpty ? "." : " (\(why)).")
        case .noFolder:
            return "Nicht geprüft: \(label) hat seinen Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt)."
        case .foreignFolder(let folder):
            let shown = TerminalText.line(folder)
            return "Nicht geprüft: \(label) hat in einem anderen Ordner geprüft (\(shown.count > 200 ? String(shown.prefix(199)) + "…" : shown))."
        case .noVerdict:
            return "Nicht geprüft: \(label) hat kein Ergebnis geliefert (Zeile „ERGEBNIS: OK“ oder „ERGEBNIS: ZURUECK“ fehlt)."
        }
    }

    // MARK: Ready to build?

    /// The path of the AI when it can build here; else the sentence for the item.
    func readiness(_ drive: DriveKind) -> Result<String, DienstRunProblem> {
        func notReady(_ reason: String) -> Result<String, DienstRunProblem> {
            var why = reason.trimmingCharacters(in: .whitespaces)
            while why.hasSuffix(".") { why.removeLast() }
            return .failure(DienstRunProblem("\(drive.label) ist auf „\(name)“ nicht einsatzbereit: \(why)."))
        }
        if let blocked = AIRunner.unattendedBuildProblem(drive) { return notReady(blocked) }
        guard let program = DienstLoginProgram(rawValue: drive.cliSlug), let path = programs.find(drive.cliSlug) else {
            return notReady("nicht installiert")
        }
        if !AIRunner.isBuildVerified(drive), !config.allowUnverifiedAI {
            return notReady("Der Aufruf ohne Rückfragen ist noch nicht im echten Lauf erprobt (freischalten: UNBELEGTE_KI=\"ja\")")
        }
        switch program.state(programs: programs) {
        case .notInstalled: return notReady("nicht installiert")
        case .loggedOut: return notReady("nicht angemeldet (rb-dienst anmelden \(program.rawValue))")
        case .loggedIn: return .success(path)
        }
    }

    // MARK: Preparing

    /// Where an old intermediate state of the working copy went.
    enum Rescue: Equatable {
        /// Uploaded to the dienst's park ref on the server.
        case parked(String)
        /// Kept as a local branch in the working copy (the server refused or wasn't reachable).
        case localBranch(String)
    }

    struct Prepared: Equatable {
        var folder: URL
        var base: String
        var baseCommit: String
        var branch: String
        var rescue: Rescue?
    }

    /// The working copy of `project`.
    public func workFolder(project: String) -> URL? {
        guard PoolPath.isSafeComponent(project) else { return nil }
        return data.appendingPathComponent(Self.workFolderName).appendingPathComponent(project)
    }

    func prepare(project: String, item: WorkItem, gitName: String, gitEmail: String,
                 journal: DienstRunJournal) -> Result<Prepared, DienstRunProblem> {
        guard let entry = pool.loadProjects().first(where: { $0.name == project }) else {
            return .failure(DienstRunProblem("Das Projekt \(project) steht nicht mehr im Pool."))
        }
        let remote = entry.remote.trimmingCharacters(in: .whitespaces)
        guard !remote.isEmpty else { return .failure(DienstRunProblem("Für \(project) ist keine Repo-Adresse eingetragen.")) }
        guard !remote.hasPrefix("-") else { return .failure(DienstRunProblem("Die Repo-Adresse von \(project) ist ungültig.")) }
        guard let folder = workFolder(project: project) else {
            return .failure(DienstRunProblem("Für \(project) lässt sich kein Arbeitsordner anlegen."))
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent(".git").path) {
            let origin = git(["remote", "get-url", "origin"], in: folder)
            if !origin.ok || origin.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != remote {
                let set = git(["remote", origin.ok ? "set-url" : "add", "origin", remote], in: folder)
                guard set.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) lässt sich nicht einrichten", set)) }
            }
        } else {
            if let contents = try? fm.contentsOfDirectory(atPath: folder.path), !contents.isEmpty {
                return .failure(DienstRunProblem("Der Arbeitsordner \(folder.path) ist kein Git-Arbeitsordner."))
            }
            do { try PrivateFiles.makeFolder(folder.deletingLastPathComponent()) } catch {
                return .failure(DienstRunProblem("Der Arbeitsordner lässt sich nicht anlegen: \(error.localizedDescription)"))
            }
            let clone = git(["clone", "-q", "--", remote, folder.path], in: folder.deletingLastPathComponent(), timeout: 600)
            guard clone.ok else { return .failure(gitProblem("Das Repo von \(project) ließ sich nicht holen", clone)) }
        }
        for (key, value) in [("user.name", gitName), ("user.email", gitEmail)] {
            let set = git(["config", "--local", key, value], in: folder)
            guard set.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) lässt sich nicht einrichten", set)) }
        }
        removeOldRescueBranches(in: folder)

        var rescue: Rescue?
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        guard status.ok else {
            return .failure(gitProblem("Der Zustand des Arbeitsordners von \(project) ließ sich nicht prüfen", status))
        }
        if !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch rescueIntermediate(in: folder) {
            case .failure(let problem):
                journal.update { $0.rettung = "fehlgeschlagen: \(problem.sentence)" }
                return .failure(DienstRunProblem("Im Arbeitsordner lag ein alter Zwischenstand, der sich nicht sichern ließ "
                    + "(\(problem.sentence)). Der Arbeitsordner bleibt, wie er ist."))
            case .success(let where_):
                rescue = where_
                journal.update {
                    switch where_ {
                    case .parked(let ref): $0.rettung = ref
                    case .localBranch(let branch): $0.rettung = branch
                    }
                }
            }
        }

        let fetch = git(["fetch", "-q", "origin"], in: folder, timeout: 300)
        guard fetch.ok, !fetch.timedOut else { return .failure(gitProblem("Das Repo von \(project) ließ sich nicht abgleichen", fetch)) }
        guard let base = defaultBranch(in: folder) else {
            return .failure(DienstRunProblem("Der Standardzweig von \(project) ließ sich nicht bestimmen."))
        }
        let baseRev = git(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(base)^{commit}"], in: folder)
        let baseCommit = baseRev.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard baseRev.ok, !baseCommit.isEmpty else {
            return .failure(DienstRunProblem("Der Standardzweig von \(project) ließ sich nicht bestimmen."))
        }
        let branch = freeBranch(for: item, in: folder)
        let checkout = git(["checkout", "-q", "-f", "-B", branch, baseCommit], in: folder)
        guard checkout.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) ließ sich nicht auf den Stand bringen", checkout)) }
        let clean = git(["clean", "-fdq"], in: folder)
        guard clean.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) ließ sich nicht aufräumen", clean)) }
        pool.syncBacklogFile(project: ProjectEntry(name: project, remote: remote),
                             projectsDir: folder.deletingLastPathComponent().path)
        journal.update { entry in
            entry.basis = base
            entry.basisCommit = baseCommit
            entry.zweig = branch
        }
        return .success(Prepared(folder: folder, base: base, baseCommit: baseCommit, branch: branch, rescue: rescue))
    }

    /// The default branch of `origin`: what the server names as its `HEAD`, else what the clone remembers.
    func defaultBranch(in folder: URL) -> String? {
        let remote = git(["ls-remote", "--symref", "origin", "HEAD"], in: folder, timeout: 60)
        if remote.ok, let branch = Self.symrefBranch(remote.stdout) { return branch }
        let local = git(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], in: folder)
        let short = local.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard local.ok, short.hasPrefix("origin/") else { return nil }
        let branch = String(short.dropFirst("origin/".count))
        return branch.isEmpty ? nil : branch
    }

    /// `ref: refs/heads/main\tHEAD` (first line of `git ls-remote --symref origin HEAD`) → `main`.
    static func symrefBranch(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 3, parts[0] == "ref:", parts.last == "HEAD", parts[1].hasPrefix("refs/heads/") else { continue }
            let branch = String(parts[1].dropFirst("refs/heads/".count))
            return branch.isEmpty ? nil : branch
        }
        return nil
    }

    /// The part of a branch name that stands for the item: its tag with every character other than letters, digits,
    /// `-`, `_` and `.` made a `-` (never starting with `.` or `-`).
    static func branchTag(_ tag: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        var out = String(String.UnicodeScalarView(tag.unicodeScalars.map { allowed.contains($0) ? $0 : "-" }))
        while out.hasPrefix(".") || out.hasPrefix("-") { out.removeFirst() }
        while out.hasSuffix(".") { out.removeLast() }
        out = out.replacingOccurrences(of: "..", with: "-")
        return out.isEmpty ? "vorhaben" : out
    }

    /// `relaybox/dienst/<V-Nr>` – or `…-2`, `…-3` … when the name is taken here or on the server (a repeat).
    func freeBranch(for item: WorkItem, in folder: URL) -> String {
        let base = Self.branchPrefix + Self.branchTag(item.tag)
        var candidate = base
        var n = 1
        while exists("refs/heads/\(candidate)", in: folder) || exists("refs/remotes/origin/\(candidate)", in: folder) {
            n += 1
            candidate = "\(base)-\(n)"
        }
        return candidate
    }

    private func exists(_ ref: String, in folder: URL) -> Bool {
        git(["rev-parse", "--verify", "--quiet", ref], in: folder).ok
    }

    // MARK: Rescuing an old intermediate state

    /// Commits everything in the working copy (untracked files too, never the backlog mirror) on the branch it is on,
    /// then uploads it to the dienst's park ref; when the server refuses or can't be reached, keeps it as a local
    /// rescue branch. Fails – and nothing must be reset – only when the commit (or the local branch) can't be made.
    func rescueIntermediate(in folder: URL) -> Result<Rescue, DienstRunProblem> {
        let stage = stageAll(in: folder)
        guard stage.ok else { return .failure(DienstRunProblem(reasonText(stage))) }
        let commit = git(["commit", "-q", "--no-verify", "-m", "relaybox: Stand gesichert (\(name))"], in: folder)
        guard commit.ok else { return .failure(DienstRunProblem(reasonText(commit))) }
        let current = git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder)
        let branch = current.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.ok, !branch.isEmpty {
            let ref = GitSync.parkRef(machine: name, branch: branch)
            let push = git(["push", "-q", "origin", "HEAD:\(ref)"], in: folder, timeout: 120)
            if push.ok, !push.timedOut { return .success(.parked(ref)) }
        }
        let stamp = Self.stampFormatter(calendar).string(from: clock())
        var rescueBranch = Self.rescuePrefix + stamp
        var n = 1
        while exists("refs/heads/\(rescueBranch)", in: folder) {
            n += 1
            rescueBranch = "\(Self.rescuePrefix)\(stamp)-\(n)"
        }
        let made = git(["branch", rescueBranch, "HEAD"], in: folder)
        guard made.ok else { return .failure(DienstRunProblem(reasonText(made))) }
        return .success(.localBranch(rescueBranch))
    }

    /// Removes local rescue branches whose time in the name lies more than 30 days back.
    func removeOldRescueBranches(in folder: URL) {
        let list = git(["for-each-ref", "--format=%(refname:short)", "refs/heads/" + Self.branchPrefix], in: folder)
        guard list.ok else { return }
        let formatter = Self.stampFormatter(calendar)
        let now = clock()
        for line in list.stdout.split(whereSeparator: \.isNewline) {
            let branch = String(line).trimmingCharacters(in: .whitespaces)
            guard branch.hasPrefix(Self.rescuePrefix) else { continue }
            let stamp = String(branch.dropFirst(Self.rescuePrefix.count).prefix(15))
            guard let date = formatter.date(from: stamp), now.timeIntervalSince(date) > Self.rescueMaxAge else { continue }
            _ = git(["branch", "-q", "-D", branch], in: folder)
        }
    }

    /// `JJJJMMTT-HHMMSS` in the server's local time.
    static func stampFormatter(_ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }

    // MARK: Building

    struct BuildResult: Equatable {
        var head: String
        var answer: BuildPrompt.Result
    }

    /// One build (also a rework round): `feedback` is the review's reason for giving it back, `since` the commit the
    /// build must go beyond (default: the base), `log` the name of its log in the run's folder.
    func build(claim: DienstQueue.Claim, item: WorkItem, executable: String, prepared: Prepared, journal: DienstRunJournal,
               feedback: String? = nil, since: String? = nil, log: String = "bauen") -> Result<BuildResult, DienstRunProblem> {
        let drive = claim.drive
        let folder = prepared.folder
        let timeout = TimeInterval(config.buildMinutes * 60)
        let resultFile = journal.folder.appendingPathComponent(log == "bauen" ? "antwort.txt" : "antwort-\(log).txt")
        let prompt = BuildPrompt.text(item: item, unattended: true, reviewFeedback: feedback)
        let arguments = AIRunner.arguments(for: drive, prompt: prompt,
                                           mode: .build(folder: folder.path, timeout: timeout, resultFile: resultFile,
                                                        maxBudgetUSD: config.maxCostUSD),
                                           model: claim.model)
        do { try PrivateFiles.makeFolder(journal.folder) } catch {
            return .failure(DienstRunProblem("Das Protokoll des Laufs lässt sich nicht anlegen: \(error.localizedDescription)"))
        }
        let result = aiRun(executable, arguments, folder.path, aiEnvironment(), journal.logURL(log), timeout)
        let written = drive == .codex ? (try? String(contentsOf: resultFile, encoding: .utf8)) : nil
        let answer = BuildPrompt.parseResult(Self.answerText(drive: drive, stdout: result.stdout, resultFile: written))

        if result.timedOut {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            return .failure(DienstRunProblem("Das Bauen hat länger als \(config.buildMinutes) Minuten gedauert und wurde beendet. "
                + "Der Zwischenstand ist gesichert."))
        }
        if result.cancelled {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            var problem = DienstRunProblem("Bauen abgebrochen. Der Zwischenstand ist gesichert.")
            problem.cancelled = true
            return .failure(problem)
        }
        if drive == .claude, Self.budgetReached(claudeOutput: result.stdout) {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            let amount = config.maxCostUSD.map(Self.amountText) ?? "?"
            return .failure(DienstRunProblem("Die Kostengrenze von \(amount) USD wurde erreicht. Der Zwischenstand ist gesichert."))
        }
        if let reported = answer.folder, !ReviewVerdict.sameFolder(reported, folder.path) {
            let shown = TerminalText.line(reported)
            return .failure(DienstRunProblem("Die KI hat in einem anderen Ordner gearbeitet (\(shown.count > 200 ? String(shown.prefix(199)) + "…" : shown))."))
        }
        if !result.ok {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            return .failure(DienstRunProblem("\(drive.label) hat das Bauen mit Code \(result.exitCode) beendet. Der Zwischenstand ist gesichert."))
        }

        // the AI's own commits stay; what it left uncommitted becomes one commit `<V-Nr>: <Titel>`
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        guard status.ok else { return .failure(gitProblem("Der Zustand des Arbeitsordners ließ sich nicht prüfen", status)) }
        if !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let stage = stageAll(in: folder)
            guard stage.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht committen", stage)) }
            let commit = git(["commit", "-q", "--no-verify", "-m", Self.commitMessage(item)], in: folder)
            guard commit.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht committen", commit)) }
        }
        // the build belongs on the run's branch, also when the AI switched to another one
        let current = git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder)
        if current.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != prepared.branch {
            let move = git(["checkout", "-q", "-B", prepared.branch], in: folder)
            guard move.ok else { return .failure(gitProblem("Der Zweig des Laufs ließ sich nicht setzen", move)) }
        }
        let count = git(["rev-list", "--count", "\(since ?? prepared.baseCommit)..HEAD"], in: folder)
        guard count.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht zählen", count)) }
        guard (Int(count.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0 else {
            var problem = DienstRunProblem("Die KI hat nichts geändert.")
            problem.unchanged = true
            return .failure(problem)
        }
        let head = git(["rev-parse", "HEAD"], in: folder).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(BuildResult(head: head, answer: answer))
    }

    /// `<V-Nr>: <Titel>` on one line.
    static func commitMessage(_ item: WorkItem) -> String {
        let title = TerminalText.line(item.title).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? item.tag : "\(item.tag): \(title)"
    }

    /// An amount of dollars as written in the sentence: `5`, `2.5`.
    static func amountText(_ amount: Double) -> String {
        amount == amount.rounded() && abs(amount) < 1e9 ? String(Int(amount)) : String(amount)
    }

    /// The environment the AI gets: the dienst's own without `RELAYBOX_DIENST_*`, with the programs' overlay (tests)
    /// and `GIT_TERMINAL_PROMPT=0`.
    func aiEnvironment() -> [String: String] {
        var env = environment.filter { !$0.key.uppercased().hasPrefix("RELAYBOX_DIENST_") }
        env.merge(programs.environment) { _, new in new }
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env.filter { !$0.key.uppercased().hasPrefix("RELAYBOX_DIENST_") }
    }

    /// The text of the AI's answer: for `claude` (`--output-format json`) the `result` of its JSON, for `agy` the
    /// answer field of its JSON when there is one (its format isn't confirmed in a real run – RF-67), for `codex` the
    /// file it wrote with `-o`; otherwise what it wrote on stdout.
    static func answerText(drive: DriveKind, stdout: String, resultFile: String?) -> String {
        switch drive {
        case .codex:
            if let resultFile, !resultFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return resultFile }
            return stdout
        case .claude, .agy, .copilot:
            for object in jsonObjects(stdout).reversed() {
                for key in ["result", "response", "text", "output"] {
                    if let text = object[key] as? String { return text }
                }
            }
            return stdout
        }
    }

    /// True when `claude` says it stopped at the cost limit (`--max-budget-usd`): its JSON result has a `subtype` that
    /// names the budget (`error_max_budget_usd`). How exactly it says so is confirmed only by the trial run (RF-67).
    static func budgetReached(claudeOutput: String) -> Bool {
        jsonObjects(claudeOutput).contains { object in
            guard let subtype = object["subtype"] as? String else { return false }
            return subtype.lowercased().contains("budget")
        }
    }

    /// The JSON objects in `output`: the whole of it, or else each line that is one (newest last).
    static func jsonObjects(_ output: String) -> [[String: Any]] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data) {
            if let object = any as? [String: Any] { return [object] }
            if let list = any as? [Any] { return list.compactMap { $0 as? [String: Any] } }
        }
        return trimmed.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = String(line).data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
    }

    /// Commits what is left in the working copy on the run's branch and uploads it to the dienst's park ref (never
    /// with `--force`); when that doesn't work, the local branch holds it.
    func secureIntermediate(in folder: URL, branch: String, journal: DienstRunJournal) {
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        if status.ok, !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard stageAll(in: folder).ok,
                  git(["commit", "-q", "--no-verify", "-m", "relaybox: Zwischenstand (\(name))"], in: folder).ok else {
                journal.update { $0.rettung = "nicht gesichert" }
                return
            }
        }
        let ref = GitSync.parkRef(machine: name, branch: branch)
        let push = git(["push", "-q", "origin", "HEAD:\(ref)"], in: folder, timeout: 120)
        journal.update { $0.rettung = push.ok && !push.timedOut ? ref : branch }
    }

    // MARK: Helpers

    /// `git add -A` without the backlog mirror (as `GitSync.stageAllExceptBacklog`, through the dienst's runner).
    func stageAll(in folder: URL) -> GitSync.ShellResult {
        let add = git(["add", "-A", "--", "."], in: folder)
        guard add.ok else { return add }
        if git(["ls-files", "--error-unmatch", "--", GitSync.backlogMirror], in: folder).ok {
            _ = git(["reset", "-q", "--", GitSync.backlogMirror], in: folder)
        }
        return add
    }

    /// Runs git through the dienst's programs; without git the result says so (exit code 127).
    func git(_ arguments: [String], in folder: URL, timeout: TimeInterval = 60) -> GitSync.ShellResult {
        programs.run("git", arguments, cwd: folder.path, timeout: timeout)
            ?? GitSync.ShellResult(exitCode: 127, stdout: "", stderr: GitSync.gitMissingMessage)
    }

    /// `<Satz> (<Grund von git>).`
    func gitProblem(_ sentence: String, _ result: GitSync.ShellResult) -> DienstRunProblem {
        DienstRunProblem("\(sentence) (\(reasonText(result))).")
    }

    /// git's reason in one line, at most 160 characters.
    func reasonText(_ result: GitSync.ShellResult) -> String {
        var reason = result.timedOut ? "keine Antwort in der Zeitgrenze"
            : TerminalText.line(GitSync.errorReason(result.stderr, exitCode: result.exitCode))
        if reason.count > 160 { reason = String(reason.prefix(159)) + "…" }
        return reason
    }

    private func writeRecord(_ record: DienstRunRecord, project: String) {
        do {
            try pool.writeDienstRun(record, project: project)
            if isShared(project) { carry(project) }
        } catch {
            // the run goes on; the pool shows the phase again at the next change
        }
    }

    /// Appends `text` to the item; kept in the journal as owed when the pool can't be written.
    private func note(_ text: String, claim: DienstQueue.Claim, journal: DienstRunJournal?) {
        let date = clock()
        let note = ItemNote(date: date, machine: name, text: text)
        let written = (try? pool.update(id: claim.item.id, project: claim.project) { $0.notes.append(note) }) != nil
        if written, isShared(claim.project) { carry(claim.project) }
        journal?.update { $0.notizen.append(DienstRunJournal.Note(text: text, am: date, geschrieben: written)) }
    }

    /// Ends the run: `[dienst:fehler:<Dienst>] <sentence>` into the item, the run file out of the pool.
    /// A run that was stopped from outside (`Shell.cancel(group:)`) gets `[dienst:abgebrochen:<Dienst>] …` instead.
    private func fail(_ sentence: String, claim: DienstQueue.Claim, journal: DienstRunJournal?,
                      cancelled: Bool = false) -> Outcome {
        journal?.finishStep(sentence, at: clock())
        journal?.update { entry in
            entry.ergebnis = cancelled ? "abgebrochen" : "fehler"
            entry.fehler = sentence
        }
        note(cancelled ? DienstMarker.cancelled(dienst: name) : DienstMarker.failed(dienst: name, sentence: sentence),
             claim: claim, journal: journal)
        _ = try? pool.removeDienstRun(itemID: claim.item.id, dienst: name, project: claim.project)
        if isShared(claim.project) { carry(claim.project) }
        return .failed(sentence)
    }
}
