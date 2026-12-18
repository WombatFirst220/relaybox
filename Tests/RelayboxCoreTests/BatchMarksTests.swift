import XCTest
@testable import RelayboxCore

final class BatchMarksTests: XCTestCase {
    func testStateCountsOnlyTheGroup() {
        XCTAssertEqual(BatchMarks.state(of: [], marked: ["a"]), .none)
        XCTAssertEqual(BatchMarks.state(of: ["a", "b"], marked: ["x"]), .none)
        XCTAssertEqual(BatchMarks.state(of: ["a", "b"], marked: ["a", "x"]), .some)
        XCTAssertEqual(BatchMarks.state(of: ["a", "b"], marked: ["a", "b"]), .all)
    }

    func testToggleAllMarksTheWholeGroupThenUnmarksItAndKeepsOtherMarks() {
        let once = BatchMarks.toggleAll(["a", "b", "c"], in: ["b", "x"])
        XCTAssertEqual(once, ["a", "b", "c", "x"])
        XCTAssertEqual(BatchMarks.toggleAll(["a", "b", "c"], in: once), ["x"])
    }

    func testRangeIsInclusiveInBothDirectionsAndNeedsTheAnchorInTheList() {
        let list = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(BatchMarks.range(from: "b", to: "d", in: list), ["b", "c", "d"])
        XCTAssertEqual(BatchMarks.range(from: "d", to: "b", in: list), ["b", "c", "d"])
        XCTAssertEqual(BatchMarks.range(from: "z", to: "c", in: list), ["c"])
        XCTAssertEqual(BatchMarks.range(from: nil, to: "c", in: list), ["c"])
        XCTAssertEqual(BatchMarks.range(from: "a", to: "z", in: list), [])
    }

    func testShiftClickSetsTheRangeToTheTargetsNewState() {
        let list = ["a", "b", "c", "d"]
        XCTAssertEqual(BatchMarks.shiftClick(anchor: "a", target: "c", in: list, marked: ["a"]), ["a", "b", "c"])
        XCTAssertEqual(BatchMarks.shiftClick(anchor: "a", target: "c", in: list, marked: ["a", "b", "c", "d"]), ["d"])
    }
}
