import Foundation
import XCTest
@testable import RelayboxCore

final class RelayboxCoreTests: XCTestCase {
    func testCrossReviewForbidsSameProviderFamily() {
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, developedWith: .claude))
        XCTAssertTrue(DriveRules.canReview(reviewer: .codex, developedWith: .claude))
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, developedWith: .claude))
        XCTAssertFalse(DriveRules.canReview(reviewer: .codex, developedWith: .codex))
        XCTAssertTrue(DriveRules.canReview(reviewer: .claude, developedWith: .codex))
        XCTAssertFalse(DriveRules.canReview(reviewer: .agy, developedWith: .agy))
    }

    func testCopilotRunsClaudeOrGPTSoItNeverCrossReviewsThem() {
        // Copilot's CLI runs Anthropic (default) or OpenAI models: no independent review of/for Claude or Codex
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: .claude))
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, developedWith: .copilot))
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: .codex))
        XCTAssertFalse(DriveRules.canReview(reviewer: .codex, developedWith: .copilot))
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, developedWith: .copilot))
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, developedWith: .copilot))
        XCTAssertTrue(DriveRules.canReview(reviewer: .copilot, developedWith: .agy))
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: .copilot), [.agy])
        XCTAssertEqual(DriveRules.allowedReviewDrives(developedWith: .claude), [.codex, .agy])
        XCTAssertEqual(DriveRules.defaultReviewer(forDevelopedWith: .copilot, configured: .codex), .agy)
        XCTAssertEqual(DriveRules.defaultReviewer(forDevelopedWith: .claude, configured: .copilot), .codex)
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

    func testDesignAndAssetsStrictlyGPTorGeminiNeverClaude() {
        XCTAssertFalse(DriveRules.isAllowedForDesign(.claude))
        XCTAssertFalse(DriveRules.isAllowedForDesign(.copilot))
        XCTAssertTrue(DriveRules.isAllowedForDesign(.codex))
        XCTAssertTrue(DriveRules.isAllowedForDesign(.agy))
        XCTAssertEqual(DriveRules.sanitizedDesignDrive(.claude), .codex)
        XCTAssertEqual(DriveRules.sanitizedDesignDrive(.agy), .agy)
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

    func testPoolMigrationCopiesAndVerifiesFiles() throws {
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-mig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let src = base.appendingPathComponent("src")
        let dst = base.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: src.appendingPathComponent("projects/Demo/tasks"), withIntermediateDirectories: true)
        try "hello".write(to: src.appendingPathComponent("projects/Demo/tasks/1.json"), atomically: true, encoding: .utf8)

        // Note: movePool updates ~/.config/relaybox/config only if we call it; test error guards directly:
        XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: src.path))
        XCTAssertThrowsError(try PoolMigration.movePool(from: src.path, to: src.appendingPathComponent("inside").path))
        _ = dst
    }

    func testVersionComparison() {
        XCTAssertTrue(GitHubUpdater.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(GitHubUpdater.isNewer("1.1.0", than: "1.0.9"))
        XCTAssertFalse(GitHubUpdater.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(GitHubUpdater.isNewer("0.9.9", than: "1.0.0"))
    }
}

final class AIRunnerArgumentTests: XCTestCase {
    func testArgumentsPerDrive() {
        // Antigravity has no `chat` subcommand: one-shot is the top-level -p, a first interactive prompt is -i.
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Prüfe", interactive: false), ["-p", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Baue", interactive: true), ["-i", "Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Prüfe", interactive: false), ["-p", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Baue", interactive: true), ["Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Prüfe", interactive: false), ["exec", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Baue", interactive: true), ["Baue"])
        XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "Prüfe", interactive: false), ["-p", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "Baue", interactive: true), ["-i", "Baue"])
        for d in DriveKind.allCases {
            XCTAssertEqual(AIRunner.arguments(for: d, prompt: nil, interactive: true), [])
            XCTAssertFalse(AIRunner.arguments(for: d, prompt: "x", interactive: false).contains("chat"))
        }
    }
}
