import Foundation
import RelayboxCore

// Deploying after a passed review (RF-60): a command that only the server knows, run from the branch that isn't taken
// over yet – meant for test or preview environments. Never without a passed review, never repeated by itself.

extension DienstRun {
    /// What the deploy step of a run comes to.
    enum DeliveryPlan: Equatable {
        /// Nothing to deploy: the project doesn't switch it on for this dienst, or the review didn't pass.
        case none
        /// The project switches it on and the review passed, but `dienst.conf` holds no command for the project.
        case missingCommand
        /// `PROJEKT.<Name>.AUSLIEFERN` of this server.
        case run(String)
    }

    /// The deploy step of `built`: only when (a) `dienst.json` switches it on for this dienst, (b) `dienst.conf` has
    /// `PROJEKT.<Name>.AUSLIEFERN` and (c) the review passed. The command is read only from the server's configuration –
    /// whatever `dienst.json` says besides the switch is never run.
    func deliveryPlan(_ built: Built) -> DeliveryPlan {
        guard case .passed = built.review else { return .none }
        guard let permission = try? pool.dienstPermission(project: built.project),
              permission.deployEnabled(for: name) else { return .none }
        guard let command = config.deployCommand(project: built.project) else { return .missingCommand }
        return .run(command)
    }

    /// `Ausliefern ist für <Projekt> eingeschaltet, aber auf „<Dienst>“ ist kein Befehl hinterlegt.`
    static func missingDeployCommandSentence(project: String, dienst: String) -> String {
        "Ausliefern ist für \(project) eingeschaltet, aber auf „\(dienst)“ ist kein Befehl hinterlegt."
    }

    /// Runs the deploy command for `built`: phase `ausliefern` in the run file, `/bin/sh -c <Befehl>` in the working copy
    /// on the reviewed branch (log `ausliefern.log`, time limit `ZEIT_AUSLIEFERN_MIN`), with the environment of
    /// `deployEnvironment`. The item gets `[dienst:ausgeliefert:<Dienst>] Ausgeliefert vom Zweig <Name> (noch nicht
    /// übernommen).` or `[dienst:ausliefern-fehler:<Dienst>] <Grund>` – a failure undoes nothing of the build. After a
    /// stop asked for at the item nothing is started any more (the note says so).
    func deliver(_ command: String, built: Built, record: inout DienstRunRecord, claim: DienstQueue.Claim,
                 journal: DienstRunJournal) {
        if stopReason == .requested {
            // a person asked to stop: nothing more is started for this run
            finishDelivery(.failure("Das Ausliefern entfiel, weil der Abbruch angefordert wurde."), claim: claim, journal: journal)
            return
        }
        journal.begin(DienstRunRecord.Phase.ausliefern.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.ausliefern.rawValue
        record.heartbeat = clock()
        writeRecord(record, project: built.project)

        let folder = URL(fileURLWithPath: built.folder)
        // on the reviewed branch, at the reviewed commit – nothing else is deployed
        let checkout = git(["checkout", "-q", built.branch], in: folder)
        let head = git(["rev-parse", "HEAD"], in: folder).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard checkout.ok, head == built.head else {
            finishDelivery(.failure("Im Arbeitsordner liegt nicht der geprüfte Stand – es wurde nichts ausgeliefert."),
                           claim: claim, journal: journal)
            return
        }

        let minutes = config.deployMinutes
        let environment = deployEnvironment(project: built.project, item: built.item, branch: built.branch, commit: built.head)
        let result = deployRun(Self.deployShell, ["-c", command], built.folder, environment, journal.logURL("ausliefern"),
                               TimeInterval(minutes * 60))
        finishDelivery(Self.deliveryResult(result, branch: built.branch, minutes: minutes), claim: claim, journal: journal)
    }

    /// The shell that runs the command (the command is a line of the server's configuration, written by its operator).
    static let deployShell = "/bin/sh"

    enum DeliveryResult: Equatable {
        case delivered(String)
        case failure(String)
    }

    /// What the command's result says: done, ran too long, ended with the dienst, couldn't start, or its exit code.
    static func deliveryResult(_ result: GitSync.ShellResult, branch: String, minutes: Int) -> DeliveryResult {
        if result.timedOut {
            return .failure("Das Ausliefern hat länger als \(minutes) Minuten gedauert und wurde beendet.")
        }
        if result.cancelled { return .failure("Das Ausliefern wurde unterbrochen und nicht wiederholt.") }
        if result.ok { return .delivered("Ausgeliefert vom Zweig \(branch) (noch nicht übernommen).") }
        if result.exitCode < 0 { return .failure("Der Befehl ließ sich nicht starten.") }
        return .failure("Der Befehl endete mit Code \(result.exitCode).")
    }

    /// The note for the item and the journal's record of the step.
    func finishDelivery(_ outcome: DeliveryResult, claim: DienstQueue.Claim, journal: DienstRunJournal) {
        switch outcome {
        case .delivered(let sentence):
            journal.finishStep("ok", at: clock())
            journal.update { $0.ausgeliefert = "ausgeliefert" }
            note(DienstMarker.delivered(dienst: name, sentence), claim: claim, journal: journal)
        case .failure(let sentence):
            journal.finishStep(sentence, at: clock())
            journal.update { $0.ausgeliefert = sentence }
            note(DienstMarker.deliveryFailed(dienst: name, reason: sentence), claim: claim, journal: journal)
        }
    }

    /// The environment of the deploy command, fixed (it replaces the inherited one): the dienst's own environment – with
    /// its environment file, where the access for deploying stands – without any `RELAYBOX_DIENST_*` variable, plus
    /// `RELAYBOX_PROJEKT`, `RELAYBOX_VORHABEN` (`V-12`), `RELAYBOX_ZWEIG` and `RELAYBOX_COMMIT`. The command thus also
    /// sees API keys of the AI CLIs kept in the same file (`docs/dienst.md` says so).
    func deployEnvironment(project: String, item: WorkItem, branch: String, commit: String) -> [String: String] {
        var env = environment
        env.merge(programs.environment) { _, new in new }
        env = env.filter { !$0.key.uppercased().hasPrefix("RELAYBOX_DIENST_") }
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["RELAYBOX_PROJEKT"] = project
        env["RELAYBOX_VORHABEN"] = item.tag
        env["RELAYBOX_ZWEIG"] = branch
        env["RELAYBOX_COMMIT"] = commit
        return env
    }
}
