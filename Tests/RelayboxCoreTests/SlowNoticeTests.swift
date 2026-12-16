import Foundation
import XCTest
@testable import RelayboxCore

final class SlowNoticeTests: XCTestCase {
    /// Collects the seconds `emit` got (calls come from a background queue).
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var seconds: [Int] = []
        func add(_ s: Int) { lock.lock(); seconds.append(s); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return seconds }
    }

    func testEmitsRepeatedlyWithGrowingSecondsUntilStopped() {
        let calls = Calls()
        let notice = SlowNotice(after: 0.05, every: 0.05) { calls.add($0) }
        let deadline = Date().addingTimeInterval(0.5)
        while calls.all.count < 2, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        notice.stop()
        let seen = calls.all
        XCTAssertGreaterThanOrEqual(seen.count, 2, "\(seen)")
        // whole seconds: within half a second they can't grow on every call, but they never go back
        XCTAssertEqual(seen, seen.sorted())
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(calls.all.count, seen.count, "kein Aufruf nach stop()")
        notice.stop()  // a second stop changes nothing
    }

    func testSecondsCountFromTheStart() {
        let calls = Calls()
        let notice = SlowNotice(after: 1.2, every: 10) { calls.add($0) }
        let deadline = Date().addingTimeInterval(3)
        while calls.all.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        notice.stop()
        XCTAssertEqual(calls.all.count, 1)
        XCTAssertTrue((1...2).contains(calls.all.first ?? 0), "\(calls.all)")  // 1.2 s, a busy machine a little later
    }

    func testImmediateStopSaysNothing() {
        let calls = Calls()
        let notice = SlowNotice(after: 0.05, every: 0.05) { calls.add($0) }
        notice.stop()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(calls.all, [])
    }

    func testPoolLoadWords() {
        XCTAssertTrue(PoolLoadNotice.first.hasPrefix("Lese den Pool … "))
        XCTAssertTrue(PoolLoadNotice.first.contains("Sync-Ordner"))
        XCTAssertEqual(PoolLoadNotice.later(seconds: 12), "… lese weiter (12 s)")
        XCTAssertTrue(PoolLoadNotice.statusLine(seconds: 22).hasPrefix("Lese den Pool (22 s) … "))
    }
}
