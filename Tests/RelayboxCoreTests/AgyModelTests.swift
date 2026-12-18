import Foundation
import XCTest
@testable import RelayboxCore

/// Antigravity with a model of another vendor: `agy models` (1.5.32) also lists Claude models (`claude-opus-5-5-high`).
/// Started with one, agy is that vendor too – as a builder and as a reviewer (cross review, „anderer Hersteller“).
final class AgyModelTests: XCTestCase {
    private var allInstalled: [DriveKind: AIRunner.FoundTool] {
        Dictionary(uniqueKeysWithValues: DriveKind.allCases.map { ($0, AIRunner.FoundTool(path: "/opt/ki/\($0.binaryName)", kind: .executable)) })
    }

    func testAgySessionWithAModelOfAClearVendorCountsForThatVendorToo() {
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy)), [.google])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy, model: "gemini-x")), [.google])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy, model: "auto")), [.google])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy, model: "claude-opus-5-5-high")),
                       [.google, .anthropic])
        XCTAssertEqual(DriveRules.families(ofSession: DeveloperSession(drive: .agy, model: "gpt-x")), [.google, .openai])
    }

    func testBuiltByAgyWithAClaudeModelClaudeMayNotReview() {
        let built = [DeveloperSession(drive: .agy, model: "claude-sonnet-5-5-medium")]
        XCTAssertFalse(DriveRules.canReview(reviewer: .claude, sessions: built))
        XCTAssertTrue(DriveRules.canReview(reviewer: .codex, sessions: built))
        XCTAssertEqual(DriveRules.allowedReviewDrives(sessions: built), [.codex])
        XCTAssertEqual(DriveRules.defaultReviewer(forSessions: built, configured: .claude), .codex)
        // without a model agy stays Google: Claude may review (Relaybox can't see agy's own setting)
        XCTAssertTrue(DriveRules.canReview(reviewer: .claude, sessions: [DeveloperSession(drive: .agy)]))
    }

    func testAgyWithAClaudeModelDoesNotReviewClaudesWork() {
        let built = [DeveloperSession(drive: .claude)]
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, sessions: built))
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, sessions: built, reviewerModel: "gemini-x"))
        XCTAssertFalse(DriveRules.canReview(reviewer: .agy, sessions: built, reviewerModel: "claude-opus-5-5-high"))
        // the model of another vendor than the builder's is fine
        XCTAssertTrue(DriveRules.canReview(reviewer: .agy, sessions: built, reviewerModel: "gpt-x"))
        XCTAssertFalse(DriveRules.canReview(reviewer: .agy, sessions: [DeveloperSession(drive: .codex)], reviewerModel: "gpt-x"))

        XCTAssertEqual(DriveRules.reviewerModelProblem(reviewer: .agy, model: "claude-opus-5-5-high", sessions: built),
                       "Antigravity läuft hier mit einem Claude-Modell und darf deshalb keine Arbeit von Claude prüfen.")
        XCTAssertEqual(DriveRules.reviewerModelProblem(reviewer: .agy, model: "gpt-x", sessions: [DeveloperSession(drive: .codex)]),
                       "Antigravity läuft hier mit einem OpenAI-Modell und darf deshalb keine Arbeit von OpenAI prüfen.")
        XCTAssertNil(DriveRules.reviewerModelProblem(reviewer: .agy, model: "gemini-x", sessions: built))
        XCTAssertNil(DriveRules.reviewerModelProblem(reviewer: .agy, model: nil, sessions: built))
        XCTAssertNil(DriveRules.reviewerModelProblem(reviewer: .codex, model: "claude-x", sessions: built))
        // not allowed anyway (Google built): that is the usual rule, not the model's
        XCTAssertNil(DriveRules.reviewerModelProblem(reviewer: .agy, model: "claude-x", sessions: [DeveloperSession(drive: .agy)]))
    }

    func testChooseReviewerHonoursTheReviewersModel() {
        let built = [DeveloperSession(drive: .claude)]
        let models: (DriveKind) -> String? = { $0 == .agy ? "claude-opus-5-5-low" : nil }
        // configured agy with a Claude model gives way to the next allowed reviewer
        XCTAssertEqual(ReviewRun.chooseReviewer(developerSessions: built, configured: .agy, installed: allInstalled, explicit: nil,
                                                reviewerModels: models, style: .posix), .success(.codex))
        XCTAssertEqual(AIRunner.reviewerPick(sessions: built, configured: .agy, reviewerModels: models, tools: allInstalled,
                                             style: .posix), .chosen(.codex))
        // named (`--mit agy`): the sentence, exit code 2
        let named = ReviewRun.chooseReviewer(developerSessions: built, configured: .codex, installed: allInstalled, explicit: .agy,
                                             reviewerModels: models, style: .posix)
        XCTAssertEqual(named, .failure(.modelOfBuilderVendor(
            reviewer: .agy, message: "Antigravity läuft hier mit einem Claude-Modell und darf deshalb keine Arbeit von Claude prüfen.")))
        if case .failure(let problem) = named { XCTAssertEqual(problem.exitCode, 2) }
        // with a Gemini model, or none, agy reviews as before
        XCTAssertEqual(ReviewRun.chooseReviewer(developerSessions: built, configured: .agy, installed: allInstalled, explicit: .agy,
                                                reviewerModels: { _ in "gemini-x" }, style: .posix), .success(.agy))
        XCTAssertEqual(ReviewRun.chooseReviewer(developerSessions: built, configured: .agy, installed: allInstalled, explicit: nil,
                                                style: .posix), .success(.agy))
        // Claude and Codex built: only agy would be left, and it runs a Claude model – nobody may review
        let both = [DeveloperSession(drive: .claude), DeveloperSession(drive: .codex)]
        XCTAssertEqual(ReviewRun.chooseReviewer(developerSessions: both, configured: .agy, installed: allInstalled, explicit: nil,
                                                reviewerModels: models, style: .posix), .failure(.noneAllowed))
    }
}
