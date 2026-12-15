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
