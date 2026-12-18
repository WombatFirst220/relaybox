import XCTest
@testable import RelayboxCore

final class StatusRowTests: XCTestCase {
    private func row(_ project: String = "wetterstation", local: Bool = true, branch: String = "main", dirty: Int = 0,
                     ahead: Int = 0, behind: Int = 0, upstream: Bool = true, open: Int = 4) -> StatusRow {
        StatusRow(project: project, existsLocally: local, branch: branch, dirtyCount: dirty, aheadCount: ahead,
                  behindCount: behind, hasUpstream: upstream, openItems: open)
    }

    func testUnchangedAndCurrent() {
        let r = row()
        XCTAssertEqual(r.files, "unverändert")
        XCTAssertFalse(r.filesChanged)
        XCTAssertEqual(r.state, "aktuell")
        XCTAssertFalse(r.stateNeedsAttention)
        XCTAssertEqual(r.items, "4 offen")
        XCTAssertEqual(r.branch, "main")
    }

    func testItemsThatLieOnlyOnline() {
        XCTAssertNil(row().notLocal)
        let r = StatusRow(project: "wetterstation", existsLocally: true, branch: "main", dirtyCount: 0, aheadCount: 0,
                          behindCount: 0, hasUpstream: true, openItems: 4, notLocalItems: 3)
        XCTAssertEqual(r.notLocal, "3 nur online")
        XCTAssertEqual(r.items, "4 offen")
    }

    func testOneChangedFile() {
        let r = row(dirty: 1)
        XCTAssertEqual(r.files, "1 geändert")
        XCTAssertTrue(r.filesChanged)
    }

    func testAheadBehind() {
        XCTAssertEqual(row(ahead: 2).state, "2 voraus")
        XCTAssertTrue(row(ahead: 2).stateNeedsAttention)
        XCTAssertEqual(row(behind: 3).state, "3 zurück")
        XCTAssertEqual(row(ahead: 1, behind: 3).state, "1 voraus, 3 zurück")
        XCTAssertTrue(row(ahead: 1, behind: 3).stateNeedsAttention)
        XCTAssertEqual(row(ahead: 99, behind: 99).state, "99 voraus, 99 zurück")
        // even larger counts never push the next column away
        XCTAssertEqual(row(ahead: 99, behind: 999).state.count, StatusRow.stateWidth)
    }

    func testNoUpstream() {
        let r = row(upstream: false)
        XCTAssertEqual(r.state, "–")
        XCTAssertFalse(r.stateNeedsAttention)
    }

    func testNotOnThisMachine() {
        let r = row("vereinsseite", local: false, branch: "-", open: 0)
        XCTAssertFalse(r.existsLocally)
        XCTAssertEqual(r.branch, "–")
        XCTAssertFalse(r.filesChanged)
        XCTAssertFalse(r.stateNeedsAttention)
        XCTAssertEqual(r.items, "0 offen")
    }

    func testLongBranchAndProjectAreCut() {
        let r = row("ein-sehr-langer-projektname-der-nicht-passt", branch: "feature/einkaufsliste-aus-rezepten-mit-mengen")
        XCTAssertEqual(r.branch, "feature/einkaufsliste-a…")
        XCTAssertEqual(r.branch.count, StatusRow.branchWidth)
        XCTAssertEqual(r.project.count, StatusRow.projectWidth)
        XCTAssertTrue(r.project.hasSuffix("…"))
        // exactly as wide as the column: unchanged
        let exact = String(repeating: "b", count: StatusRow.branchWidth)
        XCTAssertEqual(row(branch: exact).branch, exact)
    }

    func testLineFitsHundredColumns() {
        // widest row: two spaces, the cells with one space between them, and a three-digit count
        let r = row(String(repeating: "p", count: 40), branch: String(repeating: "b", count: 40), dirty: 12345, ahead: 99, behind: 999, open: 999)
        let line = "  " + [r.project, r.branch, r.files.padding(toLength: StatusRow.filesWidth, withPad: " ", startingAt: 0),
                           r.state.padding(toLength: StatusRow.stateWidth, withPad: " ", startingAt: 0), r.items].joined(separator: " ")
        XCTAssertLessThanOrEqual(line.count, 100, line)
    }

    func testFit() {
        XCTAssertEqual(TerminalText.fit("abc", width: 3, fill: nil), "abc")
        XCTAssertEqual(TerminalText.fit("abcd", width: 3, fill: nil), "ab…")
        XCTAssertEqual(TerminalText.fit("abc", width: 0, fill: nil), "")
    }

    // MARK: - shared backlog (RF-23c)

    private func shared(_ status: BacklogStatus) -> StatusRow {
        StatusRow(project: "wetterstation", existsLocally: true, branch: "main", dirtyCount: 0, aheadCount: 0, behindCount: 0,
                  hasUpstream: true, openItems: 4, backlog: status)
    }

    func testASharedBacklogIsSaidInTheItemsColumn() {
        XCTAssertNil(row().shared, "private: nothing")
        XCTAssertNil(shared(.private).shared)
        XCTAssertEqual(shared(BacklogStatus(isShared: true)).shared, "gemeinsam")
        XCTAssertEqual(shared(BacklogStatus(isShared: true, pending: 1)).shared, "gemeinsam, 1 wartet")
        XCTAssertEqual(shared(BacklogStatus(isShared: true, pending: 2)).shared, "gemeinsam, 2 warten")
        XCTAssertEqual(shared(BacklogStatus(isShared: true, issue: .notConnected)).shared, "gemeinsam, noch nicht geholt")
        XCTAssertEqual(shared(BacklogStatus(isShared: true, issue: .foreignCopy)).shared, "gemeinsam, Kopie gehört zu einem anderen Repo")
        XCTAssertEqual(shared(BacklogStatus(isShared: true, pending: 2)).items, "4 offen")
    }
}
