import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
#endif

/// `rb pool laden`: the sync service loads what it keeps only online – each entry read by a child process
/// (`PoolFile.fetch`, `fetchCommand`), the words at the end (`PoolPresenceNotice.fetchSummary`).
final class PoolFetchTests: XCTestCase {
    /// Records what the runner was asked to run, and answers as told.
    private final class Runs: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [PoolFile.FetchCommand] = []
        func add(_ c: PoolFile.FetchCommand) { lock.lock(); all.append(c); lock.unlock() }
        var commands: [PoolFile.FetchCommand] { lock.lock(); defer { lock.unlock() }; return all }
    }

    private func entry(_ label: String, _ service: OnDemandService = .kDrive, folder: Bool = false,
                       placeholder: Bool = false) -> TaskPool.NotLocalEntry {
        TaskPool.NotLocalEntry(url: URL(fileURLWithPath: "/pool/" + label + (placeholder ? ".nextcloud" : "")), label: label,
                               service: service, isFolder: folder, isPlaceholderFile: placeholder)
    }

    private let find: (String) -> String? = { name in
        switch name {
        case "cat": "/bin/cat"
        case "ls": "/bin/ls"
        case "cmd.exe": "C:\\Windows\\System32\\cmd.exe"
        default: nil
        }
    }

    private func ok() -> GitSync.ShellResult { GitSync.ShellResult(exitCode: 0, stdout: "inhalt", stderr: "") }

    private func hanging() -> GitSync.ShellResult {
        // 9: what a child ended for good reports under POSIX (SIGKILL – unknown to Windows; only `timedOut` counts)
        var result = GitSync.ShellResult(exitCode: 9, stdout: "", stderr: "")
        result.timedOut = true
        return result
    }

    // MARK: fetchCommand

    func testFetchCommandOnMacOSAndLinuxReadsWithCatAndListsWithLs() {
        for system in [HostSystem.macOS, .linux] {
            XCTAssertEqual(PoolFile.fetchCommand(forPath: "/pool/projects/demo/tasks/V-1.json", isFolder: false, system: system,
                                                 findBinary: find),
                           PoolFile.FetchCommand(executable: "/bin/cat", arguments: ["--", "/pool/projects/demo/tasks/V-1.json"]))
            XCTAssertEqual(PoolFile.fetchCommand(forPath: "/pool/projects/demo/tasks", isFolder: true, system: system, findBinary: find),
                           PoolFile.FetchCommand(executable: "/bin/ls", arguments: ["--", "/pool/projects/demo/tasks"]))
            // names from the shared pool are never read as options or as a shell line
            XCTAssertEqual(PoolFile.fetchCommand(forPath: "/pool/-rf; rm x & y.json", isFolder: false, system: system,
                                                 findBinary: find)?.arguments, ["--", "/pool/-rf; rm x & y.json"])
            XCTAssertNil(PoolFile.fetchCommand(forPath: "relativ/V-1.json", isFolder: false, system: system, findBinary: find))
            XCTAssertNil(PoolFile.fetchCommand(forPath: "/pool/a\nb", isFolder: false, system: system, findBinary: find))
            XCTAssertNil(PoolFile.fetchCommand(forPath: "/pool/V-1.json", isFolder: false, system: system, findBinary: { _ in nil }))
        }
    }

    func testFetchCommandOnWindowsUsesCmdTypeAndDirAndRefusesWhatCmdWouldRead() {
        XCTAssertEqual(PoolFile.fetchCommand(forPath: "C:\\Users\\anna\\OneDrive\\Pool\\inbox\\V-1.json", isFolder: false,
                                             system: .windows, findBinary: find),
                       PoolFile.FetchCommand(executable: "C:\\Windows\\System32\\cmd.exe",
                                             arguments: ["/d", "/c", "type", "C:\\Users\\anna\\OneDrive\\Pool\\inbox\\V-1.json"]))
        XCTAssertEqual(PoolFile.fetchCommand(forPath: "D:/Pool/projects/Wetter Station/tasks", isFolder: true, system: .windows,
                                             findBinary: find)?.arguments,
                       ["/d", "/c", "dir", "/b", "D:\\Pool\\projects\\Wetter Station\\tasks"])
        XCTAssertEqual(PoolFile.fetchCommand(forPath: "\\\\bauserver\\pool\\projects.conf", isFolder: false, system: .windows,
                                             findBinary: find)?.arguments.last, "\\\\bauserver\\pool\\projects.conf")
        for bad in ["C:\\Pool\\a&calc.json", "C:\\Pool\\a|b.json", "C:\\Pool\\%PATH%.json", "C:\\Pool\\a^b.json",
                    "C:\\Pool\\a\"b.json", "C:\\Pool\\a>b.json", "C:\\Pool\\a!b!.json", "C:\\Pool\\(x).json", "Pool\\V-1.json",
                    "/pool/V-1.json"] {
            XCTAssertNil(PoolFile.fetchCommand(forPath: bad, isFolder: false, system: .windows, findBinary: find), bad)
        }
        XCTAssertNil(PoolFile.fetchCommand(forPath: "C:\\Pool\\V-1.json", isFolder: false, system: .windows, findBinary: { _ in nil }))
    }

    // MARK: fetch

    func testEveryEntryIsReadByAChildAndCounted() {
        let runs = Runs()
        var seen: [String] = []
        let report = PoolFile.fetch([entry("projects.conf"), entry("projects/demo/tasks/V-1.json"),
                                     entry("projects/demo/features", folder: true)], system: .macOS, findBinary: find,
                                    startDownload: nil, runner: { command, limit in
                                        XCTAssertEqual(limit, PoolFile.fetchLimit)
                                        runs.add(command)
                                        return self.ok()
                                    }, progress: { done, total in seen.append("\(done)/\(total)") })
        XCTAssertEqual(runs.commands.map(\.executable), ["/bin/cat", "/bin/cat", "/bin/ls"])
        XCTAssertEqual(seen, ["1/3", "2/3", "3/3"])
        XCTAssertEqual(report.total, 3)
        XCTAssertEqual(report.loaded, 3)
        XCTAssertEqual(report.folders, 1)
        XCTAssertNil(report.problem)
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(report, service: .kDrive, system: .macOS), [
            .init(.ok, "2 Dateien und 1 Ordner geladen. Damit es so bleibt: Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“."),
            .init(.info, "In den geladenen Ordnern kann noch mehr nur online liegen – dann rb pool laden noch einmal."),
        ])
    }

    func testAHangingChildEndsTheRunWithoutAnotherTry() {
        let runs = Runs()
        let report = PoolFile.fetch([entry("inbox/V-1.json"), entry("inbox/V-2.json"), entry("inbox/V-3.json")], system: .linux,
                                    limit: 0.5, findBinary: find, startDownload: nil, runner: { command, limit in
                                        XCTAssertEqual(limit, 0.5)
                                        runs.add(command)
                                        return runs.commands.count == 2 ? self.hanging() : self.ok()
                                    })
        XCTAssertEqual(runs.commands.count, 2, "after the time limit nothing else is tried")
        XCTAssertEqual(report.loaded, 1)
        XCTAssertEqual(report.problem, .timedOut)
        XCTAssertEqual(report.failedLabel, "inbox/V-2.json")
        let lines = PoolPresenceNotice.fetchSummary(report, service: .kDrive, system: .macOS)
        XCTAssertEqual(lines.map(\.kind), [.info, .error, .info])
        XCTAssertEqual(lines[0].text, "1 von 3 geladen …")
        XCTAssertEqual(lines[1].text, "kDrive Lite Sync hat „inbox/V-2.json“ nicht geladen – läuft das Sync-Programm?")
        // without a service that can be made out
        var unknown = report
        unknown.failedService = .other(name: nil)
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(unknown, service: nil, system: .linux)[1].text,
                       "Der Sync-Dienst hat „inbox/V-2.json“ nicht geladen – läuft das Sync-Programm?")
    }

    func testAChildThatFailsOrNoProgramEndsTheRun() {
        let failing = PoolFile.fetch([entry("a.json"), entry("b.json")], system: .macOS, findBinary: find, startDownload: nil,
                                     runner: { _, _ in GitSync.ShellResult(exitCode: 1, stdout: "", stderr: "cat: a.json: Input/output error\nmehr") })
        XCTAssertEqual(failing.problem, .failed("cat: a.json: Input/output error"))
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(failing, service: .oneDrive, system: .macOS).map(\.text), [
            "„a.json“ ließ sich nicht laden: cat: a.json: Input/output error",
            "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.",
        ])
        let runs = Runs()
        let none = PoolFile.fetch([entry("a.json")], system: .macOS, findBinary: { _ in nil }, startDownload: nil,
                                  runner: { command, _ in runs.add(command); return self.ok() })
        XCTAssertTrue(runs.commands.isEmpty)
        XCTAssertEqual(none.problem, .noProgram)
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(none, service: nil, system: .linux).first?.kind, .error)
    }

    func testNextcloudPlaceholdersAreNeverHandedToAChild() {
        let runs = Runs()
        let report = PoolFile.fetch([entry("projects.conf", .nextcloud, placeholder: true),
                                     entry("inbox/V-1.json", .nextcloud, placeholder: true)], system: .linux, findBinary: find,
                                    startDownload: nil, runner: { command, _ in runs.add(command); return self.ok() })
        XCTAssertTrue(runs.commands.isEmpty)
        XCTAssertEqual(report.total, 0)
        XCTAssertEqual(report.placeholders, 2)
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(report, service: .nextcloud, system: .linux), [
            .init(.error, "Nextcloud lädt virtuelle Dateien nur über das Nextcloud-Programm. Im Nextcloud-Programm die "
                + "virtuellen Dateien für den Pool-Ordner abschalten – unter Linux lädt Nextcloud sie sonst nur auf "
                + "Anforderung im eigenen Programm."),
        ])
        // ownCloud names its own program
        let own = PoolFile.fetch([entry("x.json", .ownCloud, placeholder: true)], system: .linux, findBinary: find,
                                 startDownload: nil, runner: { _, _ in self.ok() })
        XCTAssertTrue(PoolPresenceNotice.fetchSummary(own, service: .ownCloud, system: .linux)[0].text
            .hasPrefix("ownCloud lädt virtuelle Dateien nur über das ownCloud-Programm."))
    }

    func testICloudIsAskedToLoadAndOnlyARefusalFallsBackToAChild() {
        let runs = Runs()
        let report = PoolFile.fetch([entry("a.json", .iCloud), entry("b.json", .iCloud), entry("c.json", .oneDrive)],
                                    system: .macOS, findBinary: find,
                                    startDownload: { $0.lastPathComponent == "a.json" },
                                    runner: { command, _ in runs.add(command); return self.ok() })
        XCTAssertEqual(runs.commands.map { $0.arguments.last ?? "" }, ["/pool/b.json", "/pool/c.json"])
        XCTAssertEqual(report.started, 1)
        XCTAssertEqual(report.loaded, 2)
        let lines = PoolPresenceNotice.fetchSummary(report, service: .iCloud, system: .macOS)
        XCTAssertEqual(lines.map(\.text), [
            "Das Laden ist angestoßen – in ein paar Sekunden nochmal: rb status",
            "2 Dateien geladen. Damit es so bleibt: Im Finder: Rechtsklick auf den Pool-Ordner › „Laden und behalten“.",
        ])
        let onlyStarted = PoolFile.fetch([entry("a.json", .iCloud)], system: .macOS, findBinary: find,
                                         startDownload: { _ in true }, runner: { _, _ in self.ok() })
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(onlyStarted, service: .iCloud, system: .macOS).map(\.kind), [.info, .info])
    }

    func testOtherTexts() {
        XCTAssertEqual(PoolPresenceNotice.fetchNothing, "Im Pool liegt alles lokal.")
        XCTAssertEqual(PoolPresenceNotice.fetchProgress(done: 3, total: 12), "3 von 12 geladen …")
        XCTAssertEqual(PoolPresenceNotice.fetchStart(count: 12, service: .oneDrive, system: .macOS),
                       "12 Dateien liegen nur online (OneDrive) – rb lässt sie einmal laden …")
        XCTAssertEqual(PoolPresenceNotice.fetchStart(count: 1, service: nil, system: .linux),
                       "1 Datei liegt nur online – rb lässt sie einmal laden …")
        XCTAssertEqual(PoolPresenceNotice.fetchStart(count: 1, folders: 1, service: .oneDrive, system: .macOS),
                       "1 Ordner liegt nur online (OneDrive) – rb lässt ihn einmal laden …")
        XCTAssertEqual(PoolPresenceNotice.fetchStart(count: 3, folders: 1, service: nil, system: .linux),
                       "2 Dateien und 1 Ordner liegen nur online – rb lässt sie einmal laden …")
        XCTAssertEqual(PoolPresenceNotice.fetchNotAnswering(location: nil, system: .linux), [
            "rb pool laden kann hier nichts anstoßen – der Pool antwortet nicht.",
            PoolPresenceNotice.generalHowTo,
        ])
        XCTAssertEqual(PoolPresenceNotice.fetchNotAnswering(location: PoolLocation(mount: "smbfs"), system: .macOS).last,
                       PoolPresenceNotice.stalled(file: "x", location: PoolLocation(mount: "smbfs"), system: .macOS).last)
        let one = { () -> PoolFile.FetchReport in var r = PoolFile.FetchReport(); r.total = 1; r.loaded = 1; return r }()
        XCTAssertEqual(PoolPresenceNotice.fetchSummary(one, service: nil, system: .linux).first?.text,
                       "1 Datei geladen. Damit es so bleibt: " + PoolPresenceNotice.generalHowTo)
    }

    #if !os(Windows)
    /// The real runner: a child reads the file, its content is thrown away, nothing is changed.
    func testTheRealRunnerReadsAFileInAChild() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-fetch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("V-1.json")
        try Data("{\"id\":\"V-1\"}".utf8).write(to: file)
        let report = PoolFile.fetch([TaskPool.NotLocalEntry(url: file, label: "V-1.json", service: .kDrive),
                                     TaskPool.NotLocalEntry(url: dir, label: "Ordner", service: .kDrive, isFolder: true)],
                                    startDownload: nil)
        XCTAssertNil(report.problem)
        XCTAssertEqual(report.loaded, 2)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{\"id\":\"V-1\"}")
    }

    /// kDrive stops the child that opens a placeholder (`SIGSTOP`). After the time limit `Shell.run` ends it: first
    /// politely (SIGTERM – on macOS and Linux that already ends a stopped process whose default action is to end),
    /// 3 s later for good. The hard step must be SIGKILL – the one signal that ends a stopped process whatever it
    /// does with SIGTERM: here the child ignores SIGTERM and stops itself.
    func testTheTimeLimitEndsAStoppedChildAndTheHardStepIsSigkill() throws {
        func run(_ script: String) -> (GitSync.ShellResult, TimeInterval) {
            let start = Date()
            let result = Shell.run(executable: "/bin/sh", arguments: ["-c", script], timeout: 0.5)
            return (result, Date().timeIntervalSince(start))
        }
        func assertGone(_ result: GitSync.ShellResult, file: StaticString = #filePath, line: UInt = #line) {
            guard let pid = Int32(result.stdout.split(whereSeparator: \.isNewline).first.map(String.init) ?? "") else {
                return XCTFail("no pid: \(result.stdout)", file: file, line: line)
            }
            XCTAssertEqual(kill(pid, 0), -1, "the child is gone", file: file, line: line)
        }
        let (stopped, tookStopped) = run("echo $$; kill -STOP $$; echo weiter")
        XCTAssertTrue(stopped.timedOut)
        XCTAssertLessThan(tookStopped, 7)
        XCTAssertTrue([SIGTERM, SIGKILL].contains(stopped.exitCode), "\(stopped.exitCode)")
        XCTAssertFalse(stopped.stdout.contains("weiter"))
        assertGone(stopped)

        let (stubborn, tookStubborn) = run("trap '' TERM; echo $$; kill -STOP $$; echo weiter")
        XCTAssertTrue(stubborn.timedOut)
        XCTAssertGreaterThan(tookStubborn, 2.5, "SIGTERM didn't end it – only the hard step did")
        XCTAssertLessThan(tookStubborn, 7)
        XCTAssertEqual(stubborn.exitCode, SIGKILL)
        XCTAssertFalse(stubborn.stdout.contains("weiter"))
        assertGone(stubborn)
    }
    #endif
}
