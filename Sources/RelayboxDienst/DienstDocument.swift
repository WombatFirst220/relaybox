import Foundation
import RelayboxCore

// Documenting after a passed review (RF-97): phase `dokumentieren` between `pruefen` and `hochladen`. The documenting
// AI only reads (`DocRun.run`, the same protection as in `rb`); Relaybox writes the file and commits it on the run's
// branch – only the documentation file and the refreshed feature documentation. A failed documentation never holds the
// run up: the branch goes up without it, and the proposal to take it over says so.

extension DienstRun {
    /// What the documenting step leaves for the rest of the run.
    enum DocumentStep: Equatable {
        /// Go on uploading `Built` (with the documentation commit, or with `docMissing` set).
        case proceed(Built)
        /// A stop was asked for at the item while the documenting AI ran: the run ends with this outcome.
        case stopped(Outcome)
    }

    /// The documenting step and the upload – the end of every run that got through the review (also one taken up again
    /// after it stood in `dokumentieren`).
    func documentAndUpload(_ built: Built, claim: DienstQueue.Claim) -> Outcome {
        switch document(built, claim: claim) {
        case .proceed(let ready): return upload(ready, claim: claim)
        case .stopped(let outcome): return outcome
        }
    }

    /// Lets the documenting AI write the documentation of `built` – only after a passed review and when the project
    /// doesn't switch it off for the dienst (`dienst.json › doku`; the personal `dokuWann` of `rb` doesn't count here).
    /// The AI: `dienst.json › dokumentieren` → the project's documenting AI in the dienst's pool → the builder of this
    /// run; its model as for every role (`DienstDrives.checkedModel`); time limit `ZEIT_DOKU_MIN`. Files touched: exactly
    /// the changes of the branch since its base. Success → a commit `Doku zu <V-Nr>` with only the documentation files,
    /// `[doku:ok:<KI>] <Pfad>`. Anything else → the working copy goes back to the state before the step,
    /// `[doku:fehler:<KI>] <Satz>`, and the run goes on without documentation.
    func document(_ built: Built, claim: DienstQueue.Claim) -> DocumentStep {
        guard case .passed = built.review else { return .proceed(built) }
        let permission = (try? pool.dienstPermission(project: built.project)) ?? DienstPermission()
        guard permission.documentEnabled else { return .proceed(built) }

        let journal = DienstRunJournal.load(folder: built.journal) ?? DienstRunJournal(folder: built.journal, entry:
            DienstRunJournal.Entry(lauf: built.record.run ?? built.journal.lastPathComponent, projekt: built.project,
                                   vorhaben: built.item.id, kennung: built.item.tag, dienst: name, bauKI: built.drive.cliSlug,
                                   versuch: built.record.attempt, begonnen: clock(), phase: "", schritte: [], notizen: []))
        var record = built.record
        journal.begin(DienstRunRecord.Phase.dokumentieren.rawValue, at: clock())
        // taken up again: what an earlier try of this step left counts no more
        journal.update {
            $0.dokuCommit = nil
            $0.dokuFehler = nil
        }
        record.phaseValue = DienstRunRecord.Phase.dokumentieren.rawValue
        record.heartbeat = clock()
        var done = built
        let folder = URL(fileURLWithPath: built.folder)

        /// No documentation: the working copy back to the reviewed state, the note, and on with the upload.
        func missing(_ sentence: String, drive: DriveKind?) -> DocumentStep {
            resetWorkingCopy(folder, branch: built.branch, to: built.head)
            let clean = LogRedaction.clean(sentence, secrets: secrets)
            journal.finishStep(clean, at: clock())
            journal.update { $0.dokuFehler = clean }
            if let drive {
                note(DocMarker.failed(drive: drive, sentence: clean), claim: claim, journal: journal)
            } else {
                note(Self.docMissingText(clean), claim: claim, journal: journal)
            }
            done.docMissing = clean
            done.record = record
            return .proceed(done)
        }

        // the AI and its model
        let drive: DriveKind
        switch documentDrive(project: built.project, permission: permission, builder: claim.drive) {
        case .failure(let problem):
            writeRecord(record, project: built.project)
            return missing(problem.sentence, drive: nil)
        case .success(let chosen):
            drive = chosen
        }
        record.documentDrive = drive.cliSlug
        let model: ModelName?
        switch DienstDrives.checkedModel(role: .doku, drive: drive, project: built.project, permission: permission,
                                         poolModels: DienstDrives.poolModels(pool, withoutPool: config.withoutPool), config: config) {
        case .failure(let problem):
            writeRecord(record, project: built.project)
            return missing(problem.sentence, drive: drive)
        case .success(let chosen):
            model = chosen
        }
        record.documentModel = model?.value
        writeRecord(record, project: built.project)
        journal.update {
            $0.dokuKI = drive.cliSlug
            $0.dokuModell = model?.value
        }

        let executable: String
        switch documentReadiness(drive) {
        case .failure(let problem): return missing(problem.sentence, drive: drive)
        case .success(let path): executable = path
        }
        if stopReason == .terminating { return missing(DocFailure.interrupted.sentence, drive: drive) }
        let settings: DocSettings
        do {
            settings = try pool.loadDocSettings(project: built.project)
        } catch {
            return missing(error.localizedDescription, drive: drive)
        }
        let item = pool.loadItem(id: claim.item.id, project: claim.project) ?? built.item
        let feature = item.featureID.flatMap { id in pool.loadFeatures(project: built.project).first { $0.id == id } }

        let minutes = config.docMinutes
        let environment = aiEnvironment()
        let log = journal.logURL("dokumentieren")
        var raw: GitSync.ShellResult?
        let outcome = DocRun.run(
            item: item, feature: feature, project: ProjectEntry(name: built.project, remote: built.remote), projectDir: folder,
            drive: drive, model: model, settings: settings, overwriteManualEdits: false, filesSince: built.baseCommit,
            timeout: TimeInterval(minutes * 60), now: clock(), isInstalled: { _ in true },
            runner: { drive, cwd, prompt, model, timeout in
                let arguments = AIRunner.readOnlyArguments(for: drive, prompt: prompt, model: model, timeout: timeout,
                                                           unattended: true) ?? []
                let result = self.aiRun(executable, arguments, cwd, environment, log, timeout)
                raw = result
                return result
            },
            git: { arguments, cwd in self.git(arguments, in: URL(fileURLWithPath: cwd), timeout: 20) })

        if raw?.cancelled == true, stopReason == .requested {
            // a person asked to stop: the reviewed state is kept, nothing is uploaded
            resetWorkingCopy(folder, branch: built.branch, to: built.head)
            secureIntermediate(in: folder, branch: built.branch, journal: journal)
            return .stopped(fail("Bauen abgebrochen.", claim: claim, journal: journal, cancelled: true))
        }
        let written: ItemDoc.WriteResult
        switch outcome {
        case .failed(let failure):
            let sentence: String
            if raw?.cancelled == true {
                sentence = DocFailure.interrupted.sentence
            } else if case .timeout = failure {
                sentence = Self.docTimeoutSentence(minutes: minutes)
            } else {
                sentence = failure.sentence
            }
            return missing(sentence, drive: drive)
        case .written(let result, _):
            written = result
        }

        // the feature's documentation follows without an AI, then one commit with only these files
        var paths = [written.path] + [written.removedOld].compactMap { $0 }
        if let feature {
            let items = pool.loadItems(project: built.project)
            if case .written(let refreshed) = FeatureDoc.refresh(feature: feature, items: items.isEmpty ? [item] : items,
                                                                  projectDir: folder, settings: settings,
                                                                  createIfMissing: true, now: clock()) {
                paths += [refreshed.path] + [refreshed.removedOld].compactMap { $0 }
            }
        }
        switch commitDocumentation(paths: paths, folder: folder, settings: settings, item: item) {
        case .failure(let problem):
            return missing(problem.sentence, drive: drive)
        case .success(let head):
            done.head = head
        }
        journal.finishStep("ok", at: clock())
        journal.update {
            $0.doku = written.path
            $0.dokuCommit = done.head
        }
        note(DocRun.note(for: outcome, drive: drive, model: model, machine: name).text, claim: claim, journal: journal)
        done.record = record
        return .proceed(done)
    }

    /// The documenting AI of `project`: `dienst.json › dokumentieren` → the project's documenting AI in the dienst's
    /// pool → `builder` (the AI that built this run). Copilot never documents.
    func documentDrive(project: String, permission: DienstPermission, builder: DriveKind) -> Result<DriveKind, DienstRunProblem> {
        let resolved = DienstDrives.resolve(project: project, permission: permission,
                                            poolDrives: DienstDrives.poolDrives(pool, project: project, withoutPool: config.withoutPool))
        if resolved.sources[.doku] == .buildDrive {
            if let problem = DriveRules.documentProblem(builder) { return .failure(DienstRunProblem(problem)) }
            return .success(builder)
        }
        return resolved.document
    }

    /// The path of the documenting AI when it can run here: installed, its reading call tried in a real run
    /// (`AIRunner.isReadOnlyVerified`) or `UNBELEGTE_KI="ja"`, signed in.
    func documentReadiness(_ drive: DriveKind) -> Result<String, DienstRunProblem> {
        if let problem = DriveRules.documentProblem(drive) { return .failure(DienstRunProblem(problem)) }
        guard let program = DienstLoginProgram(rawValue: drive.cliSlug), let path = programs.find(drive.cliSlug) else {
            return .failure(DienstRunProblem("\(drive.label) ist auf „\(name)“ nicht installiert."))
        }
        if !AIRunner.isReadOnlyVerified(drive), !config.allowUnverifiedAI {
            return .failure(DienstRunProblem("Der lesende Aufruf von \(drive.label) ist noch nicht im echten Lauf erprobt "
                + "(freischalten: UNBELEGTE_KI=\"ja\")."))
        }
        switch program.state(programs: programs) {
        case .notInstalled: return .failure(DienstRunProblem("\(drive.label) ist auf „\(name)“ nicht installiert."))
        case .loggedOut: return .failure(DienstRunProblem(Self.signedOutSentence(drive, dienst: name)))
        case .loggedIn: return .success(path)
        }
    }

    /// Commits `paths` (relative to the project, all below the documentation folder) as `Doku zu <V-Nr>` – nothing else
    /// is staged; gives the new commit.
    func commitDocumentation(paths: [String], folder: URL, settings: DocSettings, item: WorkItem) -> Result<String, DienstRunProblem> {
        let docPrefix = DocPaths.normalizedFolder(settings.folder) + "/"
        guard paths.allSatisfy({ $0.hasPrefix(docPrefix) }) else {
            return .failure(DienstRunProblem("Die Doku läge außerhalb des Doku-Ordners – sie wurde nicht übernommen."))
        }
        let add = git(["add", "-A", "--"] + paths, in: folder)
        guard add.ok else { return .failure(gitProblem("Die Doku ließ sich nicht committen", add)) }
        let staged = git(["diff", "--cached", "--name-only", "-z"], in: folder)
        let names = staged.stdout.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        guard staged.ok, !names.isEmpty, names.allSatisfy({ $0.hasPrefix(docPrefix) }) else {
            return .failure(DienstRunProblem("Die Doku ließ sich nicht committen (es lag nichts oder anderes bereit)."))
        }
        let commit = git(["commit", "-q", "--no-verify", "-m", Self.docCommitMessage(item)], in: folder)
        guard commit.ok else { return .failure(gitProblem("Die Doku ließ sich nicht committen", commit)) }
        let head = git(["rev-parse", "HEAD"], in: folder).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(head)
    }

    /// Puts the working copy back on `branch` at `head` – everything the documenting step left goes (the dienst's own
    /// copy; the backlog mirror stays).
    func resetWorkingCopy(_ folder: URL, branch: String, to head: String) {
        _ = git(["checkout", "-q", "-f", "-B", branch, head], in: folder)
        _ = git(["clean", "-fdq", "-e", GitSync.backlogMirror], in: folder)
    }

    /// `Doku zu V-12`.
    static func docCommitMessage(_ item: WorkItem) -> String { "Doku zu \(item.tag)" }

    /// `Doku fehlt: <Satz>` – the note when not even the documenting AI is known, and the line of the proposal.
    static func docMissingText(_ sentence: String) -> String { "Doku fehlt: \(sentence)" }

    /// The time limit in the dienst's words (the minutes of `ZEIT_DOKU_MIN`).
    static func docTimeoutSentence(minutes: Int) -> String {
        "Die Doku-KI hat nach \(minutes) \(minutes == 1 ? "Minute" : "Minuten") nicht geantwortet – der Lauf geht ohne Doku weiter."
    }
}
