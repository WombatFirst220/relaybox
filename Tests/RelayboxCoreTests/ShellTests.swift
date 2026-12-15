import Foundation
import XCTest
@testable import RelayboxCore

final class ShellTests: XCTestCase {
    /// A child that floods stderr (far beyond the ~64 KB pipe buffer) before writing stdout must not hang.
    func testLargeStderrDoesNotDeadlock() {
        let finished = expectation(description: "child finished")
        let box = ResultBox()
        DispatchQueue.global().async {
            box.result = Shell.run(
                executable: "/bin/sh",
                arguments: ["-c", "i=0; while [ $i -lt 3000 ]; do echo 'Fortschritt …………………………………………………………………………………………' >&2; i=$((i+1)); done; echo fertig"]
            )
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(box.result?.exitCode, 0)
        XCTAssertEqual(box.result?.stdout.trimmingCharacters(in: .whitespacesAndNewlines), "fertig")
        XCTAssertGreaterThan(box.result?.stderr.utf8.count ?? 0, 128 * 1024)
    }

    private final class ResultBox: @unchecked Sendable {
        var result: GitSync.ShellResult?
    }
}
