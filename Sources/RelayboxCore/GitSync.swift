import Foundation

/// Pure Git-based state sync across machines (`refs/relaybox/<machine>`).
/// Machines NEVER need to know about each other, never need SSH, and never need a central server.
public enum GitSync {
    public struct ShellResult: Sendable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String
        public var ok: Bool { exitCode == 0 }
    }

    public struct ProjectGitStatus: Sendable {
        public let project: String
        public let existsLocally: Bool
        public let branch: String
        public let dirtyCount: Int
        public let aheadCount: Int
        public let behindCount: Int
        public let remoteRelays: [String]
    }

    #if !os(iOS)
    public static func runGit(_ args: [String], cwd: String) -> ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git"] + args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return ShellResult(
                exitCode: p.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            )
        } catch {
            return ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
    }

    public static func gitBranch(in dir: String) -> String {
        guard FileManager.default.fileExists(atPath: dir) else { return "-" }
        let r = runGit(["rev-parse", "--abbrev-ref", "HEAD"], cwd: dir)
        return r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : "-"
    }

    public static func gitDirtyCount(in dir: String) -> Int {
        guard FileManager.default.fileExists(atPath: dir) else { return 0 }
        let r = runGit(["status", "--porcelain"], cwd: dir)
        guard r.ok else { return 0 }
        return r.stdout.split(separator: "\n").filter { !$0.isEmpty }.count
    }

    public static func remoteURL(in dir: String) -> String {
        let r = runGit(["remote", "get-url", "origin"], cwd: dir)
        return r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    public static func status(of project: ProjectEntry, projectsDir: String) -> ProjectGitStatus {
        let path = project.localPath(projectsDir: projectsDir)
        guard FileManager.default.fileExists(atPath: path) else {
            return ProjectGitStatus(project: project.name, existsLocally: false, branch: "-", dirtyCount: 0, aheadCount: 0, behindCount: 0, remoteRelays: [])
        }
        let branch = gitBranch(in: path)
        let dirty = gitDirtyCount(in: path)
        var ahead = 0
        var behind = 0
        let ab = runGit(["rev-list", "--left-right", "--count", "HEAD...@{u}"], cwd: path)
        if ab.ok {
            let parts = ab.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
            if parts.count == 2 {
                ahead = Int(parts[0]) ?? 0
                behind = Int(parts[1]) ?? 0
            }
        }
        let refs = runGit(["for-each-ref", "--format=%(refname:short)", "refs/relaybox/"], cwd: path)
        let relays = refs.ok ? refs.stdout.split(separator: "\n").map(String.init) : []
        return ProjectGitStatus(project: project.name, existsLocally: true, branch: branch, dirtyCount: dirty, aheadCount: ahead, behindCount: behind, remoteRelays: relays)
    }

    /// Parks current open work on `refs/relaybox/<machine>` so any other machine can pick it up.
    public static func park(project: ProjectEntry, projectsDir: String, machine: String) -> (ok: Bool, message: String) {
        let path = project.localPath(projectsDir: projectsDir)
        guard FileManager.default.fileExists(atPath: path) else {
            return (false, "\(project.name): liegt nicht lokal unter \(path).")
        }
        let dirty = gitDirtyCount(in: path)
        if dirty > 0 {
            _ = runGit(["add", "-A"], cwd: path)
            let commit = runGit(["commit", "-m", "relaybox: Stand gesichert (\(machine))"], cwd: path)
            if !commit.ok {
                return (false, "\(project.name): Konnte Stand nicht sichern (\(commit.stderr.trimmingCharacters(in: .whitespacesAndNewlines))).")
            }
        }
        let pushRef = "HEAD:refs/relaybox/\(machine)"
        let push = runGit(["push", "--force", "origin", pushRef], cwd: path)
        if !push.ok {
            return (false, "\(project.name): Push fehlgeschlagen (\(push.stderr.trimmingCharacters(in: .whitespacesAndNewlines))).")
        }
        return (true, "\(project.name): Stand gesichert (\(dirty > 0 ? "\(dirty) Dateien" : "aktueller Commit")) → refs/relaybox/\(machine)")
    }

    /// Pulls latest `origin` + any parked `refs/relaybox/*` work from other machines into the local checkout.
    public static func sync(project: ProjectEntry, projectsDir: String, machine: String) -> (ok: Bool, message: String) {
        let path = project.localPath(projectsDir: projectsDir)
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            guard !project.remote.isEmpty, project.remote != "-" else {
                return (false, "\(project.name): Kein Git-Remote konfiguriert.")
            }
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            let clone = runGit(["clone", project.remote, path], cwd: parent)
            if !clone.ok {
                return (false, "\(project.name): Klonen fehlgeschlagen (\(clone.stderr.trimmingCharacters(in: .whitespacesAndNewlines))).")
            }
        }

        if gitDirtyCount(in: path) > 0 {
            return (false, "\(project.name): Offene lokale Änderungen – bitte erst mit `rb park` sichern.")
        }

        let fetch = runGit(["fetch", "origin", "--prune", "+refs/relaybox/*:refs/relaybox/*"], cwd: path)
        if !fetch.ok {
            return (false, "\(project.name): Fetch fehlgeschlagen (\(fetch.stderr.trimmingCharacters(in: .whitespacesAndNewlines))).")
        }

        // Check if another machine parked a newer commit on refs/relaybox/*
        let list = runGit(["for-each-ref", "--sort=-committerdate", "--format=%(refname) %(committerdate:unix)", "refs/relaybox/"], cwd: path)
        let headTsStr = runGit(["show", "-s", "--format=%ct", "HEAD"], cwd: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let headTs = Int(headTsStr) ?? 0

        if list.ok {
            for line in list.stdout.split(separator: "\n") {
                let parts = line.split(separator: " ")
                guard parts.count == 2 else { continue }
                let ref = String(parts[0])
                let ts = Int(parts[1]) ?? 0
                if ref != "refs/relaybox/\(machine)" && ts > headTs {
                    let ff = runGit(["merge", "--ff-only", ref], cwd: path)
                    if ff.ok {
                        let source = ref.replacingOccurrences(of: "refs/relaybox/", with: "")
                        return (true, "\(project.name): Stand von \(source) übernommen.")
                    }
                }
            }
        }

        let pull = runGit(["pull", "--ff-only"], cwd: path)
        if pull.ok {
            return (true, "\(project.name): Aktuell (\(gitBranch(in: path))).")
        }
        return (true, "\(project.name): Abgeglichen (\(gitBranch(in: path))).")
    }
    #endif
}
