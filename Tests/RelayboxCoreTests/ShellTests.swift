import Foundation
import XCTest
@testable import RelayboxCore

/// The children here are `rbtestkind` (`Sources/rbtestkind`, `TestEnvironment.testChildPath`), not /bin/sh – so the
/// same tests run on every system.
final class ShellTests: XCTestCase {
    /// A child that floods stderr and stdout (each far beyond the ~64 KB pipe buffer, stderr first) must not hang.
    func testLargeOutputDoesNotDeadlock() throws {
        let child = try TestEnvironment.testChildPath()
        let finished = expectation(description: "child finished")
        let box = ResultBox()
        DispatchQueue.global().async {
            box.result = Shell.run(executable: child, arguments: ["laerm", "300000", "400000"])
            finished.fulfill()
        }
        wait(for: [finished], timeout: 30)
        XCTAssertEqual(box.result?.exitCode, 0)
        XCTAssertEqual(box.result?.stdout.utf8.count, 300_000)
        XCTAssertEqual(box.result?.stderr.utf8.count, 400_000)
    }

    /// A child that runs past its time limit is ended and says so; without a limit nothing changes.
    func testTimeoutEndsChild() throws {
        let child = try TestEnvironment.testChildPath()
        let start = Date()
        let r = Shell.run(executable: child, arguments: ["schlaf", "30"], timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.ok)

        let quick = Shell.run(executable: child, arguments: ["echo", "da"], timeout: 10)
        XCTAssertFalse(quick.timedOut)
        XCTAssertEqual(quick.stdout, "da\n")
        XCTAssertFalse(Shell.run(executable: child, arguments: ["argumente"]).timedOut)
    }

    #if !os(Windows)
    /// A child that `Shell` waits for itself (time limit, cancel group, `runLogged`) leaves no descriptor open once it
    /// ended: outside Darwin Foundation would keep the `Process` and its pipes until `waitUntilExit()` (a dienst ran
    /// into thousands of open pipes).
    func testFinishedChildrenLeaveNoDescriptorsOpen() throws {
        let child = try TestEnvironment.testChildPath()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-fd-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: log) }
        func openDescriptors() -> Int {
            (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
        }
        func runAll() {
            XCTAssertEqual(Shell.run(executable: child, arguments: ["echo", "da"], timeout: 10).stdout, "da\n")
            XCTAssertEqual(Shell.run(executable: child, arguments: ["echo", "da"], cancelGroup: "fd-test").stdout, "da\n")
            XCTAssertEqual(Shell.run(executable: child, arguments: ["echo", "da"]).stdout, "da\n")
            XCTAssertEqual(Shell.runLogged(executable: child, arguments: ["echo", "da"], cwd: nil, environment: [:],
                                           logURL: log, timeout: 10).stdout, "da\n")
        }
        // macOS: Foundation hands pipes and handles to the caller's autorelease pool – drained after each round here,
        // as a run loop or the end of a test would
        func round() {
            #if canImport(Darwin)
            autoreleasepool { runAll() }
            #else
            runAll()
            #endif
        }
        round()  // whatever is opened once (the log's folder, Foundation's own helpers) is open now
        Thread.sleep(forTimeInterval: 0.3)
        let before = openDescriptors()
        for _ in 0..<15 { round() }
        // the end is handled on threads of their own: give them a moment
        var after = openDescriptors()
        let until = Date().addingTimeInterval(5)
        while after > before + 4, Date() < until {
            Thread.sleep(forTimeInterval: 0.1)
            after = openDescriptors()
        }
        XCTAssertLessThanOrEqual(after, before + 4, "60 children, \(after - before) descriptors more than before")
    }

    /// The same from a thread that lives long and never drains an autorelease pool of its own – like the loop of
    /// `rb-dienst` (main thread without run loop) or the pool's reader thread: on macOS Foundation hands pipes and
    /// handles to the thread's autorelease pool, which only drains when the thread ends. Counted while it still runs.
    func testChildrenFromALongLivedThreadLeaveNoDescriptorsOpen() throws {
        let child = try TestEnvironment.testChildPath()
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-fd-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: log) }
        @Sendable func openDescriptors() -> Int {
            (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
        }
        let box = CountsBox()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            func round() {
                _ = Shell.run(executable: child, arguments: ["echo", "da"], timeout: 10)
                _ = Shell.run(executable: child, arguments: ["echo", "da"])
                _ = Shell.run(executable: child, arguments: ["echo", "da"], stdin: .data(Data("x".utf8)))
                _ = Shell.runLogged(executable: child, arguments: ["echo", "da"], cwd: nil, environment: [:],
                                    logURL: log, timeout: 10)
            }
            round()
            Thread.sleep(forTimeInterval: 0.3)
            box.before = openDescriptors()
            for _ in 0..<15 { round() }
            var after = openDescriptors()
            let until = Date().addingTimeInterval(5)
            while after > box.before + 4, Date() < until {
                Thread.sleep(forTimeInterval: 0.1)
                after = openDescriptors()
            }
            box.after = after
            done.signal()
        }
        thread.start()
        XCTAssertEqual(done.wait(timeout: .now() + 120), .success)
        XCTAssertLessThanOrEqual(box.after, box.before + 4, "60 children, \(box.after - box.before) descriptors more than before")
    }

    /// Ctrl-C while a child runs with `forwardInterrupt` ends the child (not only the caller) and says so;
    /// afterwards the caller's own reaction to Ctrl-C is back.
    func testInterruptIsForwardedToChild() throws {
        let child = try TestEnvironment.testChildPath()
        // a stray SIGINT before Shell.run takes over must not end the test runner
        let before = signal(SIGINT, ignoreInterruptForTest)
        defer { signal(SIGINT, before) }
        let finished = expectation(description: "child finished")
        let box = ResultBox()
        let start = Date()
        DispatchQueue.global().async {
            box.result = Shell.run(executable: child, arguments: ["schlaf", "30"], forwardInterrupt: true)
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

        let normal = Shell.run(executable: child, arguments: ["echo", "da"], forwardInterrupt: true)
        XCTAssertFalse(normal.interrupted)
        XCTAssertEqual(normal.stdout, "da\n")
    }
    #endif

    /// A helper the child started keeps running and holds the pipes (like ssh to a server that never answers):
    /// the result still comes shortly after the limit.
    func testTimeoutDoesNotWaitForHelpersThatKeepRunning() throws {
        let child = try TestEnvironment.testChildPath()
        let start = Date()
        let r = Shell.run(executable: child, arguments: ["enkel", "15"], timeout: 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertTrue(r.timedOut)
        XCTAssertFalse(r.ok)
    }

    #if os(Windows)
    /// Windows: the child runs in a job object – the time limit ends the child **and** the helper it started
    /// (`rbtestkind enkel`): the grandchild never wakes up to leave its file. Under POSIX only the child is ended
    /// (its helper is left to itself, see above). Runs from RF-36d on in the CI.
    func testTimeoutEndsChildAndGrandchild() throws {
        let child = try TestEnvironment.testChildPath()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rbtest-enkel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("wach.txt")
        let r = Shell.run(executable: child, arguments: ["enkel", "3", marker.path], timeout: 1)
        XCTAssertTrue(r.timedOut)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the grandchild outlived the time limit")
    }

    /// Windows: `cancel(group:)` ends the child's helpers as well.
    func testCancelGroupEndsChildAndGrandchild() throws {
        let child = try TestEnvironment.testChildPath()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rbtest-enkel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appendingPathComponent("wach.txt")
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            box.result = Shell.run(executable: child, arguments: ["enkel", "3", marker.path], cancelGroup: "enkel")
            done.signal()
        }
        Thread.sleep(forTimeInterval: 0.7)
        Shell.cancel(group: "enkel")
        defer { Shell.resetCancel(group: "enkel") }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(box.result?.cancelled, true)
        Thread.sleep(forTimeInterval: 4)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "the grandchild outlived the cancel")
    }
    #endif

    /// The overlay wins; under Windows also against an inherited name in other case (`Path` – `PATH`).
    func testMergedEnvironmentIgnoresCaseOnlyUnderWindows() {
        let inherited = ["Path": "C:\\Windows", "HOME": "/h"]
        XCTAssertEqual(Shell.mergedEnvironment(inherited, ["PATH": "C:\\x"], style: .windows),
                       ["PATH": "C:\\x", "HOME": "/h"])
        XCTAssertEqual(Shell.mergedEnvironment(inherited, ["PATH": "/x"], style: .posix),
                       ["Path": "C:\\Windows", "PATH": "/x", "HOME": "/h"])
        XCTAssertEqual(Shell.mergedEnvironment(inherited, ["HOME": "/neu"], style: .posix), ["Path": "C:\\Windows", "HOME": "/neu"])
    }

    /// `cancel(group:)` ends a running child of the group at once; a run without a group goes on undisturbed; until
    /// `resetCancel(group:)` no further child of the group starts.
    func testCancelGroupEndsOnlyItsChildren() throws {
        let child = try TestEnvironment.testChildPath()
        let grouped = ResultBox()
        let plain = ResultBox()
        let done = DispatchGroup()
        done.enter()
        DispatchQueue.global().async {
            grouped.result = Shell.run(executable: child, arguments: ["schlaf", "30"], cancelGroup: "t")
            done.leave()
        }
        done.enter()
        DispatchQueue.global().async {
            plain.result = Shell.run(executable: child, arguments: ["schlaf", "2"])
            done.leave()
        }
        Thread.sleep(forTimeInterval: 0.5)
        let start = Date()
        Shell.cancel(group: "t")
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        // on Linux the end of a child ended by a signal is seen later (as with the time limit): more room there
        #if os(macOS)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        #else
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        #endif
        XCTAssertEqual(grouped.result?.cancelled, true)
        XCTAssertEqual(grouped.result?.ok, false)
        XCTAssertEqual(plain.result?.cancelled, false)
        XCTAssertEqual(plain.result?.ok, true, "the run without a group ran to its end")

        let later = Shell.run(executable: child, arguments: ["echo", "x"], cancelGroup: "t")
        XCTAssertTrue(later.cancelled, "not started while the group is cancelled")
        Shell.resetCancel(group: "t")
        let again = Shell.run(executable: child, arguments: ["echo", "x"], cancelGroup: "t")
        XCTAssertTrue(again.ok)
        XCTAssertFalse(again.cancelled)
        XCTAssertEqual(again.stdout, "x\n")
    }

    /// `environment` reaches the child on top of the inherited environment; without it the child inherits unchanged.
    func testEnvironmentReachesChild() throws {
        let child = try TestEnvironment.testChildPath()
        let r = Shell.run(executable: child, arguments: ["umgebung", "GIT_TERMINAL_PROMPT"],
                          environment: ["GIT_TERMINAL_PROMPT": "0"])
        XCTAssertEqual(r.exitCode, 0, r.stderr)
        XCTAssertEqual(r.stdout, "0\n")
        // the rest of the environment is still there (a variable of its own: under Windows `PATH` is called `Path`)
        let env = TestEnvironment()
        defer { env.restore() }
        env.set("RELAYBOX_TESTKIND_GEERBT", "von hier")
        let path = Shell.run(executable: child, arguments: ["umgebung", "RELAYBOX_TESTKIND_GEERBT"], environment: ["NO_COLOR": "1"])
        XCTAssertEqual(path.stdout, "von hier\n")
        // a value laid over wins against the inherited one; nothing stays for the next call
        let over = Shell.run(executable: child, arguments: ["umgebung", "RELAYBOX_TESTKIND_GEERBT"],
                             environment: ["RELAYBOX_TESTKIND_GEERBT": "darüber"])
        XCTAssertEqual(over.stdout, "darüber\n")
        XCTAssertEqual(Shell.run(executable: child, arguments: ["umgebung", "RELAYBOX_TESTKIND_GEERBT"]).stdout, "von hier\n")
        let unset = Shell.run(executable: child, arguments: ["umgebung", "RELAYBOX_TESTKIND_NIE_GESETZT"])
        XCTAssertEqual(unset.exitCode, 1)
        XCTAssertEqual(unset.stdout, "")
    }

    /// `stdin: .data` reaches the child, followed by the end of its input; `.closed` gives it nothing.
    func testInputReachesChild() throws {
        let child = try TestEnvironment.testChildPath()
        let text = "Zeile 1\nÜmläut – \"zitiert\"\n"
        let r = Shell.run(executable: child, arguments: ["eingabe"], timeout: 20, stdin: .data(Data(text.utf8)))
        XCTAssertEqual(r.exitCode, 0, r.stderr)
        XCTAssertEqual(r.stdout, text)
        // more than the pipe buffer, read while it is written
        let big = String(repeating: "x", count: 300_000)
        XCTAssertEqual(Shell.run(executable: child, arguments: ["eingabe"], timeout: 20, stdin: .data(Data(big.utf8))).stdout,
                       big)
        let closed = Shell.run(executable: child, arguments: ["eingabe"], timeout: 20, stdin: .closed)
        XCTAssertEqual(closed.exitCode, 0, closed.stderr)
        XCTAssertEqual(closed.stdout, "")
        XCTAssertFalse(closed.timedOut, "the child didn't wait for input")
    }

    /// A child that ends without reading its input doesn't end this program (no SIGPIPE).
    func testChildThatIgnoresItsInputDoesNotEndTheCaller() throws {
        let child = try TestEnvironment.testChildPath()
        let flood = Data(repeating: UInt8(ascii: "y"), count: 2_000_000)
        for _ in 0..<3 {
            let r = Shell.run(executable: child, arguments: ["echo", "fertig"], timeout: 20, stdin: .data(flood))
            XCTAssertEqual(r.stdout, "fertig\n")
        }
        Thread.sleep(forTimeInterval: 0.5)  // the writer threads ran into the closed pipe meanwhile
    }

    /// Arguments arrive one by one and unchanged – spaces, quotes and shell characters included.
    func testArgumentsArriveUnchanged() throws {
        let child = try TestEnvironment.testChildPath()
        let args = ["ein Wort", "\"zitiert\"", "a&echo X", "$HOME", "%PATH%", "^", "Ümläut"]
        let r = Shell.run(executable: child, arguments: ["argumente"] + args)
        XCTAssertEqual(r.exitCode, 0, r.stderr)
        XCTAssertEqual(r.stdout, args.map { $0 + "\n" }.joined())
    }

    /// git is found with `findExecutable` and started directly (not through `env`).
    func testGitIsStartedDirectly() throws {
        let git = try XCTUnwrap(AIRunner.findExecutable("git"), "git fehlt auf diesem Rechner")
        let r = Shell.run(executable: git, arguments: ["--version"])
        XCTAssertEqual(r.exitCode, 0, r.stderr)
        XCTAssertTrue(r.stdout.hasPrefix("git version"), r.stdout)
        XCTAssertEqual(GitSync.runGit(["--version"], cwd: NSTemporaryDirectory()).stdout, r.stdout)
    }

    // MARK: Finding programs (`AIRunner.locate`)

    /// POSIX: the first folder with the name wins, always a real program; empty entries don't count.
    func testLocatePosix() {
        let files: Set<String> = ["/b/claude", "/c/claude"]
        let found = AIRunner.locate("claude", searchPaths: ["", "/a", "/b", "/c"], style: .posix, exists: files.contains)
        XCTAssertEqual(found, AIRunner.FoundTool(path: "/b/claude", kind: .executable))
        XCTAssertNil(AIRunner.locate("codex", searchPaths: ["/a", "/b"], style: .posix, exists: files.contains))
        XCTAssertNil(AIRunner.locate("", searchPaths: ["/b"], style: .posix, exists: { _ in true }))
    }

    /// A folder is never a program, even when it is called like one.
    func testRunnableFileIsNoFolder() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-locate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("claude"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertFalse(AIRunner.isRunnableFile(dir.appendingPathComponent("claude").path))
        XCTAssertNil(AIRunner.findBinary("claude", searchPaths: [dir.path]))
        XCTAssertTrue(AIRunner.isRunnableFile(try TestEnvironment.testChildPath()))
    }

    /// Windows: `.exe`/`.com` through all folders before any `.cmd`/`.bat` – the real program later in the search path
    /// wins over npm's script link earlier in it; only when there is no program the script link, marked as such.
    func testLocateWindowsPrefersProgramsAcrossFolders() {
        let files: Set<String> = [
            #"C:\Users\anna\AppData\Roaming\npm\claude.cmd"#,
            #"C:\Users\anna\AppData\Roaming\npm\claude"#,
            #"C:\Users\anna\.local\bin\claude.exe"#,
            #"C:\Users\anna\AppData\Roaming\npm\codex.cmd"#,
            #"C:\Tools\agy.BAT"#
        ]
        let lowered = Set(files.map { $0.lowercased() })
        let exists: (String) -> Bool = { lowered.contains($0.lowercased()) }
        let dirs = [#"C:\Users\anna\AppData\Roaming\npm"#, #"C:\Users\anna\.local\bin\"#, #"C:\Tools"#]
        XCTAssertEqual(AIRunner.locate("claude", searchPaths: dirs, style: .windows, exists: exists),
                       AIRunner.FoundTool(path: #"C:\Users\anna\.local\bin\claude.exe"#, kind: .executable))
        XCTAssertEqual(AIRunner.locate("codex", searchPaths: dirs, style: .windows, exists: exists),
                       AIRunner.FoundTool(path: #"C:\Users\anna\AppData\Roaming\npm\codex.cmd"#, kind: .script))
        XCTAssertEqual(AIRunner.locate("agy", searchPaths: dirs, style: .windows, exists: exists)?.kind, .script)
        // a name with its ending is looked for as it is
        XCTAssertEqual(AIRunner.locate("codex.cmd", searchPaths: dirs, style: .windows, exists: exists)?.kind, .script)
        XCTAssertEqual(AIRunner.locate("claude.exe", searchPaths: dirs, style: .windows, exists: exists)?.path,
                       #"C:\Users\anna\.local\bin\claude.exe"#)
        // never the file without ending (npm's script for Git Bash)
        XCTAssertNil(AIRunner.locate("claude", searchPaths: [dirs[0]], pathExt: ".EXE", style: .windows, exists: exists))
    }

    /// Windows: the endings come from `PATHEXT` (empty: `.COM;.EXE;.BAT;.CMD`); other endings (`.JS`) are never taken.
    func testLocateWindowsUsesPathExt() {
        let files: Set<String> = [#"D:\x\tool.cmd"#, #"D:\x\tool.js"#, #"D:\y\tool.com"#, #"D:\x\nur.js"#]
        let exists: (String) -> Bool = { files.contains($0) }
        XCTAssertEqual(AIRunner.locate("tool", searchPaths: [#"D:\x"#, #"D:\y"#], pathExt: ".JS;.CMD;.COM", style: .windows,
                                       exists: exists), AIRunner.FoundTool(path: #"D:\y\tool.com"#, kind: .executable))
        XCTAssertEqual(AIRunner.locate("tool", searchPaths: [#"D:\x"#], pathExt: ".JS;.CMD", style: .windows, exists: exists),
                       AIRunner.FoundTool(path: #"D:\x\tool.cmd"#, kind: .script))
        XCTAssertEqual(AIRunner.locate("tool", searchPaths: [#"D:\x"#], pathExt: "", style: .windows, exists: exists)?.kind,
                       .script)
        XCTAssertNil(AIRunner.locate("nur", searchPaths: [#"D:\x"#], pathExt: ".JS;.EXE;.CMD", style: .windows, exists: exists))
        // without .cmd/.bat in PATHEXT no script link is taken
        XCTAssertNil(AIRunner.locate("tool", searchPaths: [#"D:\x"#], pathExt: ".EXE", style: .windows, exists: exists))
    }

    /// The search path: `PATH` split by the style's separator (Windows: `Path` in any case), then the fixed install
    /// folders (Windows: only those whose variable is set – here only the home folder).
    func testSearchPathsPerStyle() {
        let posix = AIRunner.searchPaths(environment: ["PATH": "/usr/bin::/h/bin"], home: "/h", style: .posix)
        XCTAssertEqual(Array(posix.prefix(3)), ["/usr/bin", "/h/bin", "/h/.local/bin"])
        XCTAssertTrue(posix.contains("/opt/homebrew/bin"))
        let windows = AIRunner.searchPaths(environment: ["Path": #"C:\Windows\system32;"C:\Program Files\Git\cmd";"#],
                                           home: #"C:\Users\anna"#, style: .windows)
        XCTAssertEqual(windows, [#"C:\Windows\system32"#, #"C:\Program Files\Git\cmd"#, #"C:\Users\anna\.local\bin"#])
        XCTAssertEqual(AIRunner.environmentValue("PATHEXT", in: ["PathExt": ".EXE"], style: .windows), ".EXE")
        XCTAssertNil(AIRunner.environmentValue("PATHEXT", in: ["PathExt": ".EXE"], style: .posix))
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

    private final class CountsBox: @unchecked Sendable {
        var before = 0
        var after = 0
    }
}

#if !os(Windows)
private func ignoreInterruptForTest(_ sig: Int32) {}
#endif
