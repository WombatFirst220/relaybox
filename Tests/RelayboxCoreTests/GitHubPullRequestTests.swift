import Foundation
import XCTest
@testable import RelayboxCore

/// `GitHubCLI.createPullRequest` against `FakeGitHub` – never against GitHub.
final class GitHubPullRequestTests: XCTestCase {
    private let slug = GitHubSlug(owner: "anna", repo: "wetterstation")!
    private let body = "Zeigt die Temperatur.\n\n- [ ] Kriterium\n\nPrüfung: bestanden (Codex)."

    func testCreatesAndGivesTheAddress() throws {
        let gh = FakeGitHub()
        let result = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main",
                                              title: "V-12: Temperatur\nanzeigen", body: body)
        XCTAssertEqual(try result.get(), "https://github.com/anna/wetterstation/pull/1")
        XCTAssertEqual(gh.calls, [["pr", "create", "--repo=anna/wetterstation", "--head=relaybox/dienst/V-12",
                                   "--base=main", "--title=V-12: Temperatur anzeigen", "--body-file=-"]])
        XCTAssertEqual(gh.inputs, [body], "the body goes over standard input, never on the command line")
        XCTAssertFalse(gh.calls[0].contains { $0.contains("Kriterium") })
    }

    /// A second run for the same branch gives the address of the one that is there – from gh's answer, or (older gh,
    /// without it) through `gh pr view`.
    func testExistingPullRequestGivesItsAddress() throws {
        let gh = FakeGitHub()
        gh.addPull("anna/wetterstation", head: "relaybox/dienst/V-12", url: "https://github.com/anna/wetterstation/pull/7")
        let again = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "V-12", body: body)
        XCTAssertEqual(try again.get(), "https://github.com/anna/wetterstation/pull/7")
        XCTAssertEqual(gh.calls.count, 1)

        gh.existingWithoutURL = true
        let viewed = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "V-12", body: body)
        XCTAssertEqual(try viewed.get(), "https://github.com/anna/wetterstation/pull/7")
        XCTAssertEqual(gh.calls.last, ["pr", "view", "relaybox/dienst/V-12", "--repo=anna/wetterstation", "--json=url"])
    }

    /// Not logged in: the app's sentence has none of gh's words.
    func testNotLoggedInSaysSoInEverydayWords() {
        let gh = FakeGitHub()
        gh.loggedIn = false
        let result = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "V-12", body: body)
        guard case .failure(let problem) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(problem.kind, .notLoggedIn)
        XCTAssertEqual(problem.appMessage,
                       "Auf diesem Rechner ist niemand bei GitHub angemeldet – der Vorschlag zum Übernehmen ließ sich nicht anlegen.")
        assertEverydayWords(problem.appMessage)
        XCTAssertTrue(problem.message.contains("gh auth login"), "the terminal may name the command")
    }

    func testOtherFailuresAndMissingGh() {
        let gh = FakeGitHub()
        gh.createFails = "pull request create failed: GraphQL: No commits between main and relaybox/dienst/V-12"
        let refused = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "V-12", body: body)
        guard case .failure(let problem) = refused else { return XCTFail("\(refused)") }
        XCTAssertEqual(problem.kind, .rejected)
        XCTAssertEqual(problem.appMessage, "GitHub hat den Vorschlag zum Übernehmen nicht angelegt.")
        XCTAssertTrue(problem.message.contains("No commits between"), problem.message)
        assertEverydayWords(problem.appMessage)

        gh.installed = false
        let missing = gh.cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "V-12", body: body)
        guard case .failure(let none) = missing else { return XCTFail("\(missing)") }
        XCTAssertEqual(none.kind, .ghMissing)
        assertEverydayWords(none.appMessage)
        XCTAssertEqual(gh.calls.count, 1, "without gh nothing is called")
    }

    /// A branch that could be read as an option (or is empty) never reaches gh.
    func testUnusableBranchIsRefused() {
        let gh = FakeGitHub()
        for (head, base) in [("--force", "main"), ("relaybox/dienst/V-1", "-x"), ("", "main"), ("a b", "main")] {
            let r = gh.cli.createPullRequest(slug: slug, head: head, base: base, title: "t", body: "b")
            guard case .failure(let problem) = r else { return XCTFail("\(head) \(base)") }
            XCTAssertEqual(problem.kind, .rejected)
            assertEverydayWords(problem.appMessage)
        }
        XCTAssertTrue(gh.calls.isEmpty)
    }

    /// A runner without input can't hand gh the body: the call fails instead of opening one without it.
    func testRunnerWithoutInputDoesNotDropTheBody() {
        let recorded = Recorder()
        let cli = GitHubCLI { args in
            recorded.add(args)
            return GitSync.ShellResult(exitCode: 0, stdout: "https://github.com/anna/wetterstation/pull/1\n", stderr: "")
        }
        let r = cli.createPullRequest(slug: slug, head: "relaybox/dienst/V-12", base: "main", title: "t", body: body)
        guard case .failure = r else { return XCTFail("\(r)") }
        XCTAssertTrue(recorded.calls.isEmpty)
    }

    func testPullRequestAddressInText() {
        XCTAssertEqual(GitHubCLI.pullRequestURL(in: "Creating …\n\nhttps://github.com/o/r/pull/12\n"), "https://github.com/o/r/pull/12")
        XCTAssertEqual(GitHubCLI.pullRequestURL(in: "already exists:\nhttps://github.com/o/r/pull/3."), "https://github.com/o/r/pull/3")
        XCTAssertNil(GitHubCLI.pullRequestURL(in: "https://github.com/o/r/pulls"))
        XCTAssertNil(GitHubCLI.pullRequestURL(in: "http://github.com/o/r/pull/1"))
        XCTAssertNil(GitHubCLI.pullRequestURL(in: "keine Adresse"))
    }

    private func assertEverydayWords(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let lower = text.lowercased()
        for word in ["gh ", "(gh)", "gh auth", "cli", "pull request", "branch", "login", "graphql"] {
            XCTAssertFalse(lower.contains(word), "„\(text)“ contains „\(word)“", file: file, line: line)
        }
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [[String]] = []
        var calls: [[String]] { lock.lock(); defer { lock.unlock() }; return _calls }
        func add(_ args: [String]) { lock.lock(); _calls.append(args); lock.unlock() }
    }
}
