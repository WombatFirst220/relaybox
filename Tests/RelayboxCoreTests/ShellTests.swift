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

    /// A child that runs past its time limit is ended and says so; without a limit nothing changes.
    func testTimeoutEndsChild() {
        let start = Date()
        let r = Shell.run(executable: "/bin/sleep", arguments: ["30"], timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.ok)

        let quick = Shell.run(executable: "/bin/sh", arguments: ["-c", "echo da"], timeout: 10)
        XCTAssertFalse(quick.timedOut)
        XCTAssertEqual(quick.stdout, "da\n")
        XCTAssertFalse(Shell.run(executable: "/bin/sh", arguments: ["-c", "exit 0"]).timedOut)
    }

    /// Ctrl-C while a child runs with `forwardInterrupt` ends the child (not only the caller) and says so;
    /// afterwards the caller's own reaction to Ctrl-C is back.
    func testInterruptIsForwardedToChild() {
        // a stray SIGINT before Shell.run takes over must not end the test runner
        let before = signal(SIGINT, ignoreInterruptForTest)
        defer { signal(SIGINT, before) }
        let finished = expectation(description: "child finished")
        let box = ResultBox()
        let start = Date()
        DispatchQueue.global().async {
            box.result = Shell.run(executable: "/bin/sh", arguments: ["-c", "sleep 30; echo nie"], forwardInterrupt: true)
            finished.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.7)
        kill(getpid(), SIGINT)
        wait(for: [finished], timeout: 10)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        XCTAssertEqual(box.result?.interrupted, true)
        XCTAssertEqual(box.result?.ok, false)
        XCTAssertEqual(box.result?.stdout, "")
        let restored = signal(SIGINT, before)
        let expected: (@convention(c) (Int32) -> Void)? = ignoreInterruptForTest
        XCTAssertEqual(unsafeBitCast(restored, to: Int.self), unsafeBitCast(expected, to: Int.self),
                       "Shell.run must put the previous Ctrl-C handler back")

        let normal = Shell.run(executable: "/bin/sh", arguments: ["-c", "echo da"], forwardInterrupt: true)
        XCTAssertFalse(normal.interrupted)
        XCTAssertEqual(normal.stdout, "da\n")
    }

    /// A helper the child started keeps running and holds the pipes (like ssh to a server that never answers):
    /// the result still comes shortly after the limit.
    func testTimeoutDoesNotWaitForHelpersThatKeepRunning() {
        let start = Date()
        let r = Shell.run(executable: "/bin/sh", arguments: ["-c", "sleep 15 & sleep 15"], timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.ok)
    }

    /// Only calls that talk to the server get a limit; global options in front are skipped.
    func testGitNetworkTimeouts() {
        XCTAssertEqual(GitSync.networkTimeout(for: ["fetch", "origin"]), 300)
        XCTAssertEqual(GitSync.networkTimeout(for: ["push", "origin", "HEAD:x"]), 300)
        XCTAssertEqual(GitSync.networkTimeout(for: ["ls-remote", "origin"]), 300)
        XCTAssertEqual(GitSync.networkTimeout(for: ["-c", "protocol.ext.allow=never", "clone", "--", "a", "b"]), 3600)
        XCTAssertNil(GitSync.networkTimeout(for: ["status", "--porcelain"]))
        XCTAssertNil(GitSync.networkTimeout(for: ["-C", "fetch", "status"]))
        XCTAssertNil(GitSync.networkTimeout(for: []))
        XCTAssertEqual(GitSync.durationText(300), "5 Minuten")
        XCTAssertEqual(GitSync.durationText(3600), "60 Minuten")
        XCTAssertEqual(GitSync.durationText(3), "3 Sekunden")
        XCTAssertEqual(GitSync.timeoutMessage("demo", "Abholen", args: ["fetch"]),
                       "demo: Abholen abgebrochen – der Git-Server hat 5 Minuten lang nicht fertig geantwortet. Netz prüfen und nochmal versuchen.")
    }

    private final class ResultBox: @unchecked Sendable {
        var result: GitSync.ShellResult?
    }
}

private func ignoreInterruptForTest(_ sig: Int32) {}
