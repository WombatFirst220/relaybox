import Foundation
import XCTest
@testable import RelayboxCore

/// A `gh` stand-in: keeps repository states in memory and records every call. Never touches GitHub.
final class FakeGitHub: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [[String]] = []
    private var repos: [String: (slug: String, state: GitHubCLI.RepoState)] = [:]
    var loggedIn = true
    var failArchive = false
    var installed = true

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var calls: [[String]] { locked { _calls } }

    /// Only the calls that change something on GitHub, as `verb slug`.
    var changes: [String] {
        calls.filter { $0.count >= 3 && $0[0] == "repo" && ["edit", "archive", "unarchive"].contains($0[1]) }.map { "\($0[1]) \($0[2])" }
    }

    func add(_ slug: String, visibility: String, archived: Bool = false) {
        locked { repos[slug.lowercased()] = (slug, GitHubCLI.RepoState(visibility: visibility, isArchived: archived)) }
    }

    func state(_ slug: String) -> GitHubCLI.RepoState? {
        locked { repos[slug.lowercased()]?.state }
    }

    var cli: GitHubCLI {
        GitHubCLI(isInstalled: installed) { [self] args in handle(args) }
    }

    private func ok(_ out: String = "") -> GitSync.ShellResult { GitSync.ShellResult(exitCode: 0, stdout: out, stderr: "") }
    private func fail(_ err: String) -> GitSync.ShellResult { GitSync.ShellResult(exitCode: 1, stdout: "", stderr: err) }

    private func handle(_ args: [String]) -> GitSync.ShellResult {
        locked {
            _calls.append(args)
            guard args.count >= 2 else { return fail("usage") }
            switch (args[0], args[1]) {
            case ("auth", "status"):
                return loggedIn ? ok() : fail("You are not logged into any GitHub hosts.")
            case ("repo", "view"):
                guard let r = repos[args[2].lowercased()] else { return fail("GraphQL: Could not resolve to a Repository") }
                return ok(#"{"isArchived":\#(r.state.isArchived),"visibility":"\#(r.state.visibility)"}"#)
            case ("repo", "edit"):
                guard var r = repos[args[2].lowercased()] else { return fail("not found") }
                guard !r.state.isArchived else { return fail("archived repositories cannot be edited") }
                if let i = args.firstIndex(of: "--visibility") { r.state.visibility = args[i + 1].uppercased() }
                repos[args[2].lowercased()] = r
                return ok()
            case ("repo", "archive"):
                guard !failArchive else { return fail("HTTP 502: Bad Gateway") }
                repos[args[2].lowercased()]?.state.isArchived = true
                return ok()
            case ("repo", "unarchive"):
                repos[args[2].lowercased()]?.state.isArchived = false
                return ok()
            case ("repo", "list"):
                let items = repos.values.filter { $0.state.isArchived }.sorted { $0.slug < $1.slug }.map {
                    #"{"nameWithOwner":"\#($0.slug)","visibility":"\#($0.state.visibility)","description":"Beschreibung","pushedAt":"2025-03-04T05:06:07Z","url":"https://github.com/\#($0.slug)"}"#
                }
                return ok("[" + items.joined(separator: ",") + "]")
            default:
                return fail("unknown command")
            }
        }
    }
}

final class ProjectArchiveTests: XCTestCase {
    private var tmp: URL!
    private var poolDir: URL!
    private var devDir: URL!
    private var trashDir: URL!
    private var remote: URL!
    private var gh: FakeGitHub!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-archive-\(UUID().uuidString)")
        poolDir = tmp.appendingPathComponent("pool")
        devDir = tmp.appendingPathComponent("Developer")
        trashDir = tmp.appendingPathComponent("Trash")
        remote = tmp.appendingPathComponent("remote.git")
        for d in [poolDir!, devDir!, trashDir!, remote!] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        gh = FakeGitHub()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: helpers

    @discardableResult
    private func git(_ args: [String], in dir: URL) throws -> String {
        let r = GitSync.runGit(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + args, cwd: dir.path)
        guard r.ok else { throw NSError(domain: "git", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "git \(args): \(r.stderr)"]) }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func commit(_ file: String, in dir: URL) throws {
        try file.write(to: dir.appendingPathComponent(file), atomically: true, encoding: .utf8)
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", file], in: dir)
    }

    /// `<Developer>/Demo`, pushed to the local bare remote, clean.
    @discardableResult
    private func makeClone(_ name: String = "Demo") throws -> URL {
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)
        let dir = devDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"], in: dir)
        try git(["config", "user.name", "Test"], in: dir)
        try git(["config", "user.email", "test@example.invalid"], in: dir)
        try git(["config", "commit.gpgsign", "false"], in: dir)
        try commit("readme", in: dir)
        try git(["remote", "add", "origin", remote.path], in: dir)
        try git(["push", "-q", "-u", "origin", "main"], in: dir)
        return dir
    }

    private var pool: TaskPool { TaskPool(poolPath: poolDir.path, machineName: "testrechner") }

    private func archiver(trash: ProjectArchive.Trasher? = nil) -> ProjectArchive {
        let trashDir = self.trashDir!
        let defaultTrash: ProjectArchive.Trasher = { url in
            let dest = trashDir.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.moveItem(at: url, to: dest)
                return .trashed(dest.path)
            } catch {
                return .left(error.localizedDescription)
            }
        }
        return ProjectArchive(pool: pool, projectsDir: devDir.path, machine: "testrechner", gh: gh.cli, trash: trash ?? defaultTrash)
    }

    /// Pool with project Demo (GitHub acme/demo) in category Arbeit and two open Vorhaben + one done.
    private func setUpDemoProject(visibility: String = "PUBLIC") throws {
        try pool.addProject(ProjectEntry(name: "Demo", remote: "https://github.com/acme/demo.git"))
        try pool.addProject(ProjectEntry(name: "Anderes", remote: "git@github.com:acme/anderes.git"))
        try pool.saveOrganization(Organization(categories: [ProjectCategory(name: "Arbeit", projects: ["Demo", "Anderes"])]))
        try pool.createItem(project: "Demo", title: "Login")
        try pool.createItem(project: "Demo", title: "Export", stage: .build)
        try pool.createItem(project: "Demo", title: "Alt", stage: .done)
        gh.add("acme/demo", visibility: visibility)
    }

    // MARK: slug parsing

    func testSlugParsingAcceptsGitHubRemotesOnly() {
        let good: [(String, String)] = [
            ("https://github.com/acme/demo.git", "acme/demo"),
            ("https://github.com/acme/demo", "acme/demo"),
            ("https://github.com/acme/demo/", "acme/demo"),
            ("http://github.com/acme/demo.git", "acme/demo"),
            ("https://user:token@github.com/Acme/Demo.git", "Acme/Demo"),
            ("https://www.github.com/acme/my.repo", "acme/my.repo"),
            ("git@github.com:acme/demo.git", "acme/demo"),
            ("git@github.com:acme/demo", "acme/demo"),
            ("ssh://git@github.com/acme/demo.git", "acme/demo"),
            ("ssh://git@github.com:22/acme/demo.git", "acme/demo"),
            ("ssh://git@ssh.github.com:443/acme/demo.git", "acme/demo"),
            ("git://github.com/acme/demo.git", "acme/demo"),
            ("  https://GitHub.com/acme/demo_2.git\n", "acme/demo_2")
        ]
        for (remote, want) in good {
            XCTAssertEqual(GitHubSlug.parse(remote: remote)?.full, want, remote)
        }
        let bad = [
            "", "-", "/srv/git/demo.git", "../demo.git", "https://gitlab.com/acme/demo.git", "git@gitlab.com:acme/demo.git",
            "https://github.com/acme", "https://github.com/acme/demo/tree/main", "https://github.example.com/acme/demo.git",
            "ftp://github.com/acme/demo.git", "https://github.com/ac me/demo.git", "acme/demo"
        ]
        for remote in bad {
            XCTAssertNil(GitHubSlug.parse(remote: remote), remote)
        }
        // what a person types
        XCTAssertEqual(GitHubSlug.parse(input: "acme/demo")?.full, "acme/demo")
        XCTAssertEqual(GitHubSlug.parse(input: "github.com/acme/demo")?.full, "acme/demo")
        XCTAssertEqual(GitHubSlug.parse(input: "git@github.com:acme/demo.git")?.full, "acme/demo")
        XCTAssertNil(GitHubSlug.parse(input: "Demo"))
        XCTAssertNil(GitHubSlug.parse(input: "./demo"))
        XCTAssertNil(GitHubSlug.parse(input: "/abs/demo"))
        XCTAssertTrue(GitHubSlug.parse(input: "Acme/Demo")!.sameRepo(as: GitHubSlug.parse(input: "acme/demo")!))
        XCTAssertEqual(GitHubSlug.parse(input: "acme/demo")?.httpsRemote, "https://github.com/acme/demo.git")
    }

    // MARK: safety checks (real git, local bare remote)

    func testSafetyChecksFindEverythingNotOnGitHub() throws {
        let dir = try makeClone()
        let slug = GitHubSlug.parse(input: "acme/demo")
        func check() -> ArchiveError? { ProjectArchive.localSafetyProblem(folder: dir.path, name: "Demo", slug: slug, fetch: true) }

        XCTAssertNil(check(), "clean and pushed")
        XCTAssertNil(ProjectArchive.localSafetyProblem(folder: devDir.appendingPathComponent("fehlt").path, name: "X", slug: slug, fetch: true), "no folder, nothing to lose")

        // uncommitted (also untracked) changes
        try "x".write(to: dir.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(check()?.message.contains("1 ungesicherte Änderung") == true, check()?.message ?? "")
        XCTAssertTrue(check()?.hint.contains("rb park") == true)
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", "neu"], in: dir)

        // unpushed commit on a branch with upstream
        XCTAssertTrue(check()?.message.contains("noch nicht auf GitHub") == true, check()?.message ?? "")
        XCTAssertTrue(check()?.message.contains("„main“ (1 Änderung)") == true)
        try git(["push", "-q"], in: dir)
        XCTAssertNil(check())

        // parked with rb park instead of pushed: counts as safe
        try "y".write(to: dir.appendingPathComponent("wip.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(GitSync.park(project: ProjectEntry(name: "Demo"), projectsDir: devDir.path, machine: "testrechner").ok)
        XCTAssertNil(check(), "parked work is on GitHub under refs/relaybox/*")

        // a local branch without upstream: harmless while it has nothing of its own …
        try git(["switch", "-q", "-c", "feature/x"], in: dir)
        XCTAssertNil(check())
        // … but not with its own commits
        try commit("feature", in: dir)
        XCTAssertTrue(check()?.message.contains("nur auf diesem Rechner") == true, check()?.message ?? "")
        XCTAssertTrue(check()?.message.contains("„feature/x“") == true)
        try git(["push", "-q", "-u", "origin", "feature/x"], in: dir)
        XCTAssertNil(check())

        // set-aside changes (stash)
        try "z".write(to: dir.appendingPathComponent("readme"), atomically: true, encoding: .utf8)
        try git(["stash", "-q"], in: dir)
        XCTAssertTrue(check()?.message.contains("git stash") == true, check()?.message ?? "")
        try git(["stash", "drop", "-q"], in: dir)
        XCTAssertNil(check())

        // a folder pointing to another GitHub repository
        try git(["remote", "set-url", "origin", "https://github.com/acme/fork.git"], in: dir)
        XCTAssertTrue(ProjectArchive.localSafetyProblem(folder: dir.path, name: "Demo", slug: slug, fetch: false)?.message.contains("acme/fork") == true)
    }

    // MARK: archive

    func testArchivePublicProjectMakesPrivateBeforeArchivingAndKeepsBacklog() throws {
        try setUpDemoProject(visibility: "PUBLIC")
        let dir = try makeClone()
        let arch = archiver()

        let plan = try arch.prepareArchive("demo")  // any case
        XCTAssertEqual(plan.project.name, "Demo")
        XCTAssertEqual(plan.slug.full, "acme/demo")
        XCTAssertTrue(plan.wasPublic)
        XCTAssertEqual(plan.category, "Arbeit")
        XCTAssertEqual(plan.openItems, 2)
        XCTAssertTrue(plan.folderExists)
        XCTAssertTrue(plan.summary.joined().contains("privat geschaltet"))
        XCTAssertTrue(gh.changes.isEmpty, "preparing changes nothing")

        let report = try arch.archive(plan)
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(gh.changes, ["edit acme/demo", "archive acme/demo"], "private first: archived repos can't change visibility")
        XCTAssertTrue(gh.calls.contains(["repo", "edit", "acme/demo", "--visibility", "private", "--accept-visibility-change-consequences"]))
        XCTAssertTrue(gh.calls.contains(["repo", "archive", "acme/demo", "--yes"]))
        XCTAssertEqual(gh.state("acme/demo"), GitHubCLI.RepoState(visibility: "PRIVATE", isArchived: true))
        XCTAssertTrue(report.lines.joined().contains("privat geschaltet und archiviert"))
        XCTAssertTrue(report.lines.joined().contains("Papierkorb"))

        // out of Relaybox, backlog kept
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Anderes"])
        XCTAssertEqual(pool.loadOrganization().categories, [ProjectCategory(name: "Arbeit", projects: ["Anderes"])])
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3, "the backlog stays in the pool")

        // record for every machine
        let rec = try XCTUnwrap(pool.loadArchiveRecord(named: "Demo"))
        XCTAssertEqual(rec.slug, "acme/demo")
        XCTAssertEqual(rec.remote, "https://github.com/acme/demo.git")
        XCTAssertEqual(rec.category, "Arbeit")
        XCTAssertEqual(rec.previousVisibility, "PUBLIC")
        XCTAssertEqual(rec.machine, "testrechner")

        // folder moved to the trash, not deleted
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashDir.appendingPathComponent("Demo/readme").path))
        XCTAssertEqual(report.trashedTo, trashDir.appendingPathComponent("Demo").path)
    }

    func testArchivePrivateProjectWithoutLocalFolderDoesNotTouchVisibility() throws {
        try setUpDemoProject(visibility: "PRIVATE")
        let arch = archiver()
        let plan = try arch.prepareArchive("Demo")
        XCTAssertFalse(plan.folderExists)
        let report = try arch.archive(plan)
        XCTAssertTrue(report.complete)
        XCTAssertEqual(gh.changes, ["archive acme/demo"])
        XCTAssertEqual(pool.loadArchiveRecord(named: "Demo")?.wasPublic, false)
        XCTAssertTrue(report.lines.joined().contains("kein Ordner"))
    }

    func testArchiveRefusesAndChangesNothing() throws {
        try setUpDemoProject()
        try pool.addProject(ProjectEntry(name: "Lokal", remote: "/srv/git/lokal.git"))
        let arch = archiver()

        // unknown project (no guessing for a destructive command)
        XCTAssertThrowsError(try arch.prepareArchive("Dem")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("gibt es in Relaybox nicht") == true)
            XCTAssertTrue((err as? ArchiveError)?.hint.contains("„Demo“") == true)
        }
        // no GitHub repository
        XCTAssertThrowsError(try arch.prepareArchive("Lokal")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("nicht auf GitHub") == true)
        }
        // gh logged out
        gh.loggedIn = false
        XCTAssertThrowsError(try arch.prepareArchive("Demo")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("nicht bei GitHub angemeldet") == true)
        }
        // gh missing
        gh.loggedIn = true
        gh.installed = false
        XCTAssertThrowsError(try archiver().prepareArchive("Demo")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("gh (GitHub CLI) fehlt") == true)
        }
        gh.installed = true
        // unsaved work in the folder
        let dir = try makeClone()
        try "x".write(to: dir.appendingPathComponent("offen.txt"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try arch.prepareArchive("Demo")) { err in
            XCTAssertTrue((err as? ArchiveError)?.hint.contains("rb park") == true)
        }

        XCTAssertTrue(gh.changes.isEmpty)
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Demo", "Anderes", "Lokal"])
        XCTAssertTrue(pool.loadArchiveRecords().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testFailedArchiveAfterMakingPrivateIsReportedAndRepeatable() throws {
        try setUpDemoProject(visibility: "PUBLIC")
        let dir = try makeClone()
        let arch = archiver()

        gh.failArchive = true
        let first = try arch.archive(try arch.prepareArchive("Demo"))
        XCTAssertFalse(first.complete)
        XCTAssertTrue(first.problems.joined().contains("rb archivieren Demo"))
        XCTAssertEqual(gh.state("acme/demo"), GitHubCLI.RepoState(visibility: "PRIVATE", isArchived: false))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Demo", "Anderes"], "stays in Relaybox until GitHub is done")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(pool.loadArchiveRecord(named: "Demo")?.previousVisibility, "PUBLIC", "remembered although GitHub now says private")

        gh.failArchive = false
        let plan = try arch.prepareArchive("Demo")
        XCTAssertTrue(plan.wasPublic)
        let second = try arch.archive(plan)
        XCTAssertTrue(second.complete, second.problems.joined())
        XCTAssertEqual(gh.changes, ["edit acme/demo", "archive acme/demo", "archive acme/demo"], "no second visibility change")
        XCTAssertEqual(pool.loadArchiveRecord(named: "Demo")?.previousVisibility, "PUBLIC")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testArchiveWithNothingChangedOnGitHubLeavesNoRecord() throws {
        try setUpDemoProject(visibility: "PRIVATE")
        gh.failArchive = true
        let arch = archiver()
        XCTAssertThrowsError(try arch.archive(try arch.prepareArchive("Demo"))) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("nichts geändert") == true)
        }
        XCTAssertTrue(pool.loadArchiveRecords().isEmpty)
        XCTAssertEqual(pool.loadProjects().count, 2)
    }

    func testTrashFailureIsReportedAndRepeatable() throws {
        try setUpDemoProject()
        let dir = try makeClone()
        let failing = archiver(trash: { _ in .left("kein Papierkorb") })
        let first = try failing.archive(try failing.prepareArchive("Demo"))
        XCTAssertFalse(first.complete)
        XCTAssertTrue(first.problems.joined().contains("blieb liegen: kein Papierkorb"))
        XCTAssertTrue(first.lines.joined().contains("archiviert"), "what did work is reported too")
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Anderes"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        // the project is no longer listed, the record still knows it
        let arch = archiver()
        let plan = try arch.prepareArchive("Demo")
        XCTAssertFalse(plan.isInRelaybox)
        XCTAssertTrue(plan.github.isArchived)
        XCTAssertEqual(plan.category, "Arbeit")
        let second = try arch.archive(plan)
        XCTAssertTrue(second.complete, second.problems.joined())
        XCTAssertEqual(gh.changes, ["edit acme/demo", "archive acme/demo"], "GitHub isn't touched again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    // MARK: pool record & project removal

    func testArchiveRecordRoundTrip() throws {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let rec = ArchiveRecord(name: "Mein: Projekt", remote: "git@github.com:acme/demo.git", slug: "acme/demo", relativePath: "Kunde/Demo", category: "Arbeit", previousVisibility: "PUBLIC", archivedAt: when, machine: "m1")
        try pool.saveArchiveRecord(rec)
        XCTAssertEqual(pool.loadArchiveRecords(), [rec])
        XCTAssertEqual(pool.loadArchiveRecord(named: "mein: projekt"), rec)
        XCTAssertTrue(rec.wasPublic)
        XCTAssertEqual(rec.githubSlug?.full, "acme/demo")

        // a sync service's conflict copy: the newer record wins, removing deletes both
        var newer = rec
        newer.archivedAt = when.addingTimeInterval(60)
        newer.machine = "m2"
        let data = try { () throws -> Data in
            let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return try e.encode(newer)
        }()
        try data.write(to: poolDir.appendingPathComponent("archive/Mein_ Projekt (conflicted copy).json"))
        XCTAssertEqual(pool.loadArchiveRecords().map(\.machine), ["m2"])
        try pool.removeArchiveRecord(named: "Mein: Projekt")
        XCTAssertTrue(pool.loadArchiveRecords().isEmpty)
    }

    func testRemovingProjectKeepsBacklogAndFeatures() throws {
        try setUpDemoProject()
        try pool.createFeature(project: "Demo", title: "Großes Ding")
        try pool.removeProject(named: "Demo")
        XCTAssertFalse(pool.loadProjects().contains { $0.name == "Demo" })
        XCTAssertNil(pool.loadOrganization().category(of: "Demo"))
        XCTAssertEqual(pool.loadItems(project: "Demo").map(\.title).sorted(), ["Alt", "Export", "Login"])
        XCTAssertEqual(pool.loadFeatures(project: "Demo").map(\.title), ["Großes Ding"])
    }

    // MARK: list

    func testListMergesGitHubAndPoolRecords() throws {
        try setUpDemoProject(visibility: "PUBLIC")
        try makeClone()
        let arch = archiver()
        _ = try arch.archive(try arch.prepareArchive("Demo"))
        gh.add("acme/alt", visibility: "PUBLIC", archived: true)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Weg", remote: "", slug: "acme/weg", previousVisibility: "PRIVATE", machine: "m"))

        let listing = arch.listArchived()
        XCTAssertNil(listing.githubProblem)
        XCTAssertTrue(gh.calls.contains(["repo", "list", "--archived", "--limit", "1000", "--json", "nameWithOwner,visibility,description,pushedAt,url"]))
        XCTAssertEqual(listing.entries.map(\.slug.full), ["acme/demo", "acme/weg", "acme/alt"])
        let demo = listing.entries[0]
        XCTAssertTrue(demo.isRelayboxProject)
        XCTAssertTrue(demo.wasPublic)
        XCTAssertEqual(demo.openItems, 2)
        XCTAssertEqual(demo.isArchivedOnGitHub, true)
        XCTAssertEqual(demo.repo?.visibility, "PRIVATE")
        XCTAssertNotNil(demo.repo?.pushedAt)
        XCTAssertEqual(listing.entries[1].isArchivedOnGitHub, false, "a record GitHub doesn't list as archived")
        let alt = listing.entries[2]
        XCTAssertFalse(alt.isRelayboxProject)
        XCTAssertEqual(alt.name, "alt")
        XCTAssertEqual(alt.repo?.description, "Beschreibung")

        // without gh: the pool's records only, with the reason
        gh.loggedIn = false
        let offline = arch.listArchived()
        XCTAssertNotNil(offline.githubProblem)
        XCTAssertEqual(offline.entries.map(\.slug.full), ["acme/demo", "acme/weg"])
        XCTAssertNil(offline.entries[0].isArchivedOnGitHub)
    }

    // MARK: reactivate

    func testReactivateRestoresProjectCategoryAndBacklogAndStaysPrivate() throws {
        try setUpDemoProject(visibility: "PUBLIC")
        try makeClone()
        let arch = archiver()
        _ = try arch.archive(try arch.prepareArchive("Demo"))
        // the category is gone meanwhile: it comes back
        try pool.saveOrganization(Organization(categories: [ProjectCategory(name: "Privat", projects: ["Anderes"])]))
        // clone from the local bare remote instead of github.com
        var rec = try XCTUnwrap(pool.loadArchiveRecord(named: "Demo"))
        rec.remote = remote.path
        try pool.saveArchiveRecord(rec)

        let report = try arch.reactivate("acme/demo")
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(gh.changes, ["edit acme/demo", "archive acme/demo", "unarchive acme/demo"], "never public again")
        XCTAssertTrue(gh.calls.contains(["repo", "unarchive", "acme/demo", "--yes"]))
        XCTAssertEqual(gh.state("acme/demo"), GitHubCLI.RepoState(visibility: "PRIVATE", isArchived: false))
        XCTAssertTrue(report.lines.joined().contains("bleibt privat (vor dem Archivieren war es öffentlich)"))
        XCTAssertTrue(report.lines.joined().contains("2 offene Vorhaben sind wieder da"))

        XCTAssertEqual(pool.loadProjects().last, ProjectEntry(name: "Demo", remote: remote.path))
        XCTAssertEqual(pool.loadOrganization().category(of: "Demo"), "Arbeit")
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3)
        XCTAssertNil(pool.loadArchiveRecord(named: "Demo"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: devDir.appendingPathComponent("Demo/readme").path), "cloned again")
        XCTAssertTrue(FileManager.default.fileExists(atPath: devDir.appendingPathComponent("Demo/.relaybox/backlog.md").path))

        // again (archived outside Relaybox meanwhile): nothing breaks, no second entry
        try pool.addProject(ProjectEntry(name: "Demo", remote: "https://github.com/acme/demo.git"))
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        let again = try arch.reactivate("Demo")
        XCTAssertTrue(again.complete, again.problems.joined())
        XCTAssertEqual(pool.loadProjects().filter { $0.name == "Demo" }.count, 1)
    }

    func testReactivateRepoArchivedOutsideRelaybox() throws {
        gh.add("acme/alt", visibility: "PUBLIC", archived: true)
        gh.add("other/alt2", visibility: "PRIVATE", archived: true)
        // already lying here: no clone needed
        try FileManager.default.createDirectory(at: devDir.appendingPathComponent("alt"), withIntermediateDirectories: true)
        let arch = archiver()

        let report = try arch.reactivate("alt")  // bare repo name, looked up among the archived repos
        XCTAssertTrue(report.complete, report.problems.joined())
        XCTAssertEqual(gh.changes, ["unarchive acme/alt"])
        XCTAssertTrue(report.lines.joined().contains("öffentlich, Relaybox ändert daran nichts"))
        XCTAssertEqual(pool.loadProjects(), [ProjectEntry(name: "alt", remote: "https://github.com/acme/alt.git")])
        XCTAssertNil(pool.loadOrganization().category(of: "alt"))

        XCTAssertThrowsError(try arch.reactivate("gibtsnicht")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("gibt es nicht") == true)
        }
    }

    func testReactivateRefusesNameClashWithOtherProject() throws {
        try pool.addProject(ProjectEntry(name: "alt", remote: "https://github.com/someone/else.git"))
        gh.add("acme/alt", visibility: "PRIVATE", archived: true)
        XCTAssertThrowsError(try archiver().reactivate("acme/alt")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("schon ein anderes Projekt") == true)
        }
        XCTAssertTrue(gh.changes.isEmpty)
    }

    // MARK: freedesktop trash (Linux; testable everywhere)

    func testFreedesktopTrashMovesAndRemembersOrigin() throws {
        let home = tmp.appendingPathComponent("share/Trash")
        let folder = tmp.appendingPathComponent("Mein Projekt")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "x".write(to: folder.appendingPathComponent("datei"), atomically: true, encoding: .utf8)

        let when = Date(timeIntervalSince1970: 1_800_000_000)
        guard case .trashed(let path?) = Trash.moveToFreedesktopTrash(folder, trashHome: home, now: when) else { return XCTFail("not trashed") }
        XCTAssertEqual(path, home.appendingPathComponent("files/Mein Projekt").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path + "/datei"))
        let info = try String(contentsOf: home.appendingPathComponent("info/Mein Projekt.trashinfo"), encoding: .utf8)
        XCTAssertTrue(info.hasPrefix("[Trash Info]\nPath=/"))
        XCTAssertTrue(info.contains("Mein%20Projekt"))
        XCTAssertTrue(info.contains("DeletionDate="))

        // same name again: does not overwrite
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard case .trashed(let second?) = Trash.moveToFreedesktopTrash(folder, trashHome: home) else { return XCTFail("not trashed") }
        XCTAssertEqual(second, home.appendingPathComponent("files/Mein Projekt 2").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path + "/datei"))

        guard case .left = Trash.moveToFreedesktopTrash(folder, trashHome: home) else { return XCTFail("missing folder can't be trashed") }
    }
}
