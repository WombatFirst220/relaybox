import Foundation

/// The review of a finished build by an AI of another vendor – everything of it that needs no terminal: the prompt,
/// the choice of the reviewer, the run with its verdict and the note at the item. `rb pruefen` asks its questions
/// (Copilot's model, „jetzt als Fertig markieren?“) and prints; the Relaybox-Dienst uses the same steps without asking.
public enum ReviewRun {
    // MARK: Prompt

    /// The prompt for the reviewer: `developedWith` are the AIs that built since the last passed review (their labels
    /// stand in the first line), `item` adds its tag, title and description when the review is about one.
    public static func prompt(item: WorkItem?, developedWith: [DriveKind]) -> String {
        let devLabels = developedWith.map(\.label).joined(separator: ", ")
        return """
        Du bist der unabhängige Code-Prüfer (anderer Hersteller als \(devLabels)).
        Prüfe die aktuellen Änderungen (Diff / letzten Commit) in diesem Projekt gründlich.
        Führe die vorhandenen Tests aus, falls du hier Befehle ausführen darfst. Darfst du das nicht oder liefen sie nicht, schreibe in deine Zusammenfassung ausdrücklich „Tests nicht ausgeführt“ – behaupte nie, Tests seien grün, die du nicht laufen gesehen hast.
        \(item.map { "Vorhaben: \($0.tag) – \($0.title)\nBeschreibung: \($0.details)" + handoverBlock($0) } ?? "")

        Antworte am Ende mit genau diesen zwei Zeilen:
        ORDNER: <absoluter Pfad des Ordners, in dem du gearbeitet hast>
        ERGEBNIS: OK <kurze Zusammenfassung>
        (oder statt der zweiten Zeile: ERGEBNIS: ZURUECK <konkreter Grund>)
        """
    }

    /// The handover of the build session for the reviewer (what it says was done and is still open) – it isn't proof:
    /// the reviewer checks the code. Empty without one.
    static func handoverBlock(_ item: WorkItem) -> String {
        guard let text = item.handoverText else { return "" }
        return "\nÜbergabe der Bau-Sitzung (Angaben der Bau-KI, prüfe sie am Code):\n\(text)"
    }

    // MARK: Choosing the reviewer

    /// Why no reviewer can be chosen. `exitCode` is what `rb pruefen` ends with (2: the cross-review rule or Copilot
    /// stands against it, 1: nothing usable is installed here).
    public enum ReviewProblem: Equatable, Sendable, Error {
        /// Copilot was named as reviewer: it never reviews (`DriveRules.copilotCannotReview`).
        case copilotCannotReview
        /// The named reviewer shares a vendor with these sessions. `allowed`: who may review instead;
        /// `copilotUnclear`: a Copilot session of no confirmed vendor is among them.
        case crossReviewViolated(reviewer: DriveKind, blocking: [DeveloperSession], allowed: [DriveKind], copilotUnclear: Bool)
        /// The named reviewer is found here only as a script link (Windows) and can't take the prompt – the sentence.
        case scriptOnly(reviewer: DriveKind, message: String)
        /// The named reviewer would run with a model of a builder's vendor (Antigravity with a Claude model over Claude's
        /// work) – the sentence (`DriveRules.agyModelCannotReview`).
        case modelOfBuilderVendor(reviewer: DriveKind, message: String)
        /// No AI may review work built in these sessions (cross-review rule).
        case noneAllowed
        /// Every allowed AI found here is only a script link (Windows).
        case noneCanTakePrompt(scriptOnly: [DriveKind])
        /// The chosen reviewer isn't installed here; `others`: allowed reviewers that are and can take the prompt.
        case notInstalled(reviewer: DriveKind, others: [DriveKind])

        public var exitCode: Int32 {
            switch self {
            case .copilotCannotReview, .crossReviewViolated, .modelOfBuilderVendor, .noneAllowed: 2
            case .scriptOnly, .noneCanTakePrompt, .notInstalled: 1
            }
        }
    }

    /// The reviewer for work built in `developerSessions` (AI and model, `DriveRules.reviewedSessions`).
    /// `explicit` (`--mit`) must be allowed; otherwise `configured` – the reviewer that applies to the **project**
    /// (`TaskPool.drives(project:).config.review`), or in the Relaybox-Dienst the one its project asks for – when it may
    /// review, else the first allowed one (`AIRunner.reviewerPick`). `installed`: the AI CLIs found here
    /// (`AIRunner.foundTools`); a script link (Windows) counts as unusable. `confirmedCopilotFamily`: the vendor the
    /// user confirmed for Copilot's model (asked in `rb pruefen`, never here). `reviewerModels`: the model each AI would
    /// review with – an Antigravity with a Claude model doesn't review Claude's work (named: the sentence; configured:
    /// another allowed AI reviews).
    public static func chooseReviewer(developerSessions sessions: [DeveloperSession], configured: DriveKind?,
                                      installed: [DriveKind: AIRunner.FoundTool], explicit: DriveKind?,
                                      confirmedCopilotFamily: DriveRules.ProviderFamily? = nil,
                                      reviewerModels: (DriveKind) -> String? = { _ in nil },
                                      style: PathStyle = .current) -> Result<DriveKind, ReviewProblem> {
        let reviewer: DriveKind
        if let explicit {
            if explicit == .copilot { return .failure(.copilotCannotReview) }
            if let problem = DriveRules.reviewerModelProblem(reviewer: explicit, model: reviewerModels(explicit), sessions: sessions,
                                                             confirmedCopilotFamily: confirmedCopilotFamily) {
                return .failure(.modelOfBuilderVendor(reviewer: explicit, message: problem))
            }
            guard DriveRules.canReview(reviewer: explicit, sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily) else {
                let allowed = DriveRules.allowedReviewDrives(sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily)
                let blocking = sessions.filter {
                    !DriveRules.canReview(reviewer: explicit, sessions: [$0], confirmedCopilotFamily: confirmedCopilotFamily)
                }
                let copilotUnclear = confirmedCopilotFamily == nil && blocking.contains { $0.drive == .copilot }
                return .failure(.crossReviewViolated(reviewer: explicit, blocking: blocking, allowed: allowed,
                                                     copilotUnclear: copilotUnclear))
            }
            if let problem = AIRunner.promptProblem(explicit, tools: installed, style: style) {
                return .failure(.scriptOnly(reviewer: explicit, message: problem))
            }
            reviewer = explicit
        } else {
            switch AIRunner.reviewerPick(sessions: sessions, configured: configured, confirmedCopilotFamily: confirmedCopilotFamily,
                                         reviewerModels: reviewerModels, tools: installed, style: style) {
            case .chosen(let chosen): reviewer = chosen
            case .noneCanTakePrompt(let scriptOnly): return .failure(.noneCanTakePrompt(scriptOnly: scriptOnly))
            case .noneAllowed: return .failure(.noneAllowed)
            }
        }
        guard installed[reviewer] != nil else {
            let others = DriveRules.allowedReviewDrives(sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily,
                                                        reviewerModels: reviewerModels)
                .filter { $0 != reviewer && installed[$0].map { AIRunner.canTakePrompt($0, style: style) } == true }
            return .failure(.notInstalled(reviewer: reviewer, others: others))
        }
        return .success(reviewer)
    }

    // MARK: The run

    /// Why a review gave no verdict. The item stays exactly as it is.
    public enum NotRunReason: Equatable, Sendable {
        /// The reviewer isn't installed here.
        case notInstalled
        /// Ctrl-C ended the review.
        case interrupted
        /// The reviewer didn't run cleanly: its exit code and the first line it wrote to stderr (at most 300 characters).
        case failed(exitCode: Int32, firstError: String?)
        /// No line `ORDNER: …` – nobody knows which project the verdict is about.
        case noFolder
        /// The reviewer worked in another folder (`agy` in a folder it hasn't been allowed into yet).
        case foreignFolder(String)
        /// No line `ERGEBNIS: OK` or `ERGEBNIS: ZURUECK`.
        case noVerdict
    }

    public enum Outcome: Equatable, Sendable {
        /// `summary` as the reviewer wrote it – may be empty (`note` then says so).
        case passed(summary: String)
        case rejected(summary: String)
        case notRun(reason: NotRunReason)
    }

    /// What a review run gives: the verdict and the reviewer's answer (stdout, trimmed – empty when it didn't run).
    public struct Report: Equatable, Sendable {
        public let outcome: Outcome
        public let output: String

        public init(outcome: Outcome, output: String) {
            self.outcome = outcome
            self.output = output
        }
    }

    /// Runs one prompt: the AI, folder, prompt, whether it may run commands, the model – like `AIRunner.runPrompt`.
    public typealias Runner = (_ drive: DriveKind, _ folder: String, _ prompt: String, _ allowCommands: Bool,
                               _ model: ModelName?) -> GitSync.ShellResult

    /// The runner of a real review: `AIRunner.runPrompt` (Ctrl-C ends the AI as well).
    public static func defaultRunner(_ drive: DriveKind, _ folder: String, _ prompt: String, _ allowCommands: Bool,
                                     _ model: ModelName?) -> GitSync.ShellResult {
        AIRunner.runPrompt(drive: drive, cwd: folder, prompt: prompt, allowCommands: allowCommands, model: model)
    }

    /// Lets `reviewer` review the latest changes in `folder` (`prompt(item:developedWith:)`) and reads its verdict. It
    /// only counts when the reviewer ran cleanly, names `folder` as the folder it worked in (`ReviewVerdict.sameFolder`)
    /// and says `ERGEBNIS: OK` or `ZURUECK`. `model` goes to the runner as it is (nil: the AI's own default).
    /// `isInstalled` is asked before anything runs.
    public static func run(item: WorkItem?, folder: String, reviewer: DriveKind, developedWith: [DriveKind],
                           model: ModelName?, allowCommands: Bool, style: PathStyle = .current,
                           isInstalled: (DriveKind) -> Bool = { AIRunner.findBinary($0.binaryName) != nil },
                           runner: Runner = defaultRunner) -> Report {
        guard isInstalled(reviewer) else { return Report(outcome: .notRun(reason: .notInstalled), output: "") }
        let res = runner(reviewer, folder, prompt(item: item, developedWith: developedWith), allowCommands, model)
        if res.interrupted { return Report(outcome: .notRun(reason: .interrupted), output: "") }
        let output = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return Report(outcome: outcome(of: res, output: output, folder: folder, style: style), output: output)
    }

    /// The verdict of a finished (not interrupted) run.
    static func outcome(of res: GitSync.ShellResult, output: String, folder: String, style: PathStyle) -> Outcome {
        // a crashed, missing or logged-out reviewer gives no verdict
        guard res.ok else {
            let firstError = res.stderr.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
                .map { String($0.prefix(300)) }
            return .notRun(reason: .failed(exitCode: res.exitCode, firstError: firstError))
        }
        let verdict = ReviewVerdict.parse(output)
        // the verdict is only about this project when the reviewer names its folder
        guard let workFolder = verdict.workFolder else { return .notRun(reason: .noFolder) }
        guard ReviewVerdict.sameFolder(workFolder, folder, style: style) else { return .notRun(reason: .foreignFolder(workFolder)) }
        switch verdict.outcome {
        case .unclear: return .notRun(reason: .noVerdict)
        case .passed: return .passed(summary: verdict.summary)
        case .rejected: return .rejected(summary: verdict.summary)
        }
    }

    // MARK: The note

    /// Said at the item when a passed review summed up nothing.
    public static let passedWithoutSummary = "Prüfung bestanden (ob Tests liefen, hat der Prüfer nicht gesagt)"
    /// Said at the item when a rejecting review gave no reason.
    public static let rejectedWithoutSummary = "Prüfung hat Einwände"

    /// The note the verdict leaves at the item (`WorkItem.reviewNote`): `(Modell: …)` when the reviewer was handed
    /// `model` (`AIRunner.takesModel`). Nil when the review gave no verdict – then nothing is written.
    public static func note(for outcome: Outcome, reviewer: DriveKind, model: ModelName?, machine: String) -> ItemNote? {
        let passedModel = AIRunner.takesModel(reviewer) ? model : nil
        switch outcome {
        case .passed(let summary):
            return WorkItem.reviewNote(passed: true, reviewer: reviewer,
                                       summary: summary.isEmpty ? passedWithoutSummary : summary,
                                       model: passedModel, machine: machine)
        case .rejected(let summary):
            return WorkItem.reviewNote(passed: false, reviewer: reviewer,
                                       summary: summary.isEmpty ? rejectedWithoutSummary : summary,
                                       model: passedModel, machine: machine)
        case .notRun:
            return nil
        }
    }
}
