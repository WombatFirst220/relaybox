import Foundation
import XCTest
@testable import RelayboxCore

final class RelayboxCoreTests: XCTestCase {
    private let env = TestEnvironment()

    override func tearDown() {
        env.restore()
        super.tearDown()
    }

    /// `rb codex V-1` (left in progress), then `rb claude V-1` and „[2] prüfen“: both built, so agy must review.
    func testReviewAfterASessionCountsEveryBuilder() {
        var item = WorkItem(number: 1, project: "P", title: "T")
        item.notes.append(ItemNote(machine: "m", text: "[entwickelt-mit:codex] Sitzung gestartet"))
        item.notes.append(ItemNote(machine: "m", text: "[entwickelt-mit:claude] Sitzung gestartet"))
        let builders = DriveRules.reviewedBuilders(recorded: item.developerDrives, session: .claude, override: nil, configured: .claude)
        XCTAssertEqual(builders, [.codex, .claude])
        XCTAssertEqual(CLIDriveConfig().effectiveReview(developedWith: builders), .agy)
        // the session counts even when its note is missing
        let withoutNote = DriveRules.reviewedBuilders(recorded: [.codex], session: .claude, override: nil, configured: .codex)
        XCTAssertEqual(withoutNote, [.codex, .claude])
        // `--entwickelt-mit` replaces the list; nothing known: the configured builder
        XCTAssertEqual(DriveRules.reviewedBuilders(recorded: [.codex, .claude], session: nil, override: .agy, configured: .claude), [.agy])
        XCTAssertEqual(DriveRules.reviewedBuilders(recorded: [], session: nil, override: nil, configured: .codex), [.codex])
        XCTAssertEqual(DriveRules.reviewedBuilders(recorded: [.claude], session: .claude, override: nil, configured: .codex), [.claude])
    }

    func testCrossReviewForbidsSameProviderFamily() {
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, developedWith: .claude))
        XCTAssertTrue(DriveRules.canReview(reviewer: .codex, developedWith: .claude))
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, developedWith: .claude))
        XCTAssertFalse(DriveRules.canReview(reviewer: .codex, developedWith: .codex))
        XCTAssertTrue(DriveRules.canReview(reviewer: .claude, developedWith: .codex))
        XCTAssertFalse(DriveRules.canReview(reviewer: .agy, developedWith: .agy))
    }

    func testCopilotNeverReviewsAndIsNoReviewerForAnyone() {
        // Copilot's CLI runs models of several vendors and Relaybox can't see which: it never reviews
        for dev in DriveKind.allCases {
            XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: dev), "copilot reviewing \(dev)")
            XCTAssertFalse(DriveRules.allowedReviewDrives(developedWith: dev).contains(.copilot))
            XCTAssertNotEqual(DriveRules.defaultReviewer(forDevelopedWith: dev, configured: .copilot), .copilot)
        }
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: nil))
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: []))
        XCTAssertFalse(DriveRules.allowedReviewDrives(developedWith: nil).contains(.copilot))
        XCTAssertFalse(DriveRules.allowedReviewDrives(developedWith: [.agy]).contains(.copilot))
        XCTAssertNil(DriveRules.defaultReviewer(forDevelopedWith: [.claude, .codex, .agy], configured: .copilot))
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: .claude), [.codex, .agy])
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: .agy), [.claude, .codex])
        XCTAssertEqual(DriveRules.defaultReviewer(forDevelopedWith: .claude, configured: .copilot), .codex)
        // without the vendor named, work built with Copilot counts as Anthropic and OpenAI
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, developedWith: .copilot))
        XCTAssertFalse(DriveRules.canReview(reviewer: .codex, developedWith: .copilot))
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: .copilot), [.agy])
        // a stored Copilot reviewer is replaced by an allowed one
        XCTAssertNotEqual(CLIDriveConfig(develop: .claude, review: .copilot).review, .copilot)
        XCTAssertEqual(CLIDriveConfig(develop: .claude, review: .copilot).review, .codex)
        XCTAssertEqual(CLIDriveConfig(develop: .agy, review: .copilot).review, .codex)
    }

    func testCrossReviewCountsEveryBuilderSinceTheLastPassedReview() {
        func item(_ texts: [String]) -> WorkItem {
            var item = WorkItem(project: "Demo", title: "Login")
            item.notes = texts.map { ItemNote(machine: "test-mac", text: $0) }
            return item
        }
        let codex = "[entwickelt-mit:codex] Sitzung gestartet"
        let claude = "[entwickelt-mit:claude] Sitzung gestartet"
        let agy = "[entwickelt-mit:agy] Sitzung gestartet"

        let both = item([codex, claude])
        XCTAssertEqual(both.developerDrives, [.codex, .claude])
        XCTAssertEqual(both.lastDeveloperDrive, .claude)
        XCTAssertFalse(DriveRules.canReview(reviewer: .codex, developedWith: both.developerDrives))
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, developedWith: both.developerDrives))
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, developedWith: both.developerDrives))
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: both.developerDrives), [.agy])
        XCTAssertEqual(DriveRules.defaultReviewer(forDevelopedWith: both.developerDrives, configured: .codex), .agy)
        XCTAssertEqual(CLIDriveConfig(develop: .claude, review: .codex).effectiveReview(developedWith: both.developerDrives), .agy)

        // all three vendors built on it: nobody may review – no fallback that breaks the rule
        let all = item([claude, codex, agy])
        XCTAssertNil(DriveRules.defaultReviewer(forDevelopedWith: all.developerDrives, configured: .codex))
        XCTAssertNil(CLIDriveConfig().effectiveReview(developedWith: all.developerDrives))
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: all.developerDrives), [])

        // a passed review closes the round: only later builders count
        XCTAssertEqual(item([codex, "[pruefung:ok:agy] passt", claude]).developerDrives, [.claude])
        // a returned review doesn't: the code still contains both
        XCTAssertEqual(item([codex, "[pruefung:zurueck:agy] Test fehlt", claude]).developerDrives, [.codex, .claude])
        // nothing built since the passed review: the code is what that review saw, so its builders still count
        XCTAssertEqual(item([codex, claude, "[pruefung:ok:agy] passt"]).developerDrives, [.codex, .claude])
        // each AI once, the latest session last; notes merely mentioning the marker don't count
        XCTAssertEqual(item([codex, claude, codex]).developerDrives, [.claude, .codex])
        XCTAssertEqual(item(["siehe [entwickelt-mit:codex]", claude]).developerDrives, [.claude])
        XCTAssertEqual(item([]).developerDrives, [])
        XCTAssertNil(item([]).lastDeveloperDrive)
    }

    func testADesignSessionCountsForTheCrossReview() {
        let note = WorkItem.designSessionNote(drive: .claudeDesign, machine: "buero-mac")
        // the program that runs, so older versions understand the marker
        XCTAssertEqual(note.text, "[entwickelt-mit:claude] Design-Sitzung gestartet")
        XCTAssertEqual(note.machine, "buero-mac")
        XCTAssertEqual(note.kind, .sessionStarted(.claude))
        XCTAssertEqual(note.displayText, "Design-Sitzung mit Claude Code gestartet")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .codex, machine: "m").text, "[entwickelt-mit:codex] Design-Sitzung gestartet")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .agy, machine: "m").text, "[entwickelt-mit:agy] Design-Sitzung gestartet")

        // building with Codex, reviewing with Claude: after a Claude Design session Claude may not review
        var item = WorkItem(project: "wetterstation", title: "Startseite")
        item.notes = [note]
        XCTAssertEqual(item.developerDrives, [.claude])
        let cli = CLIDriveConfig(develop: .codex, review: .claude)
        let builders = DriveRules.reviewedBuilders(recorded: item.developerDrives, session: nil, override: nil, configured: cli.develop)
        XCTAssertEqual(builders, [.claude])
        XCTAssertNotEqual(cli.effectiveReview(developedWith: builders), .claude)
        XCTAssertNotNil(cli.effectiveReview(developedWith: builders))

        // an older verdict goes out like after any build session
        var reviewed = WorkItem(project: "wetterstation", title: "Startseite")
        reviewed.notes = [ItemNote(machine: "m", text: "[entwickelt-mit:codex] Sitzung gestartet"),
                          ItemNote(machine: "m", text: "[pruefung:ok:claude] passt")]
        XCTAssertEqual(reviewed.reviewBadge, .passed(reviewer: "claude", summary: "passt"))
        reviewed.notes.append(WorkItem.designSessionNote(drive: .claudeDesign, machine: "m"))
        XCTAssertEqual(reviewed.reviewBadge, .unreviewed)
        XCTAssertNil(reviewed.reviewBadgeNoteID)
    }

    func testChangingTheBuilderSwitchesAReviewerItRulesOut() {
        let cli = CLIDriveConfig(develop: .claude, review: .codex)
        // installed reviewers first, in the order of allowedReviewDrives
        let toClaude = cli.settingDevelop(.codex, installed: [.claude, .codex])
        XCTAssertEqual(toClaude.config.develop, .codex)
        XCTAssertEqual(toClaude.config.review, .claude)
        XCTAssertEqual(toClaude.changedReviewer, .claude)
        XCTAssertEqual(cli.settingDevelop(.codex, installed: [.agy]).config.review, .agy)
        XCTAssertEqual(cli.settingDevelop(.codex, installed: [.agy]).changedReviewer, .agy)
        // nothing installed: the usual default reviewer (fixed order)
        XCTAssertEqual(cli.settingDevelop(.codex, installed: []).config.review, .agy)
        XCTAssertEqual(cli.settingDevelop(.codex, installed: []).changedReviewer, .agy)
        // the reviewer may still check the new builder's work: it stays
        let kept = cli.settingDevelop(.agy, installed: [.claude, .codex, .agy])
        XCTAssertEqual(kept.config, CLIDriveConfig(develop: .agy, review: .codex))
        XCTAssertNil(kept.changedReviewer)
        // the other roles stay as they were
        let full = CLIDriveConfig(develop: .claude, plan: .agy, review: .codex, design: .agy, autoMergeAfterGreenReview: true)
        let changed = full.settingDevelop(.codex, installed: [.claude]).config
        XCTAssertEqual(changed, CLIDriveConfig(develop: .codex, plan: .agy, review: .claude, design: .agy, autoMergeAfterGreenReview: true))
        XCTAssertTrue(DriveRules.canReview(reviewer: changed.review, developedWith: changed.develop))
        XCTAssertEqual(
            CLIDriveConfig.reviewerSwitchedMessage(from: .codex, to: .claude, developer: .codex),
            "Zweit-KI-Prüfung auf Claude Code umgestellt – ChatGPT (Codex) darf Arbeit von ChatGPT (Codex) nicht prüfen."
        )
    }

    func testDesignAllowsGPTGeminiAndClaudeDesignNeverClaudeCode() {
        XCTAssertFalse(DriveRules.isAllowedForDesign(.claude))
        XCTAssertFalse(DriveRules.isAllowedForDesign(.copilot))
        XCTAssertTrue(DriveRules.isAllowedForDesign(.codex))
        XCTAssertTrue(DriveRules.isAllowedForDesign(.agy))
        XCTAssertEqual(DriveRules.allowedDesignDrives, [.codex, .agy, .claudeDesign])
        // Claude Code itself and Copilot are no design AI
        XCTAssertNil(DesignDrive.fromCLI("claude"))
        XCTAssertNil(DesignDrive.fromCLI("claude-code"))
        XCTAssertNil(DesignDrive.fromCLI("copilot"))
        XCTAssertNil(DesignDrive.fromCLI("quatsch"))
        XCTAssertEqual(DesignDrive.fromCLI("claude-design"), .claudeDesign)
        XCTAssertEqual(DesignDrive.fromCLI(" ClaudeDesign "), .claudeDesign)
        XCTAssertEqual(DesignDrive.fromCLI("design"), .claudeDesign)
        XCTAssertEqual(DesignDrive.fromCLI("gpt"), .codex)
        XCTAssertEqual(DesignDrive.fromCLI("gemini"), .agy)
        // the program that runs
        XCTAssertEqual(DesignDrive.claudeDesign.cli, .claude)
        XCTAssertEqual(DesignDrive.codex.cli, .codex)
        XCTAssertEqual(DesignDrive.agy.cli, .agy)
        XCTAssertEqual(DesignDrive.allCases.map(\.label), ["ChatGPT (Codex)", "Antigravity (Gemini)", "Claude Design"])
        XCTAssertEqual(DesignDrive.claudeDesign.rawValue, "claude-design")
        // the first prompt: Claude Design gets the /design command
        XCTAssertEqual(DesignDrive.claudeDesign.firstPrompt(brief: "x"), "/design x")
        XCTAssertEqual(DesignDrive.codex.firstPrompt(brief: "x"), "x")
        XCTAssertEqual(DesignDrive.agy.firstPrompt(brief: "x"), "x")
        // a command is no option: it reaches claude as the one first prompt
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "/design -x", interactive: true), ["/design -x"])
        XCTAssertEqual(CLIDriveConfig().design, .codex)
        XCTAssertEqual(CLIDriveConfig(design: .claudeDesign).effectiveDesign, .claudeDesign)
    }

    // MARK: the role „Dokumentieren“ (RF-77)

    private func decodeCLI(_ json: String) throws -> CLIDriveConfig {
        try JSONDecoder().decode(CLIDriveConfig.self, from: Data(json.utf8))
    }

    func testDocumentRoleDecodesTolerantly() throws {
        // missing key: the builder documents
        let missing = try decodeCLI(#"{"develop":"codex","review":"claude"}"#)
        XCTAssertNil(missing.document)
        XCTAssertEqual(missing.effectiveDocument, .codex)
        // an unknown AI: nil, the other fields keep their values
        let unknown = try decodeCLI(#"{"develop":"agy","plan":"codex","review":"claude","design":"agy","document":"neue-ki"}"#)
        XCTAssertNil(unknown.document)
        XCTAssertEqual(unknown.develop, .agy)
        XCTAssertEqual(unknown.plan, .codex)
        XCTAssertEqual(unknown.review, .claude)
        XCTAssertEqual(unknown.design, .agy)
        XCTAssertEqual(unknown.effectiveDocument, .agy)
        let chosen = try decodeCLI(#"{"develop":"claude","document":"agy"}"#)
        XCTAssertEqual(chosen.document, .agy)
        XCTAssertEqual(chosen.effectiveDocument, .agy)
        // encoding without a choice doesn't write the key; with one it does
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CLIDriveConfig())) as? [String: Any]
        XCTAssertNotNil(plain?["develop"])
        XCTAssertNil(plain?["document"])
        let withDoku = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CLIDriveConfig(document: .codex))) as? [String: Any]
        XCTAssertEqual(withDoku?["document"] as? String, "codex")
    }

    func testWhoMayDocument() {
        XCTAssertFalse(DriveRules.canDocument(.copilot))
        for drive in [DriveKind.claude, .codex, .agy] { XCTAssertTrue(DriveRules.canDocument(drive)) }
        XCTAssertEqual(DriveRules.allowedDocumentDrives, [.claude, .codex, .agy])
        let sentence = "GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen – bitte für Dokumentieren eine andere KI wählen."
        XCTAssertEqual(DriveRules.documentProblem(.copilot), sentence)
        XCTAssertNil(DriveRules.documentProblem(.claude))
        // own choice Copilot, and inherited Copilot (builder Copilot, no choice of its own)
        XCTAssertEqual(CLIDriveConfig(document: .copilot).documentProblem, sentence)
        XCTAssertEqual(CLIDriveConfig(develop: .copilot).documentProblem, sentence)
        XCTAssertNil(CLIDriveConfig(develop: .copilot, document: .claude).documentProblem)
        XCTAssertNil(CLIDriveConfig().documentProblem)
    }

    func testClaudeVersionForDesign() {
        XCTAssertEqual(ClaudeVersion.parse("2.1.349 (Claude Code)"), [2, 1, 349])
        XCTAssertEqual(ClaudeVersion.parse("2.1.264"), [2, 1, 264])
        XCTAssertEqual(ClaudeVersion.parse("claude v3.0\n"), [3, 0])
        XCTAssertNil(ClaudeVersion.parse("Müll"))
        XCTAssertNil(ClaudeVersion.parse(""))
        XCTAssertNil(ClaudeVersion.parse("2.x.1"))
        XCTAssertTrue(ClaudeVersion.supportsDesign("2.1.349 (Claude Code)"))
        XCTAssertTrue(ClaudeVersion.supportsDesign("2.1.265"))
        XCTAssertTrue(ClaudeVersion.supportsDesign("2.2.0"))
        XCTAssertTrue(ClaudeVersion.supportsDesign("3.0"))
        XCTAssertFalse(ClaudeVersion.supportsDesign("2.1.264"))
        XCTAssertFalse(ClaudeVersion.supportsDesign("2.1.200 (Claude Code)"))
        XCTAssertFalse(ClaudeVersion.supportsDesign("1.9.999"))
        XCTAssertFalse(ClaudeVersion.supportsDesign("Müll"))
    }

    func testClaudeLoginForDesign() {
        let claudeAi = #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"anna@example.com"}"#
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: [:]), .claudeAi)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: "Hinweis\n" + claudeAi + "\n", environment: [:]), .claudeAi)
        // an API key or a cloud provider in the environment wins over the account
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["ANTHROPIC_API_KEY": "x"]), .other("API-Schlüssel"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["ANTHROPIC_AUTH_TOKEN": "x"]), .other("Gateway-Token"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["CLAUDE_CODE_USE_BEDROCK": "1"]), .other("Amazon Bedrock"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["CLAUDE_CODE_USE_VERTEX": "1"]), .other("Google Vertex"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["CLAUDE_CODE_USE_FOUNDRY": "true"]), .other("Microsoft Foundry"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["ANTHROPIC_API_KEY": ""]), .claudeAi)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: claudeAi, environment: ["CLAUDE_CODE_USE_BEDROCK": "0"]), .claudeAi)
        // signed in another way
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":true,"authMethod":"apiKey"}"#, environment: [:]), .other("API-Schlüssel"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":true,"authMethod":"sso"}"#, environment: [:]), .other("sso"))
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"bedrock"}"#,
                                         environment: [:]), .other("Amazon Bedrock"))
        // signed out
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":false}"#, environment: [:]), .loggedOut)
        // nothing known
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: "Müll", environment: [:]), .unknown)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: "", environment: [:]), .unknown)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: "[1,2]", environment: [:]), .unknown)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"authMethod":"claude.ai"}"#, environment: [:]), .unknown)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":true}"#, environment: [:]), .unknown)
        XCTAssertEqual(ClaudeLogin.parse(statusJSON: #"{"loggedIn":true,"authMethod":"claude.ai"}"#, environment: [:]), .unknown)
    }

    func testTaskPoolCRUDAndReviewBadges() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "test-mac")

        var item = try pool.createItem(project: "Demo", title: "Dark Mode", details: "Clean palette", stage: .ideas, isBug: false)
        XCTAssertEqual(item.tag, "V-1")
        XCTAssertEqual(item.reviewBadge, .none)

        item.notes.append(ItemNote(machine: "test-mac", text: "[ungeprueft] Fertig gebaut"))
        try pool.saveItem(item)
        XCTAssertEqual(pool.loadItems(project: "Demo").first?.reviewBadge, .unreviewed)

        item.notes.append(ItemNote(machine: "test-mac", text: "[pruefung:ok:codex] Alles gruen"))
        try pool.saveItem(item)
        XCTAssertEqual(pool.loadItems(project: "Demo").first?.reviewBadge, .passed(reviewer: "codex", summary: "Alles gruen"))

        item.notes.append(ItemNote(machine: "test-mac", text: "[pruefung:zurueck:agy] Test fehlt"))
        try pool.saveItem(item)
        XCTAssertEqual(pool.loadItems(project: "Demo").first?.reviewBadge, .rejected(reviewer: "agy", summary: "Test fehlt"))
    }

    func testBuildSessionAfterVerdictVoidsReviewBadge() {
        func badge(_ texts: [String]) -> ReviewBadge {
            var item = WorkItem(project: "Demo", title: "Dark Mode")
            item.notes = texts.map { ItemNote(machine: "test-mac", text: $0) }
            return item.reviewBadge
        }
        let ok = "[pruefung:ok:codex] Alles gruen"
        let session = "[entwickelt-mit:claude] Sitzung gestartet"
        XCTAssertEqual(badge([ok]), .passed(reviewer: "codex", summary: "Alles gruen"))
        XCTAssertEqual(badge([ok, session]), .unreviewed)
        XCTAssertEqual(badge([session]), .none)
        XCTAssertEqual(badge([session, "[ungeprueft] Fertig gebaut"]), .unreviewed)
        XCTAssertEqual(badge(["[pruefung:zurueck:agy] Test fehlt", session]), .unreviewed)
        XCTAssertEqual(badge([ok, session, ok]), .passed(reviewer: "codex", summary: "Alles gruen"))
        XCTAssertEqual(badge([ok, "siehe [entwickelt-mit:x]"]), .passed(reviewer: "codex", summary: "Alles gruen"))
    }

    func testNoteMarkersInEverydayWords() {
        func note(_ text: String) -> ItemNote { ItemNote(machine: "test-mac", text: text) }
        let session = note("[entwickelt-mit:claude] Sitzung gestartet")
        XCTAssertEqual(session.kind, .sessionStarted(.claude))
        XCTAssertEqual(session.displayText, "Sitzung mit Claude Code gestartet")
        let unreviewed = note("[ungeprueft] Fertig gebaut mit Claude Code – wartet auf Zweit-KI-Prüfung")
        XCTAssertEqual(unreviewed.kind, .unreviewed)
        XCTAssertEqual(unreviewed.displayText, "Fertig gebaut – noch nicht geprüft")
        let passed = note("[pruefung:ok:codex] Tests laufen")
        XCTAssertEqual(passed.kind, .reviewPassed(reviewer: "codex"))
        XCTAssertEqual(passed.displayText, "Prüfung bestanden (ChatGPT (Codex)): Tests laufen")
        let rejected = note("[pruefung:zurueck:codex] Test fehlt")
        XCTAssertEqual(rejected.kind, .reviewRejected(reviewer: "codex"))
        XCTAssertEqual(rejected.displayText, "Prüfung: zurückgegeben (ChatGPT (Codex)): Test fehlt")
        // the same names as the app's review pills and banners
        XCTAssertEqual(DriveKind.displayName("codex"), "ChatGPT (Codex)")
        XCTAssertEqual(DriveKind.displayName("Gemini"), "Antigravity (Gemini)")
        XCTAssertEqual(DriveKind.displayName("eigene-ki"), "eigene-ki")
        let free = note("Erst die Achsen prüfen.")
        XCTAssertEqual(free.kind, .plain)
        XCTAssertEqual(free.displayText, "Erst die Achsen prüfen.")
        // without a text after the marker: no dangling colon
        XCTAssertEqual(note("[pruefung:ok:agy]").displayText, "Prüfung bestanden (Antigravity (Gemini))")
        // an AI or marker this version doesn't know keeps its name, an unclosed marker is free text
        XCTAssertEqual(note("[entwickelt-mit:neue-ki] Sitzung gestartet").kind, .sessionStarted(nil))
        XCTAssertEqual(note("[entwickelt-mit:neue-ki] Sitzung gestartet").displayText, "Sitzung mit neue-ki gestartet")
        XCTAssertEqual(note("[pruefung:ok:neue-ki] Gut").displayText, "Prüfung bestanden (neue-ki): Gut")
        XCTAssertEqual(note("[neue-marke:x] Text").kind, .plain)
        XCTAssertEqual(note("[neue-marke:x] Text").displayText, "[neue-marke:x] Text")
        XCTAssertEqual(note("[pruefung:ok:codex ohne Ende").kind, .plain)
        XCTAssertEqual(note("siehe [entwickelt-mit:claude]").kind, .plain)
    }

    func testReviewBadgeNoteIsTheVerdictShown() {
        var item = WorkItem(project: "Demo", title: "Dark Mode")
        let ok = ItemNote(machine: "m", text: "[pruefung:ok:codex] Gut")
        item.notes = [ItemNote(machine: "m", text: "frei"), ok, ItemNote(machine: "m", text: "danach frei")]
        XCTAssertEqual(item.reviewBadgeNoteID, ok.id)
        item.notes.append(ItemNote(machine: "m", text: "[entwickelt-mit:claude] Sitzung gestartet"))
        XCTAssertNil(item.reviewBadgeNoteID)
        XCTAssertEqual(item.developerDrives, [.claude])
    }

    /// A pool with nested and hidden files in a fresh temp folder, and a configuration of its own that points at it.
    private func migrationFixture() throws -> (base: URL, src: URL, files: [String: String]) {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-mig-\(UUID().uuidString)")
        let src = base.appendingPathComponent("src")
        let files = [
            "projects.conf": "Demo\t-\n",
            "organize.json": "{}",
            "projects/Demo/tasks/V-1.md": "# Eins\n",
            "projects/Demo/attachments/V-1/bild.png": String(repeating: "x", count: 4096),
            "inbox/.versteckt": "auch das reist mit",
        ]
        for (rel, text) in files {
            let url = src.appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        try "finder".write(to: src.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)
        let config = base.appendingPathComponent("config")
        env.isolateConfig(at: config)
        try RelayboxConfig(poolPath: src.path, projectsDir: "/p/projekte", machineName: "m").save()
        return (base, src, files)
    }

    func testPoolMigrationCopiesAndVerifiesFiles() throws {
        let realBefore = realConfigModificationDate()
        let (base, src, files) = try migrationFixture()
        defer { try? FileManager.default.removeItem(at: base) }
        XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: src.path))
        XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: src.appendingPathComponent("inside").path))

        // the target doesn't exist yet; on macOS the temp folder is also reachable via /private – the same place
        let dst = base.appendingPathComponent("ziel/neu")
        let dstArg = dst.path.hasPrefix("/var/") ? "/private" + dst.path : dst.path
        let report = try PoolMigration.movePool(from: src.path, to: dstArg)
        XCTAssertEqual(report.copiedFiles, files.count)
        for (rel, text) in files {
            XCTAssertEqual(try String(contentsOf: dst.appendingPathComponent(rel), encoding: .utf8), text, rel)
            XCTAssertEqual(try String(contentsOf: src.appendingPathComponent(rel), encoding: .utf8), text, "source kept: \(rel)")
        }
        let top = try FileManager.default.contentsOfDirectory(atPath: dst.path)
        XCTAssertFalse(top.contains(".DS_Store"))
        XCTAssertFalse(top.contains { $0.hasPrefix(".relaybox-umzug-") }, "\(top)")
        let cfg = try XCTUnwrap(RelayboxConfig.load())
        XCTAssertEqual(cfg.poolPath, report.to)
        XCTAssertEqual(URL(fileURLWithPath: cfg.poolPath).resolvingSymlinksInPath().path, dst.resolvingSymlinksInPath().path)
        XCTAssertEqual(cfg.projectsDir, "/p/projekte")
        XCTAssertEqual(realConfigModificationDate(), realBefore)
    }

    // Windows: Dateirechte (posixPermissions 0) sperren dort nichts – ausgenommen.
    #if !os(Windows)
    func testFailedPoolMigrationLeavesTheTargetEmptyAndCanBeRepeated() throws {
        let (base, src, files) = try migrationFixture()
        defer { try? FileManager.default.removeItem(at: base) }
        let dst = base.appendingPathComponent("ziel")
        try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        let locked = src.appendingPathComponent("projects/Demo/tasks/V-1.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }
        try XCTSkipIf(FileManager.default.isReadableFile(atPath: locked.path), "root reads files without rights")

        XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: dst.path)) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("projects/Demo/tasks/V-1.md"), text)
            XCTAssertTrue(text.contains("das Ziel wurde wieder geleert"), text)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dst.path), [])
        XCTAssertEqual(RelayboxConfig.load()?.poolPath, src.path)

        // a folder an earlier, broken-off move left behind is cleaned up, not taken for content
        try FileManager.default.createDirectory(at: dst.appendingPathComponent(".relaybox-umzug-alt/x"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        let report = try PoolMigration.movePool(from: src.path, to: dst.path)
        XCTAssertEqual(report.copiedFiles, files.count)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dst.path).sorted(), ["inbox", "organize.json", "projects", "projects.conf"])
        XCTAssertEqual(RelayboxConfig.load()?.poolPath, report.to)
    }
    #endif

    func testPoolMigrationNamesTheFileThatArrivedIncomplete() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-ver-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let a = base.appendingPathComponent("a"), b = base.appendingPathComponent("b")
        for dir in [a, b] { try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true) }
        try "vollständig".write(to: a.appendingPathComponent("sub/f.md"), atomically: true, encoding: .utf8)
        try "voll".write(to: b.appendingPathComponent("sub/f.md"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try PoolMigration.verifyCopy(files: ["sub/f.md"], from: a, to: b)) { error in
            XCTAssertEqual(error.localizedDescription,
                           "Prüfung fehlgeschlagen: sub/f.md ist im Ziel nicht vollständig angekommen. Der alte Pool bleibt unverändert, das Ziel wurde wieder geleert.")
        }
        try "vollständig".write(to: b.appendingPathComponent("sub/f.md"), atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try PoolMigration.verifyCopy(files: ["sub/f.md"], from: a, to: b))
        XCTAssertThrowsError(try PoolMigration.verifyCopy(files: ["fehlt.md"], from: a, to: b))
    }

    func testMachineNameFromTheConfigIsCleanedUpForTheRef() {
        let clean = RelayboxConfig.sanitizedMachineName
        XCTAssertEqual(clean("Mac von Anna"), "Mac-von-Anna")
        XCTAssertEqual(clean("buero/mac"), "buero-mac")
        XCTAssertEqual(clean("  "), "")
        XCTAssertEqual(clean("mac_mini-2"), "mac_mini-2")
        XCTAssertEqual(clean("mac.mini"), "mac.mini")
        XCTAssertEqual(clean("  mac  "), "mac")
        let odd = clean(".x..y.lock")
        XCTAssertFalse(odd.hasPrefix("."), odd)
        XCTAssertFalse(odd.contains(".."), odd)
        XCTAssertFalse(odd.hasSuffix(".lock"), odd)
        XCTAssertFalse(odd.isEmpty)
        XCTAssertEqual(clean("x.lock."), "x-lock")
        XCTAssertEqual(clean("..."), "-")
        XCTAssertEqual(clean("."), "")
        XCTAssertEqual(clean("a~b^c:d?e*f[g\\h@{i"), "a-b-c-d-e-f-g-h--i")

        let parsed = GitSync.parseParkRef(GitSync.parkRef(machine: clean("buero/mac"), branch: "feature/x"))
        XCTAssertEqual(parsed?.machine, "buero-mac")
        XCTAssertEqual(parsed?.branch, "feature/x")

        // the config keeps (and so saves) the clean name; nothing left gives the default name
        XCTAssertEqual(RelayboxConfig(poolPath: "/p", projectsDir: "/d", machineName: "Mac von Anna").machineName, "Mac-von-Anna")
        XCTAssertEqual(RelayboxConfig(poolPath: "/p", projectsDir: "/d", machineName: " / ").machineName, "-")
        XCTAssertEqual(RelayboxConfig(poolPath: "/p", projectsDir: "/d", machineName: " . ").machineName,
                       RelayboxConfig.defaultMachineName())
        let host = RelayboxConfig.defaultMachineName()
        XCTAssertFalse(host.isEmpty)
        XCTAssertFalse(host.contains("."), "the default name keeps turning dots into -")
        XCTAssertEqual(clean(host), host)
    }

    /// The version stands in two places by hand: the core (`rb --version`, the update check) and `App/project.yml`
    /// (`MARKETING_VERSION`, what the app shows and compares). They must never drift apart.
    func testAppVersionMatchesCore() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let yml = try String(contentsOf: repo.appendingPathComponent("App/project.yml"), encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"^\s*MARKETING_VERSION:\s*"([^"]+)"\s*$"#, options: [.anchorsMatchLines])
        let range = NSRange(yml.startIndex..., in: yml)
        guard let match = regex.firstMatch(in: yml, range: range), let r = Range(match.range(at: 1), in: yml) else {
            return XCTFail("App/project.yml enthält keine Zeile MARKETING_VERSION: \"<Fassung>\"")
        }
        XCTAssertEqual(String(yml[r]), RelayboxVersion.current,
                       "MARKETING_VERSION in App/project.yml und RelayboxVersion.current müssen gleich sein")
    }

    func testVersionComparison() {
        XCTAssertTrue(GitHubUpdater.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0", than: "1.0.9"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(GitHubUpdater.isNewer("0.9.9", than: "1.0.0"))
    }

    /// The app's update search (`GitHubUpdater.check`) reads GitHub's answer with `evaluate` – tested without network.
    func testEvaluateGitHubAnswer() {
        func answer(_ tag: String) -> Data {
            Data("""
            {"tag_name": "\(tag)", "name": "Relaybox \(tag)", "body": "Neu", "html_url": "https://github.com/beispiel/relaybox/releases/tag/\(tag)",
             "assets": [{"name": "Relaybox-1.1.0.zip", "browser_download_url": "https://github.com/beispiel/relaybox/releases/download/x.zip"}]}
            """.utf8)
        }
        XCTAssertEqual(GitHubUpdater.evaluate(status: 404, data: answer("v1.1.0"), currentVersion: "1.0.0"), .failed)
        XCTAssertEqual(GitHubUpdater.evaluate(status: 200, data: answer("v1.0.0"), currentVersion: "1.0.0"), .upToDate)
        XCTAssertEqual(GitHubUpdater.evaluate(status: 200, data: answer("v0.9.0"), currentVersion: "1.0.0"), .upToDate)
        guard case .available(let info) = GitHubUpdater.evaluate(status: 200, data: answer("v1.1.0"), currentVersion: "1.0.0") else {
            return XCTFail("1.1.0 is newer than 1.0.0")
        }
        XCTAssertEqual(info.version, "1.1.0")
        XCTAssertEqual(info.pageURL.absoluteString, "https://github.com/beispiel/relaybox/releases/tag/v1.1.0")
        XCTAssertNotNil(info.downloadURL)
        // GitHub lists assets by name: the Windows package can come first – the app still takes the Mac ZIP
        let both = Data("""
        {"tag_name": "v1.2.0", "html_url": "https://github.com/beispiel/relaybox/releases/tag/v1.2.0", "assets": [
         {"name": "rb-windows-x64.zip", "browser_download_url": "https://example.invalid/win.zip"},
         {"name": "Relaybox-1.2.0.zip", "browser_download_url": "https://example.invalid/mac.zip"}]}
        """.utf8)
        guard case .available(let two) = GitHubUpdater.evaluate(status: 200, data: both, currentVersion: "1.1.0") else {
            return XCTFail("1.2.0 is newer than 1.1.0")
        }
        XCTAssertEqual(two.downloadURL?.absoluteString, "https://example.invalid/mac.zip")
        let onlyWindows = Data("""
        {"tag_name": "v1.2.0", "html_url": "https://github.com/beispiel/relaybox/releases/tag/v1.2.0", "assets": [
         {"name": "Relaybox-windows-x64.zip", "browser_download_url": "https://example.invalid/win.zip"}]}
        """.utf8)
        guard case .available(let win) = GitHubUpdater.evaluate(status: 200, data: onlyWindows, currentVersion: "1.1.0") else {
            return XCTFail("1.2.0 is newer than 1.1.0")
        }
        XCTAssertNil(win.downloadURL, "no Mac ZIP: the app links the release page instead")
        XCTAssertEqual(GitHubUpdater.evaluate(status: 200, data: Data("{kaputt".utf8), currentVersion: "1.0.0"), .failed)
        XCTAssertEqual(GitHubUpdater.evaluate(status: 200, data: Data(), currentVersion: "1.0.0"), .failed)
    }

    #if canImport(Darwin)
    /// Nobody answers (a closed local port, never GitHub): the search says it failed instead of „up to date“.
    func testCheckWithoutAnswerFails() async {
        let result = await GitHubUpdater.check(currentVersion: "1.0.0", repo: "beispiel/relaybox", apiBase: "http://127.0.0.1:9")
        XCTAssertEqual(result, .failed)
    }
    #endif

    func testLatestVersionFromTagList() {
        let list = "abc1\trefs/tags/v1.0.0\nabc2\trefs/tags/v1.2.0\nabc3\trefs/tags/v1.10.0\n"
            + "abc4\trefs/tags/v2.0.0-beta\nabc5\trefs/tags/sonstiges\nabc6\trefs/tags/v3.x\nabc7\trefs/tags/v\n"
        XCTAssertEqual(GitHubUpdater.latestVersion(fromTagList: list), "1.10.0")
        XCTAssertEqual(GitHubUpdater.latestVersion(fromTagList: "abc\trefs/tags/v1.0.0"), "1.0.0")
        XCTAssertNil(GitHubUpdater.latestVersion(fromTagList: ""))
        XCTAssertNil(GitHubUpdater.latestVersion(fromTagList: "abc\trefs/tags/v2.0.0-rc1\n"))
    }

    /// `rb update` asks with git: GitHub is redirected to a local bare repo here (never the real one).
    func testCheckViaGitFindsTheNewerTag() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let repo = tmp.appendingPathComponent("gh/beispiel/relaybox.git"), work = tmp.appendingPathComponent("work")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        func git(_ args: [String], _ dir: URL) {
            let r = GitSync.runGit(["-c", "user.name=T", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false"] + args,
                                   cwd: dir.path)
            XCTAssertTrue(r.ok, "git \(args): \(r.stderr)")
        }
        git(["init", "-q", "--bare"], repo)
        git(["init", "-q"], work)
        git(["commit", "-q", "--allow-empty", "-m", "x"], work)
        for tag in ["v1.0.0", "v1.1.0", "v1.2.0-beta"] { git(["tag", tag], work) }
        git(["push", "-q", repo.path, "--tags"], work)
        env.set("GIT_CONFIG_COUNT", "1")
        env.set("GIT_CONFIG_KEY_0", "url.\(TestEnvironment.insteadOfAddress(tmp.appendingPathComponent("gh"))).insteadOf")
        env.set("GIT_CONFIG_VALUE_0", "https://github.com/")

        XCTAssertEqual(try GitHubUpdater.checkViaGit(currentVersion: "1.0.0", repo: "beispiel/relaybox").get(), "1.1.0")
        XCTAssertNil(try GitHubUpdater.checkViaGit(currentVersion: "1.1.0", repo: "beispiel/relaybox").get())
        guard case .failure(let problem) = GitHubUpdater.checkViaGit(currentVersion: "1.0.0", repo: "beispiel/fehlt") else {
            return XCTFail("a missing repo is an error")
        }
        XCTAssertFalse(problem.reason.isEmpty)
    }

    func testVersionComparisonWithPreReleases() {
        // the finished version is newer than its pre-release; a pre-release is only offered to pre-release users
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0", than: "1.1.0-beta"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.1.0-beta", than: "1.0.0"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0-beta.2", than: "1.1.0-beta.1"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0-beta.10", than: "1.1.0-beta.2"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.1.0-beta.2", than: "1.1.0-beta.10"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0-rc1", than: "1.1.0-beta.10"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.2.0-beta", than: "1.1.0-beta"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.2.0-beta", than: "1.2.0"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.1.0-beta", than: "1.1.0-beta"))
        // prefix, missing places, more than one digit, extra text after the number
        XCTAssertTrue(GitHubUpdater.isNewer("v1.0.1", than: "1.0.0"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(GitHubUpdater.isNewer("2.0", than: "1.9.9"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.0.1 (2)", than: "1.0.0"))
    }
}

final class AIRunnerArgumentTests: XCTestCase {
    private let env = TestEnvironment()

    override func tearDown() {
        env.restore()
        super.tearDown()
    }

    // Windows: die Attrappen sind sh-Skripte mit Ausführungsrecht; unter Windows findet findBinary nur .exe/.cmd – ausgenommen (Suche im Windows-Stil: ShellTests).
    #if !os(Windows)
    /// The app's „Mit KI bearbeiten“ buttons pick from `installedDrives`: only executables in the given folders count.
    func testInstalledDrivesLooksOnlyInTheGivenFolders() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-drives-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(AIRunner.installedDrives(searchPaths: [dir.path]), [])

        // not executable: not installed
        let claude = dir.appendingPathComponent("claude")
        try Data("#!/bin/sh\n".utf8).write(to: claude)
        XCTAssertEqual(AIRunner.installedDrives(searchPaths: [dir.path]), [])

        let codex = dir.appendingPathComponent("codex")
        try Data("#!/bin/sh\n".utf8).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex.path)
        XCTAssertEqual(AIRunner.installedDrives(searchPaths: [dir.path]), [.codex])
        XCTAssertEqual(AIRunner.findBinary("codex", searchPaths: ["", dir.path]), codex.path)
        XCTAssertNil(AIRunner.findBinary("agy", searchPaths: [dir.path]))
    }
    #endif

    func testArgumentsPerDrive() {
        // Antigravity has no `chat` subcommand: one-shot is the top-level -p, a first interactive prompt is -i.
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Prüfe", interactive: false),
                       ["--settings", AIRunner.agyAllCommands, "-p", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Baue", interactive: true), ["-i", "Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Prüfe", interactive: false), ["-p", "Prüfe", "--allowedTools", "Bash"])
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Baue", interactive: true), ["Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Prüfe", interactive: false), ["exec", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Baue", interactive: true), ["Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "Prüfe", interactive: false), ["-p", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "Baue", interactive: true), ["-i", "Baue"])
        // may the reviewer run commands (tests)? only the switches that were tried out
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "p", interactive: false, allowCommands: true), ["-p", "p", "--allowedTools", "Bash"])
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "p", interactive: false, allowCommands: false), ["-p", "p"])
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "p", interactive: false, allowCommands: true),
                       ["--settings", AIRunner.agyAllCommands, "-p", "p"])
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "p", interactive: false, allowCommands: false), ["--mode", "plan", "-p", "p"])
        for allow in [true, false] {
            XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "p", interactive: false, allowCommands: allow), ["exec", "p"])
            XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "p", interactive: false, allowCommands: allow), ["-p", "p"])
            XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Baue", interactive: true, allowCommands: allow), ["Baue"])
            XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Baue", interactive: true, allowCommands: allow), ["-i", "Baue"])
        }
        XCTAssertTrue(AIRunner.controlsCommandRights(.claude))
        XCTAssertTrue(AIRunner.controlsCommandRights(.agy))
        XCTAssertFalse(AIRunner.controlsCommandRights(.codex))
        XCTAssertFalse(AIRunner.controlsCommandRights(.copilot))
        for d in DriveKind.allCases {
            XCTAssertEqual(AIRunner.arguments(for: d, prompt: nil, interactive: true), [])
            XCTAssertFalse(AIRunner.arguments(for: d, prompt: "x", interactive: false).contains("chat"))
        }
    }

    func testAPromptIsNeverReadAsAnOption() throws {
        // the prompt follows -p / -i / exec; claude's interactive call and codex's are the prompt alone
        func prompt(_ args: [String]) -> String? {
            if let i = args.firstIndex(where: { ["-p", "-i", "exec"].contains($0) }), i + 1 < args.count { return args[i + 1] }
            return args.count == 1 ? args[0] : nil
        }
        for d in DriveKind.allCases {
            for interactive in [true, false] {
                for allow in [true, false] {
                    let plain = AIRunner.arguments(for: d, prompt: "Baue V-2\n\n- Liste", interactive: interactive, allowCommands: allow)
                    XCTAssertEqual(prompt(plain), "Baue V-2\n\n- Liste", "a normal prompt stays byte for byte")
                    for p in ["--foo", "-p x", "  \n--dangerously-skip-permissions\n\nRest"] {
                        let args = AIRunner.arguments(for: d, prompt: p, interactive: interactive, allowCommands: allow)
                        let carrier = try XCTUnwrap(prompt(args))
                        XCTAssertFalse(carrier.hasPrefix("-"), "\(d) interactive=\(interactive): \(args)")
                        XCTAssertTrue(carrier.hasPrefix(" -"), carrier)
                    }
                    XCTAssertEqual(prompt(AIRunner.arguments(for: d, prompt: "--foo", interactive: interactive, allowCommands: allow)), " --foo")
                }
            }
        }
    }

    // MARK: AIRunner – model as a start option of its own (RF-76)

    func testModelArgumentsPerDrive() throws {
        let opus = try XCTUnwrap(ModelName("opus"))
        XCTAssertEqual(AIRunner.modelArguments(for: .claude, model: opus), ["--model", "opus"])
        XCTAssertEqual(AIRunner.modelArguments(for: .agy, model: opus), ["--model", "opus"])
        XCTAssertEqual(AIRunner.modelArguments(for: .copilot, model: opus), ["--model", "opus"])
        XCTAssertEqual(AIRunner.modelArguments(for: .codex, model: opus), ["-m", "opus"])
        for d in DriveKind.allCases {
            XCTAssertEqual(AIRunner.modelArguments(for: d, model: nil), [], "no model: nothing is passed")
            XCTAssertTrue(AIRunner.takesModel(d))
        }
        XCTAssertNil(ModelName("-x"), "a model that would read as an option can't even be made")
        XCTAssertEqual(AIRunner.modelNotTakenMessage(.agy),
                       "Antigravity (Gemini) nimmt kein Modell als Startangabe an – sie läuft mit dem Modell, das dort eingestellt ist.")
    }

    /// Every AI × interactive with/without prompt and one-shot with/without command rights × with/without model.
    func testArgumentsWithModelTable() throws {
        let m = try XCTUnwrap(ModelName("claude-opus-5-5"))
        typealias Row = (DriveKind, String?, Bool, Bool, [String], [String])  // drive, prompt, interactive, allow, without, with
        let rows: [Row] = [
            (.claude, "Baue", true, true, ["Baue"], ["--model", "claude-opus-5-5", "Baue"]),
            (.claude, nil, true, true, [], ["--model", "claude-opus-5-5"]),
            (.claude, "Prüfe", false, true, ["-p", "Prüfe", "--allowedTools", "Bash"],
             ["--model", "claude-opus-5-5", "-p", "Prüfe", "--allowedTools", "Bash"]),
            (.claude, "Prüfe", false, false, ["-p", "Prüfe"], ["--model", "claude-opus-5-5", "-p", "Prüfe"]),
            (.codex, "Baue", true, true, ["Baue"], ["-m", "claude-opus-5-5", "Baue"]),
            (.codex, nil, true, false, [], ["-m", "claude-opus-5-5"]),
            (.codex, "Prüfe", false, true, ["exec", "Prüfe"], ["exec", "-m", "claude-opus-5-5", "Prüfe"]),
            (.codex, "Prüfe", false, false, ["exec", "Prüfe"], ["exec", "-m", "claude-opus-5-5", "Prüfe"]),
            (.agy, "Baue", true, true, ["-i", "Baue"], ["--model", "claude-opus-5-5", "-i", "Baue"]),
            (.agy, nil, true, true, [], ["--model", "claude-opus-5-5"]),
            (.agy, "Prüfe", false, true, ["--settings", AIRunner.agyAllCommands, "-p", "Prüfe"],
             ["--model", "claude-opus-5-5", "--settings", AIRunner.agyAllCommands, "-p", "Prüfe"]),
            (.agy, "Prüfe", false, false, ["--mode", "plan", "-p", "Prüfe"],
             ["--model", "claude-opus-5-5", "--mode", "plan", "-p", "Prüfe"]),
            (.copilot, "Baue", true, true, ["-i", "Baue"], ["--model", "claude-opus-5-5", "-i", "Baue"]),
            (.copilot, nil, true, true, [], ["--model", "claude-opus-5-5"]),
            (.copilot, "Prüfe", false, true, ["-p", "Prüfe"], ["--model", "claude-opus-5-5", "-p", "Prüfe"]),
            (.copilot, "Prüfe", false, false, ["-p", "Prüfe"], ["--model", "claude-opus-5-5", "-p", "Prüfe"]),
        ]
        for (d, prompt, interactive, allow, without, with) in rows {
            let label = "\(d) prompt=\(prompt ?? "nil") interactive=\(interactive) allow=\(allow)"
            XCTAssertEqual(AIRunner.arguments(for: d, prompt: prompt, interactive: interactive, allowCommands: allow), without,
                           label)
            XCTAssertEqual(AIRunner.arguments(for: d, prompt: prompt, interactive: interactive, allowCommands: allow,
                                              model: nil), without, label + " – nil model is the same as before")
            let args = AIRunner.arguments(for: d, prompt: prompt, interactive: interactive, allowCommands: allow, model: m)
            XCTAssertEqual(args, with, label)
            // the model is exactly one element right after its option, and it comes before the prompt
            let option = try XCTUnwrap(args.firstIndex { $0 == "--model" || $0 == "-m" }, label)
            XCTAssertEqual(args[option + 1], "claude-opus-5-5", label)
            XCTAssertEqual(args.filter { $0.contains("claude-opus-5-5") }.count, 1, label)
            if let prompt, let p = args.firstIndex(of: prompt) { XCTAssertLessThan(option, p, label) }
        }
    }

    func testAPromptThatLooksLikeTheModelOptionStaysAPrompt() throws {
        let m = try XCTUnwrap(ModelName("opus"))
        for d in DriveKind.allCases {
            for interactive in [true, false] {
                let args = AIRunner.arguments(for: d, prompt: "--model x", interactive: interactive, model: m)
                XCTAssertTrue(args.contains(" --model x"), "\(d): \(args)")
                XCTAssertEqual(args.filter { $0 == "--model" || $0 == "-m" }.count, 1, "\(d): \(args)")
            }
        }
        // Claude Design: --model before "/design …"
        let design = DesignDrive.claudeDesign
        XCTAssertEqual(AIRunner.arguments(for: design.cli, prompt: design.firstPrompt(brief: "Startseite"), interactive: true, model: m),
                       ["--model", "opus", "/design Startseite"])
    }

    #if !os(Windows)
    /// With the stubs of scripts/pruef-attrappen/ki first in PATH, claude and codex see the model as separate elements.
    /// Nothing starts unless `findBinary` finds the stub – never a real AI CLI.
    func testStubsReceiveTheModelAsSeparateArguments() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let stubs = root.appendingPathComponent("scripts/pruef-attrappen/ki").path
        let work = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-ki-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let log = work.appendingPathComponent("ki.log")
        env.set("PATH", stubs)
        env.set("KI_ATTRAPPE_LOG", log.path)
        env.set("KI_ATTRAPPE_AUSGABE", nil)
        env.set("KI_ATTRAPPE_EXIT", nil)
        for d in [DriveKind.claude, .codex] {
            guard AIRunner.findBinary(d.binaryName) == stubs + "/" + d.binaryName else {
                return XCTFail("\(d.binaryName) is not the stub (\(AIRunner.findBinary(d.binaryName) ?? "nicht gefunden")) – nothing started")
            }
        }
        let model = try XCTUnwrap(ModelName("opus"))
        let claude = AIRunner.runPrompt(drive: .claude, cwd: work.path, prompt: "Prüfe V-1", allowCommands: false, model: model)
        XCTAssertEqual(claude.exitCode, 0, claude.stderr)
        let codexModel = try XCTUnwrap(ModelName("gpt-x.1"))
        let codex = AIRunner.runPrompt(drive: .codex, cwd: work.path, prompt: "Prüfe V-1", model: codexModel)
        XCTAssertEqual(codex.exitCode, 0, codex.stderr)

        let calls = try String(contentsOf: log, encoding: .utf8).components(separatedBy: "--- ").filter { !$0.isEmpty }
        func arguments(_ call: String) -> (String, [String]) {
            let name = String(call.prefix { $0 != "\n" })
            let rest = call.dropFirst(name.count + 1)
            var args = rest.components(separatedBy: "\u{0}")
            args.removeLast()  // the line break after the last NUL
            return (name, args)
        }
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(arguments(calls[0]).0, "claude")
        XCTAssertEqual(arguments(calls[0]).1, ["--model", "opus", "-p", "Prüfe V-1"])
        XCTAssertEqual(arguments(calls[1]).0, "codex")
        XCTAssertEqual(arguments(calls[1]).1, ["exec", "-m", "gpt-x.1", "Prüfe V-1"])
    }
    #endif
}
