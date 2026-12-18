import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// A throwaway setting for one test: configuration folder (0700), pool, data and state folder in a temp folder – never
/// the real configuration, the real pool or a real AI CLI.
final class DienstScratch {
    let root: URL
    let configDir: URL
    let configURL: URL
    let pool: URL
    let data: URL
    let state: URL
    let kiLog: URL
    var lines: [String] = []
    var errors: [String] = []
    var answers: [String] = []
    var extraEnvironment: [String: String] = [:]
    var attached: [[String]] = []

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rb-dienst-\(UUID().uuidString)")
        configDir = root.appendingPathComponent("konfig")
        configURL = configDir.appendingPathComponent("dienst.conf")
        pool = root.appendingPathComponent("pool")
        data = root.appendingPathComponent("daten")
        state = root.appendingPathComponent("state")
        kiLog = root.appendingPathComponent("ki.log")
        let fm = FileManager.default
        try fm.createDirectory(at: configDir, withIntermediateDirectories: true)
        try PrivateFiles.setRights(0o700, of: configDir)
        try fm.createDirectory(at: pool, withIntermediateDirectories: true)
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// The folder of this repository (`Package.swift`).
    static var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Only the stubs and the folder of git – never the folders of a real AI CLI.
    static var searchPaths: [String] {
        let stubs = repo.appendingPathComponent("scripts/pruef-attrappen")
        var paths = [stubs.appendingPathComponent("ki").path, stubs.path]
        for dir in ["/usr/bin", "/usr/local/bin", "/opt/homebrew/bin"] where FileManager.default.fileExists(atPath: dir + "/git") {
            paths.append(dir)
            break
        }
        return paths
    }

    var environment: [String: String] {
        var env = ["RELAYBOX_DIENST_CONFIG": configURL.path, "RELAYBOX_STATE": state.path, "HOME": root.path]
        env.merge(extraEnvironment) { _, new in new }
        return env
    }

    var programs: DienstPrograms {
        var env = ["KI_ATTRAPPE_LOG": kiLog.path, "GH_ATTRAPPE_LOG": root.appendingPathComponent("gh.log").path]
        env.merge(extraEnvironment) { _, new in new }
        let box = AttachedBox(owner: self)
        return DienstPrograms(searchPaths: Self.searchPaths, environment: env, runAttached: { path, args, _ in
            box.record([path] + args)
            return 0
        })
    }

    func env(now: Date = Date(), stop: @escaping () -> Bool = { true }) -> DienstEnvironment {
        let io = DienstIO(write: { [unowned self] in self.lines.append($0) },
                          writeError: { [unowned self] in self.errors.append($0) },
                          readLine: { [unowned self] in self.answers.isEmpty ? nil : self.answers.removeFirst() })
        return DienstEnvironment(environment: environment, io: io, programs: programs, now: { now }, stateDir: state,
                                 sleep: { _ in }, shouldStop: stop)
    }

    @discardableResult
    func run(_ args: String..., now: Date = Date()) -> Int32 {
        lines = []
        errors = []
        return DienstCLI.run(args, env: env(now: now))
    }

    var output: String { lines.joined(separator: "\n") }
    var errorOutput: String { errors.joined(separator: "\n") }

    /// A `dienst.conf` with these lines (rights 0600).
    func writeConfig(_ text: String) throws {
        try Data(text.utf8).write(to: configURL)
        try PrivateFiles.setRights(0o600, of: configURL)
    }

    func basicConfig(name: String = "bauserver", projects: String = "wetterstation", extra: String = "") -> String {
        """
        NAME="\(name)"
        POOL="\(pool.path)"
        DATEN="\(data.path)"
        PROJEKTE="\(projects)"
        GIT_NAME="Relaybox-Dienst \(name)"
        GIT_EMAIL="\(name)@users.noreply.example"
        SETZZEIT_SEK="30"
        LAUSCHT="127.0.0.1:0"
        \(extra)
        """
    }

    func taskPool(machine: String = "buero-mac") -> TaskPool {
        TaskPool(poolPath: pool.path, machineName: machine, stateDir: state)
    }

    /// The site of the web page for a dienst `name` on this pool (RF-62) – `dienst.conf` is written when it is missing.
    func site(name: String = "bauserver", projects: [String] = ["wetterstation"], logins: [String: String] = [:],
              poolProblem: String? = nil, secrets: [String] = [], calendar: Calendar = .current,
              carry: @escaping @Sendable (String) -> Void = { _ in }) throws -> DienstSite {
        if !FileManager.default.fileExists(atPath: configURL.path) {
            try writeConfig(basicConfig(name: "bauserver", projects: projects.joined(separator: ",")))
        }
        let config = DienstConfig.load(from: configURL, environment: [:]) ?? DienstConfig()
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        return DienstSite(name: name, pool: taskPool(machine: name), projects: projects, config: config, configURL: configURL,
                          data: data, limit: DienstRunLimit(configURL: configURL, initial: config),
                          journal: DienstJournal(data: data, calendar: calendar), logins: { logins },
                          poolProblem: { poolProblem }, secrets: secrets, carry: carry)
    }

    /// Runs git in `cwd` (test setup); fails the test when git fails.
    @discardableResult
    static func git(_ args: [String], in cwd: URL, file: StaticString = #filePath, line: UInt = #line) -> String {
        let result = Shell.run(executable: AIRunner.findExecutable("git", searchPaths: searchPaths) ?? "/usr/bin/git",
                               arguments: ["-c", "user.name=Test", "-c", "user.email=test@example.invalid"] + args,
                               cwd: cwd.path, timeout: 30, stdin: .closed)
        XCTAssertTrue(result.ok, "git \(args.joined(separator: " ")): \(result.stderr)", file: file, line: line)
        return result.stdout
    }
}

private final class AttachedBox: @unchecked Sendable {
    weak var owner: DienstScratch?
    init(owner: DienstScratch) { self.owner = owner }
    func record(_ call: [String]) { owner?.attached.append(call) }
}
