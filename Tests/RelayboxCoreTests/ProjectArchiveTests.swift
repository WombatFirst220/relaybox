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
    /// Owners that are organizations: `gh repo list` without an owner leaves their repositories out.
    var orgs: [String] = []
    /// Old `gh` versions have no `gh org list`.
    var orgListWorks = true
    /// `gh repo list` fails as without a network.
    var listFails = false
    /// Open pull requests by `<owner/repo>:<head>` → address (`gh pr create`/`gh pr view`).
    private var pulls: [String: String] = [:]
    /// What `gh pr create` got on its standard input, one entry per call.
    private var _inputs: [String] = []
    /// `gh pr create` for an existing pull request says so without its address (older `gh`).
    var existingWithoutURL = false
    /// `gh pr create` fails with this text (exit 1).
    var createFails: String?

    var inputs: [String] { locked { _inputs } }

    func addPull(_ slug: String, head: String, url: String) {
        locked { pulls["\(slug.lowercased()):\(head)"] = url }
    }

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
        GitHubCLI(isInstalled: installed, inputRunner: { [self] args, input in handle(args, input: input) })
    }

    private func ok(_ out: String = "") -> GitSync.ShellResult { GitSync.ShellResult(exitCode: 0, stdout: out, stderr: "") }
    private func fail(_ err: String) -> GitSync.ShellResult { GitSync.ShellResult(exitCode: 1, stdout: "", stderr: err) }

    /// The value of `--name=value` (or `--name value`) in `args`.
    private func value(_ name: String, in args: [String]) -> String? {
        if let joined = args.first(where: { $0.hasPrefix(name + "=") }) { return String(joined.dropFirst(name.count + 1)) }
        if let i = args.firstIndex(of: name), i + 1 < args.count { return args[i + 1] }
        return nil
    }

    private func handle(_ args: [String], input: Data? = nil) -> GitSync.ShellResult {
        locked {
            _calls.append(args)
            guard args.count >= 2 else { return fail("usage") }
            switch (args[0], args[1]) {
            case ("auth", "status"):
                return loggedIn ? ok() : fail("You are not logged into any GitHub hosts.")
            case ("pr", "create"):
                guard loggedIn else {
                    return GitSync.ShellResult(exitCode: 4, stdout: "",
                                               stderr: "To get started with GitHub CLI, please run:  gh auth login")
                }
                guard value("--body-file", in: args) == "-", let input else { return fail("body expected on stdin") }
                _inputs.append(String(decoding: input, as: UTF8.self))
                if let createFails { return fail(createFails) }
                guard let repo = value("--repo", in: args)?.lowercased(), let head = value("--head", in: args),
                      let base = value("--base", in: args), value("--title", in: args) != nil else { return fail("usage") }
                if let existing = pulls["\(repo):\(head)"] {
                    let said = "a pull request for branch \"\(head)\" into branch \"\(base)\" already exists"
                    return fail(existingWithoutURL ? said : said + ":\n" + existing)
                }
                let url = "https://github.com/\(repo)/pull/\(pulls.count + 1)"
                pulls["\(repo):\(head)"] = url
                return ok("\nCreating pull request for \(head) into \(base) in \(repo)\n\n" + url + "\n")
            case ("pr", "view"):
                guard args.count > 2, let repo = value("--repo", in: args)?.lowercased(),
                      let url = pulls["\(repo):\(args[2])"] else { return fail("no pull requests found for branch") }
                return ok(#"{"url":"\#(url)"}"#)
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
            case ("org", "list"):
                return orgListWorks ? ok(orgs.map { $0 + "\n" }.joined()) : fail("unknown command \"org\" for \"gh\"")
            case ("repo", "list"):
                guard !listFails else {
                    return fail("error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com")
                }
                let owner = args.count > 2 && !args[2].hasPrefix("--") ? args[2].lowercased() : nil
                let orgSet = Set(orgs.map { $0.lowercased() })
                let items = repos.values.filter { r in
                    let o = r.slug.split(separator: "/")[0].lowercased()
                    return r.state.isArchived && (owner.map { $0 == o } ?? !orgSet.contains(o))
                }.sorted { $0.slug < $1.slug }.map {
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
    /// Bare repositories standing in for github.com: git rewrites `https://github.com/<o>/<r>.git` to
    /// `<githubRoot>/<o>/<r>.git` (insteadOf via GIT_CONFIG_* in the environment), so folders carry real GitHub
    /// addresses and nothing goes over the network.
    private var githubRoot: URL!
    /// This machine's state folder (copies of shared backlogs) – never the real one.
    private var stateDir: URL!
    private var gh: FakeGitHub!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-archive-\(UUID().uuidString)")
        poolDir = tmp.appendingPathComponent("pool")
        devDir = tmp.appendingPathComponent("Developer")
        trashDir = tmp.appendingPathComponent("Trash")
        githubRoot = tmp.appendingPathComponent("github")
        stateDir = tmp.appendingPathComponent("state")
        for d in [poolDir!, devDir!, trashDir!, githubRoot!] {
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        env.set("GIT_CONFIG_COUNT", "1")
        env.set("GIT_CONFIG_KEY_0", "url.\(TestEnvironment.insteadOfAddress(githubRoot)).insteadOf")
        env.set("GIT_CONFIG_VALUE_0", "https://github.com/")
        // git sees only a test configuration: no settings, helpers or signing of the machine running the tests
        let gitConfig = tmp.appendingPathComponent("gitconfig")
        try "[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n"
            .write(to: gitConfig, atomically: true, encoding: .utf8)
        env.set("GIT_CONFIG_GLOBAL", gitConfig.path)
        env.set("GIT_CONFIG_NOSYSTEM", "1")
        env.set("GIT_TERMINAL_PROMPT", "0")
        env.isolateState(at: tmp.appendingPathComponent("state-from-env"))
        gh = FakeGitHub()
    }

    override func tearDownWithError() throws {
        env.restore()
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

    /// `<Developer>/Demo` with origin `https://github.com/acme/demo.git` (a local bare repository), pushed, clean.
    @discardableResult
    private func makeClone(_ name: String = "Demo", slug: String = "acme/demo") throws -> URL {
        let remote = githubRoot.appendingPathComponent("\(slug).git")
        try FileManager.default.createDirectory(at: remote, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: remote)
        let dir = devDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"], in: dir)
        try git(["config", "user.name", "Test"], in: dir)
        try git(["config", "user.email", "test@example.invalid"], in: dir)
        try git(["config", "commit.gpgsign", "false"], in: dir)
        try commit("readme", in: dir)
        try git(["remote", "add", "origin", "https://github.com/\(slug).git"], in: dir)
        try git(["push", "-q", "-u", "origin", "main"], in: dir)
        return dir
    }

    private var pool: TaskPool { TaskPool(poolPath: poolDir.path, machineName: "testrechner", stateDir: stateDir) }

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
        XCTAssertTrue(check()?.message.contains("beiseitegelegte Änderungen") == true, check()?.message ?? "")
        XCTAssertTrue(check()?.hint.contains("git stash pop") == true)
        XCTAssertFalse(check()?.appHint.contains("git ") == true, "no git commands in the app")
        try git(["stash", "drop", "-q"], in: dir)
        XCTAssertNil(check())

        // „Stand sichern“ helps (the app offers „Stand sichern und archivieren“) only when the open branch is all that
        // is missing: uncommitted changes, or unpushed commits on the open branch – not on another branch
        try "w".write(to: dir.appendingPathComponent("offen.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(check()?.kind, .parkHelps)
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", "offen"], in: dir)
        XCTAssertEqual(check()?.kind, .parkHelps, check()?.message ?? "")
        try git(["switch", "-q", "main"], in: dir)
        XCTAssertNotNil(check())
        XCTAssertEqual(check()?.kind, .other, "the unpushed branch isn't the open one: „Stand sichern“ wouldn't save it")
        try git(["switch", "-q", "feature/x"], in: dir)
        try git(["push", "-q"], in: dir)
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

    func testArchiveKeepsTheProjectsOwnAIsAndModels() throws {
        try setUpDemoProject(visibility: "PRIVATE")
        try pool.setModel("sonnet", role: .bauen, drive: "codex", project: "Demo")
        _ = try pool.setProjectDrive("codex", role: .bauen, project: "Demo", installed: [])
        let arch = archiver()
        let report = try arch.archive(try arch.prepareArchive("Demo"))
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertFalse(pool.loadProjects().contains { $0.name == "Demo" })
        // a reactivated project has its AIs and models again
        let org = pool.loadOrganization()
        XCTAssertEqual(org.drives.perProject["Demo"]?[.bauen], "codex")
        XCTAssertEqual(org.models.perProject["Demo"]?[.bauen]?["codex"], "sonnet")
        XCTAssertEqual(pool.drives(project: "Demo").config.develop, .codex)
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

    func testTrashImpossibleOnThatDriveIsNotOfferedAgain() throws {
        try setUpDemoProject()
        let dir = try makeClone()
        let arch = archiver(trash: { _ in .leftForGood("auf dem Laufwerk /mnt/data lässt sich kein Papierkorb anlegen") })
        let report = try arch.archive(try arch.prepareArchive("Demo"))
        XCTAssertFalse(report.complete)
        let cli = report.problems.joined(), app = report.appProblems.joined()
        XCTAssertTrue(cli.contains("blieb liegen: auf dem Laufwerk /mnt/data lässt sich kein Papierkorb anlegen."), cli)
        XCTAssertTrue(cli.hasSuffix("Selbst wegräumen, wenn er nicht mehr gebraucht wird."), cli)
        XCTAssertTrue(app.hasSuffix("Selbst wegräumen, wenn er nicht mehr gebraucht wird."), app)
        XCTAssertFalse(cli.contains("nochmal"), "trying again would fail the same way")
        XCTAssertFalse(app.contains("nochmal"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path), "never deleted")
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

    // MARK: leftover folders

    func testFolderOfProjectArchivedElsewhereIsReportedWithoutGitHub() throws {
        let dir = try makeClone()
        try "neu".write(to: dir.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        let when = ISO8601DateFormatter().date(from: "2026-03-04T12:00:00Z")!
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo",
                                                 previousVisibility: "PRIVATE", archivedAt: when, machine: "anderer"))
        let found = archiver().leftoverFolders()
        XCTAssertEqual(found.map(\.record.name), ["Demo"])
        XCTAssertEqual(found.first?.dirtyCount, 1)
        XCTAssertEqual(URL(fileURLWithPath: found.first?.folder ?? "").standardizedFileURL.path, dir.standardizedFileURL.path)
        let notice = try XCTUnwrap(found.first?.notice)
        XCTAssertTrue(notice.hasPrefix("„Demo“ wurde am 04.03.2026 auf anderer archiviert – der Ordner "), notice)
        XCTAssertTrue(notice.hasSuffix(" liegt hier noch (1 Datei geändert)."), notice)
        XCTAssertEqual(found.first?.hint, "Aufräumen: rb archivieren Demo  ·  Weiterarbeiten: rb reaktivieren Demo")
        XCTAssertTrue(gh.calls.isEmpty, "no gh, no network")

        // clean: no parenthesis
        try FileManager.default.removeItem(at: dir.appendingPathComponent("neu.txt"))
        XCTAssertTrue(try XCTUnwrap(archiver().leftoverFolders().first).notice.hasSuffix(" liegt hier noch."))

        // still in the project list: not a leftover
        try pool.addProject(ProjectEntry(name: "Demo", remote: "https://github.com/acme/demo.git"))
        XCTAssertTrue(archiver().leftoverFolders().isEmpty)
        XCTAssertTrue(gh.calls.isEmpty)
    }

    func testSyncTrashesTheSavedFolderOfAProjectArchivedElsewhere() throws {
        let dir = try makeClone()
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo",
                                                 previousVisibility: "PRIVATE", machine: "anderer"))
        let done = archiver().cleanUpLeftoverFolders()
        XCTAssertEqual(done.map(\.name), ["Demo"])
        XCTAssertTrue(try XCTUnwrap(done.first).wasTrashed)
        XCTAssertNil(done.first?.hint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path), "the folder left this machine")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashDir.appendingPathComponent("Demo").path), "only to the trash")
        let line = try XCTUnwrap(done.first?.line)
        XCTAssertTrue(line.hasPrefix("„Demo“ ist archiviert (auf anderer) – der Ordner "), line)
        XCTAssertTrue(line.hasSuffix(" liegt jetzt im Papierkorb."), line)
        XCTAssertTrue(gh.calls.isEmpty, "tidying up asks GitHub's CLI nothing")
        // nothing left: the next sync has nothing to do
        XCTAssertTrue(archiver().cleanUpLeftoverFolders().isEmpty)
    }

    func testSyncLeavesAFolderWithUnsavedWorkOfAProjectArchivedElsewhere() throws {
        let dir = try makeClone()
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo",
                                                 previousVisibility: "PRIVATE", machine: "anderer"))
        // a changed file
        try "neu".write(to: dir.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        var done = archiver().cleanUpLeftoverFolders()
        XCTAssertFalse(try XCTUnwrap(done.first).wasTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        let line = try XCTUnwrap(done.first?.line)
        XCTAssertTrue(line.hasPrefix("„Demo“ ist archiviert, der Ordner "), line)
        XCTAssertTrue(line.contains(" bleibt liegen: "), line)
        XCTAssertEqual(done.first?.hint, "Aufräumen: rb archivieren Demo  ·  Weiterarbeiten: rb reaktivieren Demo")

        // a commit that GitHub doesn't have
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", "nur hier"], in: dir)
        done = archiver().cleanUpLeftoverFolders()
        XCTAssertFalse(try XCTUnwrap(done.first).wasTrashed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        // the trash refuses: stays, with the reason
        try git(["push", "-q", "origin", "main"], in: dir)
        done = archiver(trash: { _ in .left("kein Papierkorb") }).cleanUpLeftoverFolders()
        XCTAssertEqual(done.first?.outcome, .kept("kein Papierkorb"))
        XCTAssertTrue(try XCTUnwrap(done.first?.line).hasSuffix(" bleibt liegen: kein Papierkorb."))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))

        // Windows deleted it for good (too large, its question answered with „Ja“): never reported as in the trash
        done = archiver(trash: { _ in .deletedForGood(Trash.deletedForGoodByWindows) }).cleanUpLeftoverFolders()
        XCTAssertEqual(done.first?.outcome, .deletedForGood(Trash.deletedForGoodByWindows))
        XCTAssertFalse(try XCTUnwrap(done.first).wasTrashed)
        let gone = try XCTUnwrap(done.first?.line)
        XCTAssertTrue(gone.contains(" ist weg, aber nicht im Papierkorb: Windows hat den Ordner endgültig gelöscht"), gone)
        XCTAssertFalse(gone.contains("liegt jetzt im Papierkorb"), gone)
        XCTAssertNil(done.first?.hint, "nothing left to do")

        // once everything is on GitHub it goes
        XCTAssertTrue(try XCTUnwrap(archiver().cleanUpLeftoverFolders().first).wasTrashed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }

    func testLeftoverFoldersNeedAnExistingGitFolder() throws {
        try pool.saveArchiveRecord(ArchiveRecord(name: "Fehlt", remote: "", slug: "acme/fehlt", previousVisibility: "PRIVATE", machine: "anderer"))
        // a plain folder without git is not one of Relaybox's clones
        try FileManager.default.createDirectory(at: devDir.appendingPathComponent("Kein-Git"), withIntermediateDirectories: true)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Kein-Git", remote: "", slug: "acme/kein-git", previousVisibility: "PRIVATE", machine: "anderer"))
        XCTAssertTrue(archiver().leftoverFolders().isEmpty)
        XCTAssertTrue(gh.calls.isEmpty)
    }

    func testFolderLeftByFailedTrashOnThisMachineIsReportedToo() throws {
        try setUpDemoProject()
        try makeClone()
        let failing = archiver(trash: { _ in .left("kein Papierkorb") })
        _ = try failing.archive(try failing.prepareArchive("Demo"))
        let callsBefore = gh.calls.count
        let found = archiver().leftoverFolders()
        XCTAssertEqual(found.map(\.record.name), ["Demo"])
        XCTAssertEqual(found.first?.record.machine, "testrechner")
        XCTAssertEqual(found.first?.dirtyCount, 0)
        XCTAssertEqual(gh.calls.count, callsBefore, "listing leftovers asks GitHub nothing")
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
        gh.add("acme/weg", visibility: "PRIVATE")  // unarchived on github.com meanwhile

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
        XCTAssertEqual(listing.entries[1].warnings, ["auf GitHub nicht archiviert"])
        XCTAssertTrue(demo.warnings.isEmpty, "\(demo.warnings)")
        XCTAssertFalse(demo.canFinishArchiving)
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

    func testGitHubProblemsSayInAppWordsWhatHelps() throws {
        // what each kind of problem says in the terminal stays as it was
        func check(_ e: ArchiveError?, kind: ArchiveError.Kind, message: String, hint: String, file: StaticString = #filePath, line: UInt = #line) {
            guard let e else { return XCTFail("kein Problem", file: file, line: line) }
            XCTAssertEqual(e.kind, kind, file: file, line: line)
            XCTAssertTrue(e.message.contains(message), e.message, file: file, line: line)
            XCTAssertEqual(e.hint, hint, file: file, line: line)
            // the app's words: no commands, no English text of gh
            for text in [e.appText, e.appHint] {
                XCTAssertFalse(text.isEmpty, file: file, line: line)
                for command in ["gh auth", "brew", "rb ", "git ", "error connecting"] {
                    XCTAssertFalse(text.contains(command), "„\(command)“ in „\(text)“", file: file, line: line)
                }
            }
        }
        gh.installed = false
        check(gh.cli.readinessProblem(), kind: .ghMissing, message: "Das Programm gh (GitHub CLI) fehlt auf diesem Rechner.",
              hint: "gh installieren (z. B. brew install gh oder über die Paketverwaltung) und mit gh auth login anmelden.")
        gh.installed = true
        gh.loggedIn = false
        check(gh.cli.readinessProblem(), kind: .ghNotLoggedIn, message: "gh ist nicht bei GitHub angemeldet.",
              hint: "Im Terminal gh auth login ausführen, dann nochmal.")
        gh.loggedIn = true
        XCTAssertNil(gh.cli.readinessProblem())
        gh.listFails = true
        guard case .failure(let listError) = gh.cli.listArchived() else { return XCTFail("Liste trotz Netzfehler") }
        check(listError, kind: .githubUnreachable, message: "Die archivierten Repos ließen sich nicht von GitHub holen (error connecting",
              hint: "Netz und Anmeldung (gh auth status) prüfen.")
        XCTAssertEqual(listError.appText, "GitHub war nicht erreichbar – das Archiv zeigt nur, was im Pool vermerkt ist.")
        XCTAssertEqual(listError.appHint, "Internetverbindung prüfen, dann „Neu laden“.")

        // the archive's listing hands the kind on; the dialogs keep the app's sentence with „nichts geändert“
        try setUpDemoProject(visibility: "PRIVATE")
        XCTAssertEqual(archiver().listArchived().githubProblem?.kind, .githubUnreachable)
        gh.listFails = false
        gh.loggedIn = false
        XCTAssertEqual(archiver().listArchived().githubProblem?.kind, .ghNotLoggedIn)
        let unchanged = gh.cli.readinessProblem()?.nothingChanged
        XCTAssertEqual(unchanged?.kind, .ghNotLoggedIn)
        XCTAssertEqual(unchanged?.appText, "Die GitHub CLI (gh) ist auf diesem Mac nicht bei GitHub angemeldet – es wurde nichts geändert.")
        XCTAssertEqual(unchanged?.message, "gh ist nicht bei GitHub angemeldet – es wurde nichts geändert.")

        // a repository GitHub doesn't show: the app names no command either
        gh.loggedIn = true
        guard case .failure(let viewError) = gh.cli.repoState(GitHubSlug(owner: "acme", repo: "fehlt")!) else { return XCTFail() }
        XCTAssertEqual(viewError.appHint, "Adresse prüfen und ob dein GitHub-Konto Zugriff hat.")
        XCTAssertEqual(viewError.hint, "Adresse und Anmeldung (gh auth status) prüfen.")
    }

    // MARK: reactivate

    func testReactivateRestoresProjectCategoryAndBacklogAndStaysPrivate() throws {
        try setUpDemoProject(visibility: "PUBLIC")
        try makeClone()
        let arch = archiver()
        _ = try arch.archive(try arch.prepareArchive("Demo"))
        // the category is gone meanwhile: it comes back
        try pool.saveOrganization(Organization(categories: [ProjectCategory(name: "Privat", projects: ["Anderes"])]))
        let report = try arch.reactivate("acme/demo")
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(gh.changes, ["edit acme/demo", "archive acme/demo", "unarchive acme/demo"], "never public again")
        XCTAssertTrue(gh.calls.contains(["repo", "unarchive", "acme/demo", "--yes"]))
        XCTAssertEqual(gh.state("acme/demo"), GitHubCLI.RepoState(visibility: "PRIVATE", isArchived: false))
        XCTAssertTrue(report.lines.joined().contains("bleibt privat (vor dem Archivieren war es öffentlich)"))
        XCTAssertTrue(report.lines.joined().contains("2 offene Vorhaben sind wieder da"))

        XCTAssertEqual(pool.loadProjects().last, ProjectEntry(name: "Demo", remote: "https://github.com/acme/demo.git"))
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

    func testReactivateDoesNotCloneOutsideTheProjectsFolder() throws {
        let bare = githubRoot.appendingPathComponent("acme/demo.git")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: bare)
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        let outside = tmp.appendingPathComponent("anderswo/Demo")
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo",
                                                 relativePath: outside.path, previousVisibility: "PRIVATE", machine: "anderer"))
        let report = try archiver().reactivate("Demo")
        XCTAssertFalse(report.complete)
        XCTAssertEqual(report.appProblems.count, 1)
        XCTAssertTrue(report.appProblems[0].hasPrefix("Der Pool nennt einen Ordner außerhalb des Projekte-Ordners ("), report.appProblems[0])
        XCTAssertTrue(report.appProblems[0].hasSuffix("bitte den Ordner selbst dorthin holen oder das Projekt neu hinzufügen."), report.appProblems[0])
        XCTAssertFalse(report.appProblems[0].contains("rb "), "no terminal commands in the app's text")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("anderswo").path), "nothing cloned there")
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Demo"], "the project itself is back")
    }

    func testReactivateTakesTheRecordedAddressOnlyWhenItIsTheCheckedRepository() throws {
        // the folder already lies here as a clone of acme/demo: nothing is cloned, only the entry counts
        try makeClone("Demo", slug: "acme/demo")
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/Evil/Other.git", slug: "Acme/Demo",
                                                 previousVisibility: "PRIVATE", machine: "anderer"))
        let report = try archiver().reactivate("Demo")
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(pool.loadProjects(), [ProjectEntry(name: "Demo", remote: "https://github.com/Acme/Demo.git")])
        XCTAssertTrue(report.lines.contains("Die Adresse im Archiv-Eintrag passte nicht zu Acme/Demo – Relaybox nimmt https://github.com/Acme/Demo.git."),
                      report.lines.joined(separator: "\n"))

        // the same repository over SSH (other spelling) stays as it was recorded
        try pool.removeProject(named: "Demo")
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "git@github.com:acme/demo.git", slug: "Acme/Demo",
                                                 previousVisibility: "PRIVATE", machine: "anderer"))
        let again = try archiver().reactivate("Demo")
        XCTAssertTrue(again.complete, again.problems.joined(separator: "\n"))
        XCTAssertEqual(pool.loadProjects(), [ProjectEntry(name: "Demo", remote: "git@github.com:acme/demo.git")])
        XCTAssertFalse(again.lines.joined().contains("passte nicht"))
    }

    func testReactivateRepoArchivedOutsideRelaybox() throws {
        gh.add("acme/alt", visibility: "PUBLIC", archived: true)
        gh.add("other/alt2", visibility: "PRIVATE", archived: true)
        // a folder of that name that belongs to something else is not taken over
        let stranger = devDir.appendingPathComponent("alt")
        try FileManager.default.createDirectory(at: stranger, withIntermediateDirectories: true)
        let arch = archiver()
        XCTAssertThrowsError(try arch.reactivate("alt")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("nicht zu acme/alt gehört") == true, "\(err)")
        }
        XCTAssertTrue(gh.changes.isEmpty)
        XCTAssertTrue(pool.loadProjects().isEmpty)
        // already lying here as a clone of acme/alt: no clone needed
        try FileManager.default.removeItem(at: stranger)
        try makeClone("alt", slug: "acme/alt")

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

    func testReactivateFindsProjectByRepositoryNotOnlyByName() throws {
        // project „Kundenportal“ (acme/portal) was archived on github.com directly: no record
        try makeClone("Kundenportal", slug: "acme/portal")
        // GitHub names are case-insensitive: the project may spell the address differently
        try pool.addProject(ProjectEntry(name: "Kundenportal", remote: "https://github.com/Acme/portal.git"))
        try pool.createItem(project: "Kundenportal", title: "Rechnung")
        gh.add("acme/portal", visibility: "PRIVATE", archived: true)
        let report = try archiver().reactivate("acme/portal")
        XCTAssertTrue(report.complete, report.problems.joined())
        XCTAssertEqual(report.name, "Kundenportal")
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Kundenportal"], "no second project „portal“")
        XCTAssertFalse(FileManager.default.fileExists(atPath: devDir.appendingPathComponent("portal").path), "no second copy")
        XCTAssertTrue(report.lines.joined().contains("1 offenes Vorhaben ist wieder da"))
        XCTAssertTrue(report.lines.joined().contains("liegt schon auf diesem Rechner"), report.lines.joined())
        XCTAssertEqual(gh.changes, ["unarchive acme/portal"])
    }

    // MARK: review findings

    func testSafetyChecksSeeFurtherWorkingCopies() throws {
        let dir = try makeClone()
        let slug = GitHubSlug.parse(input: "acme/demo")
        func check() -> ArchiveError? { ProjectArchive.localSafetyProblem(folder: dir.path, name: "Demo", slug: slug, fetch: false) }

        // nested and ignored (like .claude/worktrees/…): changes there are invisible to `git status` in the folder
        try ".wt/\n".write(to: dir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try git(["add", "-A"], in: dir)
        try git(["commit", "-qm", "ignore"], in: dir)
        try git(["push", "-q"], in: dir)
        try git(["worktree", "add", "-q", "--detach", ".wt/inner"], in: dir)
        XCTAssertNil(check(), "a clean nested working copy goes to the trash with the folder")
        try "x".write(to: dir.appendingPathComponent(".wt/inner/neu.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(GitSync.gitDirtyCount(in: dir.path), 0)
        XCTAssertTrue(check()?.message.contains("weiteren Arbeitskopie") == true, check()?.message ?? "")
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".wt/inner/neu.txt"))
        // a commit there without a branch
        try commit("lose", in: dir.appendingPathComponent(".wt/inner"))
        XCTAssertTrue(check()?.message.contains("ohne Zweig") == true, check()?.message ?? "")
        try git(["worktree", "remove", "--force", ".wt/inner"], in: dir)
        XCTAssertNil(check())

        // next to the folder: it would break once the repository is in the trash, even when clean
        let sibling = devDir.appendingPathComponent("linked")
        try git(["worktree", "add", "-q", "-b", "nebenan", sibling.path], in: dir)
        try git(["push", "-q", "-u", "origin", "nebenan"], in: dir)
        XCTAssertTrue(check()?.message.contains("außerhalb des Ordners") == true, check()?.message ?? "")
        XCTAssertTrue(check()?.hint.contains("git worktree remove") == true)
        XCTAssertFalse(check()?.appHint.contains("git ") == true)
        try "y".write(to: sibling.appendingPathComponent("neu.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(check()?.message.contains("1 ungesicherte Änderung") == true, check()?.message ?? "")
        try git(["worktree", "remove", "--force", sibling.path], in: dir)
        XCTAssertNil(check())
    }

    func testSafetyChecksRequireOriginToBeTheGitHubRepository() throws {
        let dir = try makeClone()
        let slug = GitHubSlug.parse(input: "acme/demo")
        func check() -> ArchiveError? { ProjectArchive.localSafetyProblem(folder: dir.path, name: "Demo", slug: slug, fetch: false) }
        XCTAssertNil(check())
        // a NAS mirror or local path as origin: its commits are not on GitHub
        try git(["remote", "set-url", "origin", githubRoot.appendingPathComponent("acme/demo.git").path], in: dir)
        XCTAssertTrue(check()?.message.contains("nicht mit acme/demo auf GitHub") == true, check()?.message ?? "")
        // an SSH alias counts when it leads to github.com
        XCTAssertEqual(GitHubSlug.parse(remote: "github-work:acme/demo.git") { $0 == "github-work" ? "github.com" : nil }?.full, "acme/demo")
        XCTAssertNil(GitHubSlug.parse(remote: "nas:acme/demo.git") { _ in "nas.local" })
        XCTAssertNil(GitHubSlug.parse(remote: "https://github-work/acme/demo.git") { _ in "github.com" }, "only SSH remotes are aliases")
        // no origin at all
        try git(["remote", "remove", "origin"], in: dir)
        XCTAssertTrue(check()?.message.contains("mit keinem Repo verbunden") == true, check()?.message ?? "")
    }

    func testSafetyCheckRefusesWhenGitFails() throws {
        let dir = try makeClone()
        try Data("kaputt".utf8).write(to: dir.appendingPathComponent(".git/index"))
        let problem = ProjectArchive.localSafetyProblem(folder: dir.path, name: "Demo", slug: GitHubSlug.parse(input: "acme/demo"), fetch: false)
        XCTAssertTrue(problem?.message.contains("nicht prüfen") == true, problem?.message ?? "nil")
        XCTAssertTrue(problem?.message.contains("nichts geändert") == true)
    }

    func testArchivedRepoHintsDoNotSayPush() throws {
        try setUpDemoProject()
        try pool.removeProject(named: "Demo")
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo", previousVisibility: "PUBLIC", machine: "anderer"))
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        let dir = try makeClone()
        try "x".write(to: dir.appendingPathComponent("offen.txt"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try archiver().prepareArchive("Demo")) { err in
            let e = err as? ArchiveError
            XCTAssertTrue(e?.hint.contains("rb reaktivieren Demo") == true, e?.hint ?? "")
            XCTAssertFalse(e?.hint.contains("rb park") == true)
            XCTAssertTrue(e?.appHint.contains("Wieder aktivieren") == true)
        }
    }

    func testArchiveRefusesToOverwriteRecordOfAnotherRepository() throws {
        try setUpDemoProject(visibility: "PRIVATE")
        let old = ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo-alt.git", slug: "acme/demo-alt", category: "Früher", previousVisibility: "PUBLIC", machine: "m")
        try pool.saveArchiveRecord(old)
        XCTAssertThrowsError(try archiver().prepareArchive("Demo")) { err in
            XCTAssertTrue((err as? ArchiveError)?.message.contains("schon ein anderes Projekt „Demo“ (acme/demo-alt)") == true, "\(err)")
        }
        XCTAssertEqual(pool.loadArchiveRecord(named: "Demo")?.slug, "acme/demo-alt")
        XCTAssertEqual(pool.loadArchiveRecord(named: "Demo")?.category, "Früher")
        XCTAssertTrue(gh.changes.isEmpty)
    }

    func testAlreadyArchivedPublicRepoIsDescribedHonestly() throws {
        try setUpDemoProject()
        gh.add("acme/demo", visibility: "PUBLIC", archived: true)
        let arch = archiver()
        let plan = try arch.prepareArchive("Demo")
        XCTAssertTrue(plan.staysPublic)
        XCTAssertTrue(plan.githubText.contains("öffentlich – das bleibt so"), plan.githubText)
        XCTAssertTrue(plan.comebackText.contains("bleibt dann öffentlich"), plan.comebackText)
        XCTAssertFalse(plan.summary.joined().contains("privat"), plan.summary.joined())
        let report = try arch.archive(plan)
        XCTAssertTrue(report.complete)
        XCTAssertTrue(gh.changes.isEmpty, "nothing to switch: an archived repository can't change its visibility")
        let entry = try XCTUnwrap(arch.listArchived().entries.first { $0.slug.full == "acme/demo" })
        XCTAssertFalse(entry.wasPublic, "not „war öffentlich“ next to „öffentlich“")
        // the ordinary case says private
        try setUpDemoProject()
        gh.add("acme/demo", visibility: "PUBLIC")
        try pool.removeArchiveRecord(named: "Demo")
        let normal = try arch.prepareArchive("Demo")
        XCTAssertTrue(normal.comebackText.contains("bleibt dann privat"), normal.comebackText)
    }

    func testListShowsOrganizationReposAndUnfinishedArchiving() throws {
        gh.orgs = ["firma"]
        gh.add("acme/eigen", visibility: "PRIVATE", archived: true)
        gh.add("firma/projekt", visibility: "PRIVATE", archived: true)
        gh.add("firma/fremd", visibility: "PRIVATE", archived: true)
        gh.add("partner/geteilt", visibility: "PRIVATE", archived: true)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Projekt", remote: "https://github.com/firma/projekt.git", slug: "firma/projekt", previousVisibility: "PRIVATE", machine: "m"))
        try pool.saveArchiveRecord(ArchiveRecord(name: "Geteilt", remote: "", slug: "partner/geteilt", previousVisibility: "PRIVATE", machine: "m"))
        // archiving stopped half-way: GitHub made it private, archiving failed – still in the project list
        try pool.addProject(ProjectEntry(name: "Halb", remote: "https://github.com/acme/halb.git"))
        gh.add("acme/halb", visibility: "PRIVATE")
        try pool.saveArchiveRecord(ArchiveRecord(name: "Halb", remote: "https://github.com/acme/halb.git", slug: "acme/halb", previousVisibility: "PUBLIC", machine: "m"))
        // archived elsewhere, the folder still lies here
        try pool.saveArchiveRecord(ArchiveRecord(name: "Liegt", remote: "https://github.com/acme/liegt.git", slug: "acme/liegt", previousVisibility: "PRIVATE", machine: "anderer"))
        gh.add("acme/liegt", visibility: "PRIVATE", archived: true)
        try FileManager.default.createDirectory(at: devDir.appendingPathComponent("Liegt"), withIntermediateDirectories: true)

        let listing = archiver().listArchived()
        XCTAssertNil(listing.githubProblem)
        let bySlug = Dictionary(uniqueKeysWithValues: listing.entries.map { ($0.slug.full, $0) })
        XCTAssertEqual(Set(bySlug.keys), ["acme/eigen", "firma/projekt", "firma/fremd", "partner/geteilt", "acme/halb", "acme/liegt"])
        XCTAssertEqual(bySlug["firma/projekt"]?.isArchivedOnGitHub, true, "organization repositories are listed too")
        XCTAssertNotNil(bySlug["firma/fremd"]?.repo, "also those archived outside Relaybox")
        XCTAssertEqual(bySlug["partner/geteilt"]?.isArchivedOnGitHub, true, "another owner's repository: asked directly")
        XCTAssertEqual(bySlug["acme/halb"]?.stillInProjectList, true)
        XCTAssertEqual(bySlug["acme/halb"]?.warnings, ["Archivieren nicht abgeschlossen"])
        XCTAssertEqual(bySlug["acme/halb"]?.canFinishArchiving, true)
        XCTAssertNotNil(bySlug["acme/liegt"]?.leftoverFolder)
        XCTAssertEqual(bySlug["acme/liegt"]?.warnings, ["Ordner liegt noch auf diesem Rechner"])
        XCTAssertEqual(bySlug["acme/liegt"]?.canFinishArchiving, true)

        // an old gh without `gh org list`: records are still asked one by one, nothing claimed wrongly
        gh.orgListWorks = false
        let old = archiver().listArchived()
        XCTAssertEqual(old.entries.first { $0.slug.full == "firma/projekt" }?.isArchivedOnGitHub, true)

        // a bare name finds organization repositories when reactivating
        gh.orgListWorks = true
        let report = try archiver().reactivate("fremd")
        XCTAssertEqual(report.slug.full, "firma/fremd")
    }

    // MARK: freedesktop trash (Linux; testable everywhere)

    // Windows: der freedesktop.org-Papierkorb ist der von Linux; unter Windows legt Relaybox (noch) nichts in den Papierkorb – ausgenommen.
    #if !os(Windows)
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
    #endif

    /// Simulated drives: everything under `drive` is device 2, the rest device 1.
    private func otherDrive(_ drive: URL, mountedFolder: URL? = nil) -> Trash.DeviceLookup {
        let prefix = drive.standardizedFileURL.path
        let own = mountedFolder?.standardizedFileURL.path
        return { path in
            if let own, path == own || path.hasPrefix(own + "/") { return 3 }
            return path == prefix || path.hasPrefix(prefix + "/") ? 2 : 1
        }
    }

    // Windows: freedesktop.org-Papierkorb (Linux), Rechte 0700 – ausgenommen.
    #if !os(Windows)
    func testFreedesktopTrashOnOtherDriveUsesTrashOfThatDrive() throws {
        let fm = FileManager.default
        let home = tmp.appendingPathComponent("share/Trash")
        let drive = tmp.appendingPathComponent("laufwerk")
        let folder = drive.appendingPathComponent("arbeit/Mein Projekt")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try "x".write(to: folder.appendingPathComponent("datei"), atomically: true, encoding: .utf8)
        let device = otherDrive(drive)
        XCTAssertEqual(Trash.mountPoint(of: folder, device: device).path, drive.standardizedFileURL.path)

        let outcome = Trash.moveToFreedesktopTrash(folder, trashHome: home, device: device, uid: 1234)
        let topdir = drive.appendingPathComponent(".Trash-1234")
        XCTAssertEqual(outcome, .trashed(topdir.appendingPathComponent("files/Mein Projekt").path))
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        XCTAssertTrue(fm.fileExists(atPath: topdir.appendingPathComponent("files/Mein Projekt/datei").path))
        XCTAssertFalse(fm.fileExists(atPath: home.path), "the home trash is not used for another drive")
        let info = try String(contentsOf: topdir.appendingPathComponent("info/Mein Projekt.trashinfo"), encoding: .utf8)
        XCTAssertTrue(info.hasPrefix("[Trash Info]\nPath=arbeit/Mein%20Projekt\nDeletionDate="), info)
        let mode = try XCTUnwrap(fm.attributesOfItem(atPath: topdir.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777, 0o700)
    }
    #endif

    // Windows: freedesktop.org-Papierkorb (Linux), symbolischer Link – ausgenommen.
    #if !os(Windows)
    func testFreedesktopTrashOnOtherDriveWithoutTrashLeavesFolderForGood() throws {
        let fm = FileManager.default
        let home = tmp.appendingPathComponent("share/Trash")
        let drive = tmp.appendingPathComponent("laufwerk")
        let folder = drive.appendingPathComponent("Mein Projekt")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // `.Trash-<uid>` can't be made: a file is in the way (works for root too, unlike missing rights)
        try "".write(to: drive.appendingPathComponent(".Trash-1234"), atomically: true, encoding: .utf8)
        let expected = Trash.Outcome.leftForGood("auf dem Laufwerk \(drive.standardizedFileURL.path) lässt sich kein Papierkorb anlegen")
        XCTAssertEqual(Trash.moveToFreedesktopTrash(folder, trashHome: home, device: otherDrive(drive), uid: 1234), expected)
        XCTAssertTrue(fm.fileExists(atPath: folder.path), "never deleted, never copied")

        // a link in place of `.Trash-<uid>` is not followed
        try fm.removeItem(at: drive.appendingPathComponent(".Trash-1234"))
        let elsewhere = tmp.appendingPathComponent("woanders")
        try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: drive.appendingPathComponent(".Trash-1234"), withDestinationURL: elsewhere)
        XCTAssertEqual(Trash.moveToFreedesktopTrash(folder, trashHome: home, device: otherDrive(drive), uid: 1234), expected)
        XCTAssertTrue(fm.fileExists(atPath: folder.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: elsewhere.path), [])
    }
    #endif

    // Windows: freedesktop.org-Papierkorb (Linux) – ausgenommen.
    #if !os(Windows)
    func testFreedesktopTrashLeavesMountedFolderForGood() throws {
        let fm = FileManager.default
        let home = tmp.appendingPathComponent("share/Trash")
        let drive = tmp.appendingPathComponent("laufwerk")
        let folder = drive.appendingPathComponent("Mein Projekt")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // the project folder is itself a drive of its own
        let device = otherDrive(drive, mountedFolder: folder)
        XCTAssertEqual(Trash.mountPoint(of: folder, device: device).path, folder.standardizedFileURL.path)
        XCTAssertEqual(Trash.moveToFreedesktopTrash(folder, trashHome: home, device: device, uid: 1234),
                       .leftForGood("auf dem Laufwerk \(folder.standardizedFileURL.path) lässt sich kein Papierkorb anlegen"))
        XCTAssertTrue(fm.fileExists(atPath: folder.path))
        XCTAssertFalse(fm.fileExists(atPath: folder.appendingPathComponent(".Trash-1234").path))
    }
    #endif

    // MARK: shared backlog (RF-27)

    /// A trash that never clashes: every folder gets a place of its own (the project folder and the copy of its
    /// backlog are both called `Demo`).
    private func uniqueTrash() -> ProjectArchive.Trasher {
        let trashDir = self.trashDir!
        return { url in
            let dest = trashDir.appendingPathComponent(UUID().uuidString).appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: url, to: dest)
                return .trashed(dest.path)
            } catch {
                return .left(error.localizedDescription)
            }
        }
    }

    /// Everything that landed in the trash, as `<name>/<file>` below the unique folders.
    private func trashed(_ name: String) -> [URL] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent(name) }.filter { fm.fileExists(atPath: $0.path) }
    }

    /// Demo (see `setUpDemoProject`) cloned here and its backlog moved into the repository (`relaybox/backlog` in the
    /// same bare repository standing in for github.com).
    @discardableResult
    private func setUpSharedDemoProject(visibility: String = "PRIVATE") throws -> URL {
        try setUpDemoProject(visibility: visibility)
        let dir = try makeClone()
        let p = pool
        let plan = try SharedBacklog.adoptPlan(project: "Demo", pool: p, projectFolder: dir).get()
        let done = SharedBacklog.adopt(plan: plan, pool: p, projectFolder: dir)
        XCTAssertTrue(done.ok, done.message)
        noteGitHubOrigin()
        XCTAssertEqual(try pool.backlogSetting(of: "Demo").isShared, true)
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3, "read from the copy now")
        return dir
    }

    private var copyDir: URL { SharedBacklog.copyDir(project: "Demo", stateDir: stateDir) }

    /// The copy notes the address git gives for the project folder's `origin` – in these tests the bare repository the
    /// `insteadOf` in the environment leads to, while the pool says `https://github.com/acme/demo.git`. On a real
    /// machine both come from the same `git remote get-url`; here the note is set to the pool's address by hand.
    private func noteGitHubOrigin(stateDir: URL? = nil) {
        try? (SharedBacklog.normalizedRemote("https://github.com/acme/demo.git") + "\n")
            .write(to: SharedBacklog.originFile(project: "Demo", stateDir: stateDir ?? self.stateDir), atomically: true, encoding: .utf8)
    }

    func testWaitingChangesOfASharedBacklogBlockArchiving() throws {
        try setUpSharedDemoProject()
        try pool.createItem(project: "Demo", title: "Neu, noch nicht übertragen")
        let arch = archiver(trash: uniqueTrash())
        XCTAssertThrowsError(try arch.prepareArchive("Demo")) { error in
            let e = error as? ArchiveError
            XCTAssertEqual(e?.message, "Am gemeinsamen Backlog von „Demo“ wartet noch 1 Änderung auf die Übertragung – erst „Stand holen“, dann nochmal.")
            XCTAssertEqual(e?.hint, "Stand holen: rb sync Demo")
            XCTAssertEqual(e?.appHint, "", "no terminal commands in the app")
        }
        XCTAssertTrue(gh.changes.isEmpty)
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Demo", "Anderes"], "nothing changed")
        XCTAssertNil(pool.loadArchiveRecord(named: "Demo"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyDir.path))

        // a plan made before the change: archiving itself checks again
        XCTAssertTrue(SharedBacklog.sync(project: "Demo", in: copyDir, pool: pool).ok)
        let plan = try arch.prepareArchive("Demo")
        try pool.createItem(project: "Demo", title: "Noch eins")
        try pool.createItem(project: "Demo", title: "Und noch eins")
        XCTAssertThrowsError(try arch.archive(plan)) { error in
            XCTAssertTrue((error as? ArchiveError)?.message.contains("warten noch 2 Änderungen auf die Übertragung") == true, "\(error)")
        }
        XCTAssertTrue(gh.changes.isEmpty)
        XCTAssertNil(pool.loadArchiveRecord(named: "Demo"))
    }

    func testArchivingASharedBacklogKeepsItInTheRepositoryAndTrashesTheCopy() throws {
        let dir = try setUpSharedDemoProject()
        let arch = archiver(trash: uniqueTrash())
        let plan = try arch.prepareArchive("Demo")
        XCTAssertTrue(plan.isSharedBacklog)
        XCTAssertEqual(plan.backlog?.branch, BacklogSetting.defaultBranch)
        XCTAssertEqual(plan.backlogCopy, copyDir.path)
        XCTAssertEqual(plan.openItems, 2, "counted in the copy")
        XCTAssertTrue(plan.summary.contains("Relaybox: „Demo“ verschwindet aus der Projektliste (Kategorie Arbeit) – seine 2 offenen Vorhaben bleiben im Repo (nur noch lesbar)."),
                      plan.summary.joined(separator: "\n"))
        XCTAssertFalse(plan.summary.joined().contains("im Pool"), plan.summary.joined(separator: "\n"))
        XCTAssertTrue(plan.summary.contains { $0.hasPrefix("Backlog: Die Kopie des gemeinsamen Backlogs kommt auf diesem Rechner in den Papierkorb") })

        let report = try arch.archive(plan)
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertTrue(report.lines.contains("„Demo“ ist aus Relaybox genommen – 2 offene Vorhaben bleiben im Repo (nur noch lesbar)."),
                      report.lines.joined(separator: "\n"))
        XCTAssertTrue(report.lines.contains("Die Kopie des gemeinsamen Backlogs liegt im Papierkorb."), report.lines.joined(separator: "\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyDir.path), "the copy left this machine")
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(project: "Demo", stateDir: stateDir).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.lockFile(project: "Demo", stateDir: stateDir).path))
        XCTAssertEqual(trashed("Demo").count, 2, "folder and copy – both only in the trash")
        XCTAssertTrue(trashed("Demo").contains { FileManager.default.fileExists(atPath: $0.appendingPathComponent(SharedBacklog.markerFileName).path) })

        // the record knows it was shared, in the pool's own words
        let rec = try XCTUnwrap(pool.loadArchiveRecord(named: "Demo"))
        XCTAssertEqual(rec.backlog, BacklogSetting(isShared: true))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: poolDir.appendingPathComponent("archive/Demo.json"))) as? [String: Any])
        XCTAssertEqual(raw["backlog"] as? [String: String], ["art": "gemeinsam", "zweig": "relaybox/backlog"])
        // the branch is still on the server
        XCTAssertFalse(try git(["ls-tree", "-r", "--name-only", BacklogSetting.defaultBranch],
                               in: githubRoot.appendingPathComponent("acme/demo.git")).isEmpty)

        // in the list: no count of items in the pool
        let entry = try XCTUnwrap(arch.listArchived().entries.first { $0.name == "Demo" })
        XCTAssertTrue(entry.isSharedBacklog)
    }

    func testReactivatingASharedBacklogSetsItAgainAndFetchesTheCopy() throws {
        try setUpSharedDemoProject()
        let arch = archiver(trash: uniqueTrash())
        _ = try arch.archive(try arch.prepareArchive("Demo"))
        // the setting may have gone meanwhile (an older version, a hand edit): the record brings it back
        try pool.setBacklogSetting(.private, for: "Demo")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copyDir.path))

        let report = try archiver(trash: uniqueTrash()).reactivate("Demo")
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(try pool.backlogSetting(of: "Demo"), BacklogSetting(isShared: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyDir.appendingPathComponent(".git").path), "fetched again")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: copyDir.appendingPathComponent("tasks").path).count, 3)
        XCTAssertTrue(report.lines.contains { $0.hasPrefix("Das gemeinsame Backlog ist wieder verbunden") }, report.lines.joined(separator: "\n"))
        noteGitHubOrigin()
        XCTAssertEqual(pool.loadItems(project: "Demo").count, 3)
        XCTAssertNil(pool.loadArchiveRecord(named: "Demo"))
    }

    func testReactivatingASharedBacklogWithoutTheServerKeepsTheSettingAndSaysSo() throws {
        try setUpSharedDemoProject()
        let arch = archiver(trash: uniqueTrash())
        _ = try arch.archive(try arch.prepareArchive("Demo"))
        // GitHub (the CLI) answers, git doesn't reach the repository
        try FileManager.default.moveItem(at: githubRoot.appendingPathComponent("acme/demo.git"),
                                         to: githubRoot.appendingPathComponent("acme/weg.git"))
        let report = try archiver(trash: uniqueTrash()).reactivate("Demo")
        XCTAssertFalse(report.complete)
        XCTAssertEqual(try pool.backlogSetting(of: "Demo"), BacklogSetting(isShared: true), "the setting stays")
        XCTAssertTrue(report.problems.contains("Das gemeinsame Backlog von „Demo“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ (rb sync Demo)."),
                      report.problems.joined(separator: "\n"))
        XCTAssertTrue(report.appProblems.contains("Das gemeinsame Backlog von „Demo“ ist auf diesem Mac noch nicht geholt – erst „Stand holen“."),
                      report.appProblems.joined(separator: "\n"))
        XCTAssertEqual(pool.loadProjects().map(\.name), ["Anderes", "Demo"], "the project itself is back")
    }

    func testAnOldRecordWithoutBacklogReactivatesPrivatelyAsBefore() throws {
        try makeClone()
        gh.add("acme/demo", visibility: "PRIVATE", archived: true)
        let json = """
        {"archivedAt": "2026-03-04T12:00:00Z", "machine": "anderer", "name": "Demo", "previousVisibility": "PRIVATE",
         "remote": "https://github.com/acme/demo.git", "slug": "acme/demo"}
        """
        try FileManager.default.createDirectory(at: poolDir.appendingPathComponent("archive"), withIntermediateDirectories: true)
        try json.write(to: poolDir.appendingPathComponent("archive/Demo.json"), atomically: true, encoding: .utf8)
        XCTAssertNil(try XCTUnwrap(pool.loadArchiveRecord(named: "Demo")).backlog)
        let report = try archiver().reactivate("Demo")
        XCTAssertTrue(report.complete, report.problems.joined(separator: "\n"))
        XCTAssertEqual(try pool.backlogSetting(of: "Demo"), .private)
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.backlogsDir(stateDir: stateDir).path), "nothing fetched")
        XCTAssertFalse(report.lines.joined().contains("gemeinsame"))
    }

    func testABrokenBacklogEntryInARecordDoesNotLoseTheRecord() throws {
        let json = """
        {"archivedAt": "2026-03-04T12:00:00Z", "machine": "anderer", "name": "Demo", "previousVisibility": "PRIVATE",
         "remote": "https://github.com/acme/demo.git", "slug": "acme/demo", "backlog": {"art": "irgendwie", "zweig": 3}}
        """
        try FileManager.default.createDirectory(at: poolDir.appendingPathComponent("archive"), withIntermediateDirectories: true)
        try json.write(to: poolDir.appendingPathComponent("archive/Demo.json"), atomically: true, encoding: .utf8)
        let rec = try XCTUnwrap(pool.loadArchiveRecord(named: "Demo"))
        XCTAssertNil(rec.backlog)
        // a private project's record carries no backlog key at all
        try pool.saveArchiveRecord(ArchiveRecord(name: "Privat", remote: "-", slug: "acme/privat", previousVisibility: "PRIVATE", machine: "m"))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: poolDir.appendingPathComponent("archive/Privat.json"))) as? [String: Any])
        XCTAssertNil(raw["backlog"])
    }

    func testStandHolenOnASecondMachineTrashesItsCopyUnlessSomethingWaits() throws {
        try setUpSharedDemoProject()
        // the second machine: the same pool, a state folder and a projects folder of its own (no clone of Demo there)
        let benState = tmp.appendingPathComponent("state-ben")
        let benDev = tmp.appendingPathComponent("Developer-ben")
        try FileManager.default.createDirectory(at: benDev, withIntermediateDirectories: true)
        let benCopy = SharedBacklog.copyDir(project: "Demo", stateDir: benState)
        XCTAssertTrue(SharedBacklog.connect(remote: "https://github.com/acme/demo.git", into: benCopy, project: "Demo").ok)
        let benPool = { TaskPool(poolPath: self.poolDir.path, machineName: "ben-rechner", stateDir: benState) }
        func ben() -> ProjectArchive {
            ProjectArchive(pool: benPool(), projectsDir: benDev.path, machine: "ben-rechner", gh: gh.cli, trash: uniqueTrash())
        }
        XCTAssertEqual(benPool().loadItems(project: "Demo").count, 3)
        XCTAssertTrue(ben().cleanUpLeftoverFolders().isEmpty, "still in the list: nothing to tidy")
        // something written there and not carried yet
        try benPool().createItem(project: "Demo", title: "Nur bei Ben")

        let arch = archiver(trash: uniqueTrash())
        XCTAssertTrue(try arch.archive(try arch.prepareArchive("Demo")).complete)

        let callsBefore = gh.calls.count
        var done = ben().cleanUpLeftoverFolders()
        XCTAssertEqual(gh.calls.count, callsBefore, "tidying up asks GitHub's CLI nothing")
        XCTAssertEqual(done.count, 1)
        let kept = try XCTUnwrap(done.first)
        XCTAssertEqual(kept.outcome, .waiting(1))
        XCTAssertEqual(kept.backlogCopy, benCopy.path)
        XCTAssertNil(kept.leftover)
        XCTAssertEqual(kept.line, "Am gemeinsamen Backlog von „Demo“ wartet auf diesem Rechner noch 1 Änderung – die Kopie bleibt liegen.")
        XCTAssertEqual(kept.hint, "Übertragen geht erst wieder, wenn das Projekt aktiv ist: rb reaktivieren Demo")
        XCTAssertTrue(FileManager.default.fileExists(atPath: benCopy.path), "nothing is lost")

        // carried away (here: thrown away by hand) – the next „Stand holen“ takes it to the trash with its files
        _ = SharedBacklog.git(["reset", "--quiet", "--hard", "origin/\(BacklogSetting.defaultBranch)"], in: benCopy)
        _ = SharedBacklog.git(["clean", "-fdq"], in: benCopy)
        done = ben().cleanUpLeftoverFolders()
        XCTAssertEqual(done.map(\.outcome).count, 1)
        XCTAssertTrue(try XCTUnwrap(done.first).wasTrashed)
        XCTAssertEqual(done.first?.line, "„Demo“ ist archiviert (auf testrechner) – die Kopie seines gemeinsamen Backlogs liegt jetzt im Papierkorb.")
        XCTAssertNil(done.first?.hint)
        XCTAssertFalse(FileManager.default.fileExists(atPath: benCopy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.originFile(project: "Demo", stateDir: benState).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SharedBacklog.lockFile(project: "Demo", stateDir: benState).path))
        XCTAssertTrue(ben().cleanUpLeftoverFolders().isEmpty, "nothing left to do")
    }

    func testACopyOfAnotherRepositoryWithTheSameNameIsLeftAlone() throws {
        let other = githubRoot.appendingPathComponent("acme/fremd.git")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try git(["init", "-q", "--bare", "-b", "main"], in: other)
        let otherCopy = SharedBacklog.copyDir(project: "Demo", stateDir: stateDir)
        XCTAssertTrue(SharedBacklog.create(remote: "https://github.com/acme/fremd.git", into: otherCopy, items: [], features: [],
                                           attachments: [], project: "Demo").ok)
        try pool.saveArchiveRecord(ArchiveRecord(name: "Demo", remote: "https://github.com/acme/demo.git", slug: "acme/demo",
                                                 previousVisibility: "PRIVATE", machine: "anderer", backlog: BacklogSetting(isShared: true)))
        XCTAssertTrue(archiver(trash: uniqueTrash()).cleanUpLeftoverFolders().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherCopy.path))
    }
}
