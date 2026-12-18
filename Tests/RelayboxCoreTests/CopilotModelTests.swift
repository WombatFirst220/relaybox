import Foundation
import XCTest
@testable import RelayboxCore

/// Cross review with the model a session was started with (RF-80): the vendor of a Copilot session from its model name.
final class CopilotModelTests: XCTestCase {
    typealias Family = DriveRules.ProviderFamily

    func testFamilyOfModelName() {
        let table: [(String, Family?)] = [
            ("claude-opus-5-5", .anthropic), ("Claude-Sonnet", .anthropic),
            ("gpt-x", .openai), ("GPT-5", .openai), ("codex-mini", .openai), ("chatgpt-x", .openai),
            ("o3", .openai), ("o4-mini", .openai), ("gemini-x", .google), ("Gemini-2", .google),
            ("opus", nil), ("oracle", nil), ("o", nil), ("anbieter/claude-x", nil), ("fusion", nil), ("auto", nil), ("", nil),
        ]
        for (name, family) in table {
            XCTAssertEqual(DriveRules.family(ofModel: name), family, name)
        }
    }

    func testFamiliesOfSession() {
        // the vendor of Claude Code and Codex doesn't depend on the model (Antigravity: AgyModelTests)
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .claude, model: "gpt-x")), [.anthropic])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .codex, model: "claude-x")), [.openai])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy)), [.google])
        // Copilot: no or an unclear model → the cautious set as before
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot)), DriveRules.families(of: .copilot))
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot, model: "auto")), [.anthropic, .openai])
        // a model of a clear vendor widens the cautious set, it only narrows it after confirmation
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot, model: "gemini-x")),
                       [.anthropic, .openai, .google])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot, model: "claude-x")), [.anthropic, .openai])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot, model: "claude-x"),
                                           confirmedCopilotFamily: .anthropic), [.anthropic])
        // a confirmation of another vendor doesn't count
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .copilot, model: "claude-x"),
                                           confirmedCopilotFamily: .google), [.anthropic, .openai])
    }

    func testReviewersForCopilotSessions() {
        let gemini = [DeveloperSession(drive: .copilot, model: "gemini-x")]
        XCTAssertFalse(DriveRules.canReview(reviewer: .agy, sessions: gemini))
        XCTAssertEqual(DriveRules.allowedReviewDrives(sessions: gemini), [])
        XCTAssertNil(DriveRules.defaultReviewer(forSessions: gemini, configured: .agy))

        let claude = [DeveloperSession(drive: .copilot, model: "claude-x")]
        // without confirmation: as today (only Antigravity)
        XCTAssertEqual(DriveRules.allowedReviewDrives(sessions: claude), DriveRules.allowedReviewDrives(developedWith: [.copilot]))
        XCTAssertEqual(DriveRules.allowedReviewDrives(sessions: claude), [.agy])
        // confirmed (model not switched): Codex and Antigravity may
        XCTAssertEqual(DriveRules.allowedReviewDrives(sessions: claude, confirmedCopilotFamily: .anthropic), [.codex, .agy])
        XCTAssertEqual(DriveRules.defaultReviewer(forSessions: claude, configured: .codex, confirmedCopilotFamily: .anthropic), .codex)
        XCTAssertEqual(DriveRules.defaultReviewer(forSessions: claude, configured: .codex), .agy)
        // Copilot never reviews, also not with a model
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, sessions: []))
        XCTAssertFalse(DriveRules.canReview(reviewer: .copilot, sessions: [DeveloperSession(drive: .claude)],
                                            confirmedCopilotFamily: .anthropic))
        // Claude Code with any model name stays Anthropic
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, sessions: [DeveloperSession(drive: .claude, model: "gpt-x")]))
        XCTAssertTrue(DriveRules.canReview(reviewer: .codex, sessions: [DeveloperSession(drive: .claude, model: "gpt-x")]))
        // the configuration picks the reviewer from the sessions as well
        let config = CLIDriveConfig(develop: .copilot, review: .agy)
        XCTAssertNil(config.effectiveReview(sessions: gemini))
        XCTAssertEqual(config.effectiveReview(sessions: claude, confirmedCopilotFamily: .anthropic), .agy)
    }

    func testWhatRbPruefenHasToSettle() {
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .claude, model: "opus")]), .none)
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .copilot)]), .needsVendor)
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .copilot, model: "fusion")]), .needsVendor)
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .copilot, model: "claude-x"), DeveloperSession(drive: .copilot)]),
                       .needsVendor)
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .codex), DeveloperSession(drive: .copilot, model: "claude-x")]),
                       .confirm(models: ["claude-x"], family: .anthropic))
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .copilot, model: "claude-a"),
                                                DeveloperSession(drive: .copilot, model: "claude-b")]),
                       .confirm(models: ["claude-a", "claude-b"], family: .anthropic))
        XCTAssertEqual(DriveRules.copilotCheck([DeveloperSession(drive: .copilot, model: "claude-x"),
                                                DeveloperSession(drive: .copilot, model: "gpt-x")]), .cautious)
    }

    func testDeveloperSessionsFromNotes() {
        var item = WorkItem(project: "wetterstation", title: "Regenmenge")
        item.notes = [
            ItemNote(machine: "m", text: "[entwickelt-mit:claude] Sitzung gestartet"),
            ItemNote(machine: "m", text: "[pruefung:ok:codex] (Modell: gpt-x) Gut"),
            ItemNote(machine: "m", text: "[entwickelt-mit:copilot] Sitzung gestartet (Modell: claude-x)"),
            ItemNote(machine: "m", text: "[entwickelt-mit:codex] Design-Sitzung gestartet (Modell: gpt-y)"),
            ItemNote(machine: "m", text: "[entwickelt-mit:copilot] Sitzung gestartet (Modell: gemini-x)"),
            ItemNote(machine: "m", text: "[entwickelt-mit:copilot] Sitzung gestartet (Modell: claude-x · ab: 1a2b3c4d)"),
        ]
        XCTAssertEqual(item.developerSessions, [
            DeveloperSession(drive: .codex, model: "gpt-y"),
            DeveloperSession(drive: .copilot, model: "gemini-x"),
            DeveloperSession(drive: .copilot, model: "claude-x"),
        ])
        XCTAssertEqual(item.developerDrives, [.codex, .copilot])
        // nothing built since the last passed review: that review's builders count
        var reviewed = WorkItem(project: "wetterstation", title: "Regenmenge")
        reviewed.notes = Array(item.notes.prefix(2))
        XCTAssertEqual(reviewed.developerSessions, [DeveloperSession(drive: .claude)])
    }

    func testReviewedSessions() {
        let recorded = [DeveloperSession(drive: .copilot, model: "claude-x"), DeveloperSession(drive: .claude)]
        XCTAssertEqual(DriveRules.reviewedSessions(recorded: recorded, session: nil, override: .agy, configured: .claude),
                       [DeveloperSession(drive: .agy)])
        XCTAssertEqual(DriveRules.reviewedSessions(recorded: recorded, session: DeveloperSession(drive: .copilot, model: "claude-x"),
                                                   override: nil, configured: .claude),
                       [DeveloperSession(drive: .claude), DeveloperSession(drive: .copilot, model: "claude-x")])
        XCTAssertEqual(DriveRules.reviewedSessions(recorded: [], session: nil, override: nil, configured: .codex),
                       [DeveloperSession(drive: .codex)])
    }

    /// The project's builder is the yardstick for an item without a session note (F-14): Copilot only in one project.
    func testCopilotRuleFollowsTheProjectsBuilder() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-copilot-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pool = TaskPool(poolPath: tmp.path, machineName: "buero-mac")
        try pool.setProjectDrive("copilot", role: .bauen, project: "wetterstation", installed: DriveKind.allCases)
        let item = WorkItem(project: "wetterstation", title: "Regenmenge")
        func sessions(in project: String) -> [DeveloperSession] {
            DriveRules.reviewedSessions(recorded: item.developerSessions, session: nil, override: nil,
                                        configured: pool.drives(project: project).config.develop)
        }
        XCTAssertEqual(sessions(in: "wetterstation"), [DeveloperSession(drive: .copilot)])
        XCTAssertEqual(DriveRules.copilotCheck(sessions(in: "wetterstation")), .needsVendor)
        XCTAssertEqual(sessions(in: "rezeptbuch"), [DeveloperSession(drive: .claude)])
        XCTAssertEqual(DriveRules.copilotCheck(sessions(in: "rezeptbuch")), .none)
        XCTAssertEqual(pool.drives(project: "rezeptbuch").config.effectiveReview(sessions: sessions(in: "rezeptbuch")), .codex)
        // a recorded session counts wherever it was started
        var built = item
        built.notes = [WorkItem.sessionNote(drive: .copilot, machine: "buero-mac", model: ModelName("gemini-x"))]
        let recorded = DriveRules.reviewedSessions(recorded: built.developerSessions, session: nil, override: nil,
                                                   configured: pool.drives(project: "rezeptbuch").config.develop)
        XCTAssertEqual(recorded, [DeveloperSession(drive: .copilot, model: "gemini-x")])
        XCTAssertNil(pool.drives(project: "rezeptbuch").config.effectiveReview(sessions: recorded))
    }
}
