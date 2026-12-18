import Foundation
import XCTest
@testable import RelayboxCore

/// `Shell.runLogged`: the output goes into a file as it comes, only its end stays in memory; at the time limit and on a
/// cancel the child's whole group ends. The children are `rbtestkind`, as in `ShellTests`.
final class ShellLoggedTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("rbtest-protokoll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Short steps for the tests: SIGTERM 1 s after SIGINT, SIGKILL 1 s after that.
    private let quick = Shell.GroupEscalation(terminateAfter: 1, killAfter: 1, giveUpAfter: 2, helperGrace: 0.5)

    private func run(_ arguments: [String], log: URL? = nil, environment: [String: String] = [:],
                     replaceEnvironment: Bool = false, timeout: TimeInterval? = nil, cancelGroup: String? = nil,
                     escalation: Shell.GroupEscalation? = nil) throws -> GitSync.ShellResult {
        Shell.runLogged(executable: try TestEnvironment.testChildPath(), arguments: arguments, cwd: nil,
                        environment: environment, replaceEnvironment: replaceEnvironment,
                        logURL: log ?? folder.appendingPathComponent("lauf.log"), timeout: timeout,
                        cancelGroup: cancelGroup, escalation: escalation ?? quick)
    }

    /// Both streams land in the file (appended, a second run adds to it); the result carries them as well.
    func testOutputGoesIntoTheLogAndIsAppended() throws {
        let log = folder.appendingPathComponent("unter/ordner/bauen.log")
        let first = try run(["echo", "erste Zeile"], log: log)
        XCTAssertEqual(first.exitCode, 0, first.stderr)
        XCTAssertEqual(first.stdout, "erste Zeile\n")
        let second = try run(["argumente", "zweite"], log: log)
        XCTAssertTrue(second.ok)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "erste Zeile\nzweite\n")
        let failed = try run(["schlaf"], log: log)
        XCTAssertEqual(failed.exitCode, 2)
        XCTAssertTrue(failed.stderr.contains("rbtestkind: Zahl fehlt"), failed.stderr)
        XCTAssertTrue(try String(contentsOf: log, encoding: .utf8).hasSuffix(failed.stderr))
        #if !os(Windows)
        let mode = try FileManager.default.attributesOfItem(atPath: log.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600, "a log may hold more than others should read")
        #endif
    }

    /// 5 MB of output land completely in the file; only the last 64 KB of each stream come back.
    func testLargeOutputStaysInTheFile() throws {
        let log = folder.appendingPathComponent("gross.log")
        let r = try run(["laerm", "5000000", "100000"], log: log, timeout: 60)
        XCTAssertEqual(r.exitCode, 0, String(r.stderr.prefix(200)))
        XCTAssertFalse(r.timedOut)
        let size = try FileManager.default.attributesOfItem(atPath: log.path)[.size] as? Int
        XCTAssertEqual(size, 5_100_000)
        XCTAssertEqual(r.stdout.utf8.count, Shell.loggedTailBytes)
        XCTAssertEqual(r.stderr.utf8.count, Shell.loggedTailBytes)
    }

    /// The end of a long stream is kept; a character cut in half at its start is left out.
    func testTailKeepsTheEndWithoutBrokenCharacters() {
        let tail = Shell.TailBuffer(limit: 4)
        tail.append(Data("abcä".utf8))  // 5 bytes: a b c 0xC3 0xA4
        XCTAssertEqual(tail.text(), "bcä")
        tail.append(Data("ö".utf8))
        XCTAssertEqual(tail.text(), "äö")
        tail.append(Data("xyz".utf8))
        XCTAssertEqual(tail.text(), "xyz", "the cut half of ö is dropped")
        let short = Shell.TailBuffer(limit: 100)
        short.append(Data("kurz".utf8))
        XCTAssertEqual(short.text(), "kurz")
    }

    /// At the time limit the child **and** the helper it started end – the grandchild never wakes up to leave its file.
    func testTimeoutEndsChildAndGrandchild() throws {
        let marker = folder.appendingPathComponent("wach.txt")
        let start = Date()
        let r = try run(["enkel", "3", marker.path], timeout: 1)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.ok)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        Thread.sleep(forTimeInterval: 3.5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the grandchild outlived the time limit")
    }

    /// `cancel(group:)` ends the child's whole group as well; the result says `cancelled`.
    func testCancelGroupEndsChildAndGrandchild() throws {
        let marker = folder.appendingPathComponent("wach.txt")
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        let child = try TestEnvironment.testChildPath()
        let log = folder.appendingPathComponent("abbruch.log")
        let escalation = quick
        DispatchQueue.global().async {
            box.result = Shell.runLogged(executable: child, arguments: ["enkel", "3", marker.path], cwd: nil,
                                         environment: [:], replaceEnvironment: false, logURL: log, timeout: nil,
                                         cancelGroup: "protokoll-abbruch", escalation: escalation)
            done.signal()
        }
        Thread.sleep(forTimeInterval: 0.7)
        Shell.cancel(group: "protokoll-abbruch")
        defer { Shell.resetCancel(group: "protokoll-abbruch") }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(box.result?.cancelled, true)
        XCTAssertEqual(box.result?.timedOut, false)
        Thread.sleep(forTimeInterval: 3.5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the grandchild outlived the cancel")
        // while the group is cancelled nothing starts
        let later = try run(["echo", "x"], cancelGroup: "protokoll-abbruch")
        XCTAssertTrue(later.cancelled)
    }

    /// The child ended on its own, but a helper it left behind holds the output open: the result still comes, and the
    /// helper is ended with the group.
    func testLeftoverHelperIsEnded() throws {
        let marker = folder.appendingPathComponent("wach.txt")
        let start = Date()
        let r = try run(["verlasse", "4", marker.path])
        XCTAssertEqual(r.exitCode, 0)
        XCTAssertFalse(r.timedOut)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        Thread.sleep(forTimeInterval: 4.5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the left helper ran on")
    }

    #if os(Windows)
    /// Windows, the steps of `testLeftoverHelperIsEnded` one by one: the job sees the child's end at once (from its own
    /// handle of the child, not from Foundation), its exit code, and the helper left behind in the job; ending the job
    /// ends the helper and closes the output.
    func testJobSeesTheEndOfTheChildAndEndsTheHelperItLeft() throws {
        let marker = folder.appendingPathComponent("wach.txt")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: try TestEnvironment.testChildPath())
        p.arguments = ["verlasse", "4", marker.path]
        let output = Pipe()
        p.standardOutput = output
        p.standardError = output
        p.standardInput = ProcessControl.nullDevice()
        let start = Date()
        try p.run()
        ProcessControl.attachToKillGroup(p)
        defer { ProcessControl.release(p) }
        var endedAfter: TimeInterval?
        while Date().timeIntervalSince(start) < 3.5 {
            if ProcessControl.hasEnded(p) {
                endedAfter = Date().timeIntervalSince(start)
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        let active = WindowsJobs.shared.activeProcesses(p)
        XCTAssertNotNil(endedAfter, "the end of the child wasn't seen (Foundation: isRunning \(p.isRunning))")
        XCTAssertLessThan(endedAfter ?? 99, 2, "the end of the child was seen late")
        XCTAssertEqual(ProcessControl.exitCodeOfEnded(p), 0)
        XCTAssertEqual(active, 1, "the helper isn't in the job (or no answer)")
        XCTAssertTrue(ProcessControl.groupIsAlive(p, group: nil))
        XCTAssertTrue(WindowsJobs.shared.terminate(p), "TerminateJobObject failed")
        let closed = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = output.fileHandleForReading.readDataToEndOfFile()
            closed.signal()
        }
        XCTAssertEqual(closed.wait(timeout: .now() + 2), .success, "the helper still holds the output")
        XCTAssertFalse(ProcessControl.groupIsAlive(p, group: nil), "active: \(WindowsJobs.shared.activeProcesses(p) ?? -1)")
        Thread.sleep(forTimeInterval: max(0, 4.5 - Date().timeIntervalSince(start)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the left helper ran on")
    }
    #endif

    #if !os(Windows)
    /// A child that ignores SIGINT and SIGTERM is still ended (SIGKILL as the last step).
    func testStubbornChildIsKilledAtLast() throws {
        let start = Date()
        let r = try run(["stur", "30"], timeout: 0.5)
        XCTAssertTrue(r.timedOut)
        XCTAssertEqual(r.exitCode, SIGKILL, "the child ended by SIGKILL")
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 2, "SIGINT and SIGTERM came first")
    }
    #endif

    /// With `replaceEnvironment` the child sees only the given variables, none of this process's own.
    func testReplacedEnvironment() throws {
        let env = TestEnvironment()
        defer { env.restore() }
        env.set("RELAYBOX_TESTKIND_GEERBT", "von hier")
        var only = ["RELAYBOX_TESTKIND_ERSATZ": "nur das"]
        #if os(Windows)
        // without them a Windows program doesn't start (Swift's libraries come through Path)
        for (name, value) in ProcessInfo.processInfo.environment where ["PATH", "SYSTEMROOT"].contains(name.uppercased()) {
            only[name] = value
        }
        #endif
        let inherited = try run(["umgebung", "RELAYBOX_TESTKIND_GEERBT"], environment: only, replaceEnvironment: true)
        XCTAssertEqual(inherited.exitCode, 1, "an inherited variable reached the child")
        let given = try run(["umgebung", "RELAYBOX_TESTKIND_ERSATZ"], environment: only, replaceEnvironment: true)
        XCTAssertEqual(given.stdout, "nur das\n")
        // without the switch the environment is laid over the inherited one, as with `run`
        let laid = try run(["umgebung", "RELAYBOX_TESTKIND_GEERBT"], environment: ["NO_COLOR": "1"])
        XCTAssertEqual(laid.stdout, "von hier\n")
    }

    /// A log that can't be created: nothing starts, the result says why.
    func testUnwritableLogStartsNothing() throws {
        let blocker = folder.appendingPathComponent("datei")
        try Data("x".utf8).write(to: blocker)
        let marker = folder.appendingPathComponent("wach.txt")
        let r = try run(["schlaf", "0", marker.path], log: blocker.appendingPathComponent("lauf.log"))
        XCTAssertEqual(r.exitCode, -1)
        XCTAssertTrue(r.stderr.hasPrefix("Das Protokoll "), r.stderr)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }

    private final class ResultBox: @unchecked Sendable {
        var result: GitSync.ShellResult?
    }
}
