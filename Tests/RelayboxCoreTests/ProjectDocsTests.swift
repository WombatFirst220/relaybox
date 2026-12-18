import Foundation
import XCTest
@testable import RelayboxCore

/// Where the documentation of items and features lies and how the project's settings for it are kept (RF-88): paths
/// only Relaybox builds and that never lead out of the project, the folder in `doku.json` beside the project (for
/// everyone), when to write in `organize.json › dokuWann` (per person).
final class ProjectDocsTests: XCTestCase {
    private var tmp: URL!
    private var poolDir: URL!
    private var state: URL!
    private var projectDir: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-doku-\(UUID().uuidString)")
        poolDir = tmp.appendingPathComponent("pool")
        state = tmp.appendingPathComponent("state")
        projectDir = tmp.appendingPathComponent("projekte/wetterstation")
        try FileManager.default.createDirectory(at: poolDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        env.isolateState(at: tmp.appendingPathComponent("state-from-env"))
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private var pool: TaskPool { TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state) }
    private var settingsFile: URL { poolDir.appendingPathComponent("projects/wetterstation/doku.json") }
    private var organizeFile: URL { poolDir.appendingPathComponent("organize.json") }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func json(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    // MARK: Names

    func testSlug() {
        XCTAssertEqual(DocPaths.slug("Messwerte als Diagramm"), "messwerte-als-diagramm")
        XCTAssertEqual(DocPaths.slug("Größe ändern über Öl – ÄÖÜ"), "groesse-aendern-ueber-oel-aeoeue")
        XCTAssertEqual(DocPaths.slug("Café: Crème/Brûlée (v2.0)!"), "cafe-creme-brulee-v2-0")
        XCTAssertEqual(DocPaths.slug("🚀 Start 🚀 der Rakete"), "start-der-rakete")
        XCTAssertEqual(DocPaths.slug("!!! ??? ***"), "", "only special characters: empty")
        XCTAssertEqual(DocPaths.slug(""), "")
        XCTAssertEqual(DocPaths.slug("  -Ziel-  "), "ziel", "never a dash at either end")
        let long = DocPaths.slug(String(repeating: "Wort ", count: 40))
        XCTAssertLessThanOrEqual(long.count, 40)
        XCTAssertFalse(long.hasSuffix("-"))
        XCTAssertEqual(DocPaths.slug(String(repeating: "a", count: 200)).count, 40)
        // cut right behind a word: the dash at the end goes
        XCTAssertEqual(DocPaths.slug(String(repeating: "a", count: 39) + " bcd"), String(repeating: "a", count: 39))
    }

    func testFileNames() {
        XCTAssertEqual(DocPaths.fileName(tag: "V-12", title: "Messwerte als Diagramm"), "V-12-messwerte-als-diagramm.md")
        XCTAssertEqual(DocPaths.fileName(tag: "B-7", title: "Absturz beim Öffnen"), "B-7-absturz-beim-oeffnen.md")
        XCTAssertEqual(DocPaths.fileName(tag: "F-3", title: "Auswertung"), "F-3-auswertung.md")
        XCTAssertEqual(DocPaths.fileName(tag: "V-1", title: "???"), "V-1.md", "only the tag without a short title")
        XCTAssertEqual(DocPaths.fileName(tag: "../x", title: "a"), "x-a.md", "a tag is never a path")

        let item = WorkItem(number: 12, project: "wetterstation", title: "Messwerte als Diagramm")
        XCTAssertEqual(DocPaths.itemDoc(item, settings: DocSettings()), "docs/vorhaben/V-12-messwerte-als-diagramm.md")
        var bug = item
        bug.isBug = true
        bug.number = 7
        XCTAssertEqual(DocPaths.itemDoc(bug, settings: DocSettings(folder: "doku/intern")),
                       "doku/intern/vorhaben/B-7-messwerte-als-diagramm.md")
        let feature = Feature(number: 3, project: "wetterstation", title: "Auswertung")
        XCTAssertEqual(DocPaths.featureDoc(feature, settings: DocSettings()), "docs/features/F-3-auswertung.md")
    }

    // MARK: The folder

    func testFolderProblem() {
        let outside = "Der Doku-Ordner muss im Projekt liegen – bitte einen Ordnernamen ohne „..“ und ohne „/“ am Anfang angeben."
        for good in ["docs", "doku/intern", "Doku", "docs/", "handbuch.v2", "doku\\intern"] {
            XCTAssertNil(DocPaths.folderProblem(good), good)
        }
        for bad in ["../x", "/tmp", "~/x", "~", "C:\\x", "C:x", "c:/x", "\\\\server\\frei", "\\x", "a/../b", "..", ""] {
            XCTAssertEqual(DocPaths.folderProblem(bad), outside, bad)
        }
        XCTAssertEqual(DocPaths.folderProblem(".git"), "„.git“ geht nicht als Doku-Ordner.")
        XCTAssertEqual(DocPaths.folderProblem("docs/.GIT"), "„.GIT“ geht nicht als Doku-Ordner.")
        XCTAssertEqual(DocPaths.folderProblem(".relaybox"), "„.relaybox“ geht nicht als Doku-Ordner.")
        XCTAssertEqual(DocPaths.folderProblem("a//b"), "„a//b“ geht nicht als Doku-Ordner.", "an empty part")
        XCTAssertEqual(DocPaths.folderProblem("a/./b"), "„a/./b“ geht nicht als Doku-Ordner.")
        XCTAssertEqual(DocPaths.folderProblem("do\u{1B}ku"), "„do ku“ geht nicht als Doku-Ordner.",
                       "control characters never reach the terminal")
        XCTAssertNotNil(DocPaths.folderProblem("a:b"))
        XCTAssertEqual(DocPaths.normalizedFolder("doku/intern/"), "doku/intern")
        XCTAssertEqual(DocPaths.normalizedFolder("doku\\intern"), "doku/intern")
    }

    // MARK: First line and checksum

    func testHeaderLineRoundTrip() throws {
        let stand = Date(timeIntervalSince1970: 1_800_000_000)
        let text = DocPaths.compose(kind: .vorhaben, id: "A1B2-C3", stand: stand, body: "# V-12 · Titel\n\nText\n")
        let first = try XCTUnwrap(text.split(separator: "\n").first.map(String.init))
        XCTAssertTrue(first.hasPrefix("<!-- relaybox-doku: vorhaben=A1B2-C3 stand=2027-01-15T08:00:00Z pruefsumme="), first)
        XCTAssertTrue(first.hasSuffix(" -->"))
        let header = try XCTUnwrap(DocPaths.header(line: first))
        XCTAssertEqual(header.kind, .vorhaben)
        XCTAssertEqual(header.id, "A1B2-C3")
        XCTAssertEqual(header.stand, stand)
        XCTAssertEqual(header.checksum, DocPaths.checksum("# V-12 · Titel\n\nText\n"))
        XCTAssertEqual(header.checksum.count, 16)

        XCTAssertNil(DocPaths.header(line: "# Nur eine Überschrift"))
        XCTAssertNil(DocPaths.header(line: "<!-- relaybox-doku: vorhaben=x pruefsumme=zz -->"), "no checksum")
        XCTAssertNil(DocPaths.header(line: "<!-- relaybox-doku: vorhaben=x feature=y pruefsumme=0123456789abcdef -->"),
                     "two kinds")
        XCTAssertEqual(DocPaths.header(line: "<!-- relaybox-doku: feature=f1 pruefsumme=0123456789ABCDEF -->")?.kind, .feature)
    }

    func testChecksumIgnoresLineEnds() {
        XCTAssertEqual(DocPaths.checksum("a\r\nb\r\n"), DocPaths.checksum("a\nb\n"))
        XCTAssertNotEqual(DocPaths.checksum("a\nb\n"), DocPaths.checksum("a\nc\n"))
    }

    func testUntouchedBeforeAndAfterAChangeByHand() throws {
        let file = projectDir.appendingPathComponent("docs/vorhaben/V-1-x.md")
        let text = DocPaths.compose(kind: .vorhaben, id: "id-1", stand: Date(), body: "# V-1 · X\n\n## Ziel\nEtwas.\n")
        try write(text, to: file)
        XCTAssertTrue(DocPaths.isUntouched(file))
        // the same file in a Windows checkout (core.autocrlf)
        try write(text.replacingOccurrences(of: "\n", with: "\r\n"), to: file)
        XCTAssertTrue(DocPaths.isUntouched(file), "line ends don't matter")
        try write(text.replacingOccurrences(of: "Etwas.", with: "Etwas anderes."), to: file)
        XCTAssertFalse(DocPaths.isUntouched(file))
        try write("# ohne Kennzeichen\n", to: file)
        XCTAssertFalse(DocPaths.isUntouched(file))
        XCTAssertFalse(DocPaths.isUntouched(projectDir.appendingPathComponent("fehlt.md")))
    }

    // MARK: Finding on the disk

    func testExistingFindsARenamedFileByItsIDAndPassesOverLinks() throws {
        let dir = projectDir.appendingPathComponent("docs/vorhaben")
        try write(DocPaths.compose(kind: .vorhaben, id: "anderes", stand: Date(), body: "x\n"),
                  to: dir.appendingPathComponent("V-2-anderes.md"))
        try write(DocPaths.compose(kind: .vorhaben, id: "id-1", stand: Date(), body: "x\n"),
                  to: dir.appendingPathComponent("V-9-alter-titel.md"))
        try write("keine Doku\n", to: dir.appendingPathComponent("notiz.txt"))
        let found = DocPaths.existing(id: "id-1", kind: .vorhaben, projectDir: projectDir, settings: DocSettings())
        XCTAssertEqual(found?.lastPathComponent, "V-9-alter-titel.md", "found by the ID, not by the file name")
        XCTAssertNil(DocPaths.existing(id: "id-1", kind: .feature, projectDir: projectDir, settings: DocSettings()))
        XCTAssertNil(DocPaths.existing(id: "id-1", kind: .vorhaben, projectDir: projectDir,
                                       settings: DocSettings(folder: "doku")))

        // a link in the folder is never read – even when it points to a documentation file of this ID
        let outside = tmp.appendingPathComponent("aussen/V-3.md")
        try write(DocPaths.compose(kind: .vorhaben, id: "id-3", stand: Date(), body: "x\n"), to: outside)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("V-3-link.md"), withDestinationURL: outside)
        XCTAssertNil(DocPaths.existing(id: "id-3", kind: .vorhaben, projectDir: projectDir, settings: DocSettings()))
        XCTAssertNil(DocPaths.header(of: dir.appendingPathComponent("V-3-link.md")))
        XCTAssertFalse(DocPaths.isUntouched(dir.appendingPathComponent("V-3-link.md")))
    }

    func testExistingReadsOnlyTheStartOfEachFile() throws {
        let dir = projectDir.appendingPathComponent("docs/vorhaben")
        // a first line longer than 512 bytes is no header
        let long = "<!-- relaybox-doku: vorhaben=id-1 " + String(repeating: "x", count: 600) + " pruefsumme=0123456789abcdef -->\n"
        try write(long, to: dir.appendingPathComponent("V-1.md"))
        XCTAssertNil(DocPaths.existing(id: "id-1", kind: .vorhaben, projectDir: projectDir, settings: DocSettings()))
    }

    func testCheckedTargetStaysInTheProject() throws {
        let relative = "docs/vorhaben/V-1-x.md"
        let target = try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings())
        XCTAssertEqual(target.path, projectDir.appendingPathComponent(relative).path)

        // the documentation folder is a link to somewhere else
        let outside = tmp.appendingPathComponent("aussen")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: projectDir.appendingPathComponent("docs"), withDestinationURL: outside)
        XCTAssertThrowsError(try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings())) {
            XCTAssertEqual($0 as? DocError, .outsideProject(relative))
        }
        // … also when its target doesn't exist yet
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("docs"))
        try FileManager.default.createSymbolicLink(at: projectDir.appendingPathComponent("docs"),
                                                   withDestinationURL: tmp.appendingPathComponent("gibt-es-nicht"))
        XCTAssertThrowsError(try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings()))
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("docs"))

        // the file itself is a link
        let dir = projectDir.appendingPathComponent("docs/vorhaben")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("V-1-x.md"),
                                                   withDestinationURL: projectDir.appendingPathComponent("README.md"))
        XCTAssertThrowsError(try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings()))

        try FileManager.default.removeItem(at: dir.appendingPathComponent("V-1-x.md"))
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("docs"))

        // `..` in a link target counts after the link before it: docs -> sub/../inside with sub -> ../anderswo/tief
        // leads to anderswo/inside, not to <projekt>/inside
        let deep = tmp.appendingPathComponent("projekte/anderswo/tief")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: projectDir.appendingPathComponent("sub").path,
                                                   withDestinationPath: "../anderswo/tief")
        try FileManager.default.createSymbolicLink(atPath: projectDir.appendingPathComponent("docs").path,
                                                   withDestinationPath: "sub/../inside")
        XCTAssertThrowsError(try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings())) {
            XCTAssertEqual($0 as? DocError, .outsideProject(relative))
        }
        XCTAssertEqual(DocPaths.resolved(projectDir.appendingPathComponent("docs/vorhaben").path),
                       DocPaths.resolved(tmp.appendingPathComponent("projekte/anderswo/inside/vorhaben").path))
        XCTAssertFalse(DocPaths.isInsideAfterResolving(projectDir.appendingPathComponent("docs").path,
                                                       projectDir: projectDir.path))
        // the same chain inside the project stays allowed: sub -> lokal/tief, docs -> sub/../inside = lokal/inside
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("sub"))
        try FileManager.default.createDirectory(at: projectDir.appendingPathComponent("lokal/tief"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: projectDir.appendingPathComponent("sub").path,
                                                   withDestinationPath: "lokal/tief")
        XCTAssertNoThrow(try DocPaths.checkedTarget(relative, projectDir: projectDir, settings: DocSettings()))
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("docs"))
        try FileManager.default.removeItem(at: projectDir.appendingPathComponent("sub"))

        // a path that isn't one Relaybox builds
        XCTAssertThrowsError(try DocPaths.checkedTarget("docs/../../x.md", projectDir: projectDir, settings: DocSettings()))
        XCTAssertThrowsError(try DocPaths.checkedTarget("anderswo/x.md", projectDir: projectDir, settings: DocSettings()),
                             "not below the documentation folder")
        XCTAssertThrowsError(try DocPaths.checkedTarget("x.md", projectDir: projectDir,
                                                        settings: DocSettings(folder: "../x")))
    }

    func testResolvingWindowsPathsWithoutLinks() {
        XCTAssertEqual(DocPaths.resolved("C:\\Projekte\\a\\..\\b\\docs", style: .windows), "C:\\Projekte\\b\\docs")
        XCTAssertEqual(DocPaths.resolved("\\\\srv\\frei\\p\\docs", style: .windows), "\\\\srv\\frei\\p\\docs")
        XCTAssertTrue(PathRules.isInside(DocPaths.resolved("C:\\P\\docs\\vorhaben\\V-1.md", style: .windows),
                                         folder: DocPaths.resolved("c:\\p\\DOCS", style: .windows), style: .windows))
    }

    // MARK: Settings in the pool

    func testDefaultsWithoutAnything() throws {
        let settings = try pool.loadDocSettings(project: "wetterstation")
        XCTAssertEqual(settings, DocSettings(folder: "docs", when: .fragen))
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsFile.path), "reading writes nothing")
    }

    func testFolderIsWrittenAndUnknownKeysStay() throws {
        try write(#"{"version": 1, "ordner": "docs", "neuerSchluessel": {"a": 1}}"#, to: settingsFile)
        try pool.saveDocFolder("doku/intern/", project: "wetterstation")
        let raw = try json(settingsFile)
        XCTAssertEqual(raw["ordner"] as? String, "doku/intern")
        XCTAssertEqual(raw["version"] as? Int, 1)
        XCTAssertEqual((raw["neuerSchluessel"] as? [String: Any])?["a"] as? Int, 1)
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").folder, "doku/intern")
        // a new file gets a version
        try FileManager.default.removeItem(at: settingsFile)
        try pool.saveDocFolder("doku", project: "wetterstation")
        XCTAssertEqual(try json(settingsFile)["version"] as? Int, 1)
    }

    func testInvalidFolderIsRefusedAndNothingWritten() throws {
        XCTAssertThrowsError(try pool.saveDocFolder("../x", project: "wetterstation")) {
            guard case TaskPool.PoolError.invalidDocFolder(let sentence) = $0 else { return XCTFail("\($0)") }
            XCTAssertEqual(sentence, DocPaths.folderProblem("../x"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsFile.path))
        XCTAssertThrowsError(try pool.saveDocFolder("docs", project: "../x"))
    }

    func testStoredInvalidFolderIsAnErrorNeverDocs() throws {
        for stored in [#"{"ordner": "../aussen"}"#, #"{"ordner": "/tmp"}"#, #"{"ordner": 5}"#, #"{"ordner": ".git"}"#] {
            try write(stored, to: settingsFile)
            XCTAssertThrowsError(try pool.loadDocSettings(project: "wetterstation"), stored) {
                guard case TaskPool.PoolError.invalidDocFolder(let sentence) = $0 else { return XCTFail("\($0)") }
                XCTAssertTrue(sentence.contains("rb doku ordner"), sentence)
            }
        }
    }

    func testWannInDokuJsonIsNeverRead() throws {
        try write(#"{"version": 1, "ordner": "docs", "wann": "immer"}"#, to: settingsFile)
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").when, .fragen,
                       "when to write is each person's own choice")
        try pool.saveDocFolder("doku", project: "wetterstation")
        XCTAssertEqual(try json(settingsFile)["wann"] as? String, "immer", "it stays as an unknown key")
    }

    func testUnreadableFileIsNeverWrittenOver() throws {
        let broken = #"{"ordner": "doku""#
        try write(broken, to: settingsFile)
        XCTAssertThrowsError(try pool.loadDocSettings(project: "wetterstation")) {
            guard case TaskPool.PoolError.unreadable("doku.json", _) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try pool.saveDocFolder("docs", project: "wetterstation"))
        XCTAssertEqual(try String(contentsOf: settingsFile, encoding: .utf8), broken)
    }

    func testOnlyOnlineGivesNoSettingsAndWritesNothing() throws {
        let original = #"{"ordner": "doku"}"#
        try write(original, to: settingsFile)
        PoolFile.presenceOverride = { $0.lastPathComponent == "doku.json" ? .onlineOnly(.oneDrive) : nil }
        XCTAssertThrowsError(try pool.loadDocSettings(project: "wetterstation")) {
            guard case TaskPool.PoolError.notLocal("doku.json", .oneDrive) = $0 else { return XCTFail("\($0)") }
        }
        XCTAssertEqual((try? pool.loadDocSettings(project: "wetterstation")) ?? DocSettings(), DocSettings(),
                       "for showing: the defaults")
        XCTAssertThrowsError(try pool.saveDocFolder("anders", project: "wetterstation"))
        PoolFile.presenceOverride = nil
        XCTAssertEqual(try String(contentsOf: settingsFile, encoding: .utf8), original)
    }

    // MARK: dokuWann (per person)

    func testDocWhenIsWrittenAndFragenRemovesTheEntry() throws {
        try pool.setDocWhen(.immer, project: "wetterstation")
        try pool.setDocWhen(.nie, project: "garten")
        XCTAssertEqual((try json(organizeFile)["dokuWann"] as? [String: String]), ["wetterstation": "immer", "garten": "nie"])
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").when, .immer)
        XCTAssertEqual(pool.loadOrganization().docWhen, ["wetterstation": .immer, "garten": .nie])
        try pool.setDocWhen(.fragen, project: "wetterstation")
        XCTAssertEqual((try json(organizeFile)["dokuWann"] as? [String: String]), ["garten": "nie"])
        try pool.setDocWhen(.fragen, project: "garten")
        XCTAssertNil(try json(organizeFile)["dokuWann"], "an empty level goes")
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").when, .fragen)
        XCTAssertThrowsError(try pool.setDocWhen(.immer, project: "../x"))
    }

    func testUnknownDocWhenMeansAsking() throws {
        try write(#"{"dokuWann": {"wetterstation": "manchmal", "garten": 3}}"#, to: organizeFile)
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").when, .fragen)
        XCTAssertEqual(pool.loadOrganization().docWhen, [:])
    }

    /// `organize.json` as Relaybox 1.0.1 knew it: only `categories` and `cli`.
    private struct Organization101: Codable {
        var categories: [ProjectCategory]
        var cli: CLIDriveConfig
    }

    func testDocWhenSurvivesSavingTheOrganizationOfThisAndOfAnOlderVersion() throws {
        try pool.setDocWhen(.immer, project: "wetterstation")
        // this version
        var org = pool.loadOrganization()
        org.categories = [ProjectCategory(name: "Haus", projects: ["wetterstation"])]
        try pool.saveOrganization(org)
        try pool.updateOrganization { $0.categories.append(ProjectCategory(name: "Garten", projects: [])) }
        XCTAssertEqual((try json(organizeFile)["dokuWann"] as? [String: String]), ["wetterstation": "immer"])
        // an older version: reads the file, writes its keys over it, keeps the others
        var raw = try json(organizeFile)
        let old = Organization101(categories: [], cli: CLIDriveConfig())
        let fresh = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        for (k, v) in fresh { raw[k] = v }
        try JSONSerialization.data(withJSONObject: raw).write(to: organizeFile)
        XCTAssertEqual(try pool.loadDocSettings(project: "wetterstation").when, .immer)
    }

    func testRemovingTheProjectTakesItsDocWhenAlongArchivingKeepsIt() throws {
        try pool.saveProjects([ProjectEntry(name: "wetterstation", remote: ""), ProjectEntry(name: "garten", remote: "")])
        try pool.setDocWhen(.immer, project: "wetterstation")
        try pool.setDocWhen(.nie, project: "garten")
        XCTAssertTrue(try pool.removeProject(named: "garten", keepSettings: true))
        XCTAssertEqual(pool.loadOrganization().docWhen, ["wetterstation": .immer, "garten": .nie], "archiving keeps it")
        XCTAssertTrue(try pool.removeProject(named: "wetterstation"))
        XCTAssertEqual(pool.loadOrganization().docWhen, ["garten": .nie])
    }

    // MARK: Shared backlog

    /// A pool whose project `wetterstation` has a shared backlog with a copy in `state` (laid out by hand, no git).
    private func sharedPool() throws -> TaskPool {
        let remote = "https://github.com/anna/wetterstation.git"
        let p = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        try p.saveProjects([ProjectEntry(name: "wetterstation", remote: remote)])
        try p.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        let dir = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try #"{"angelegt": "2026-12-16T10:00:00Z", "format": 1}"#
            .write(to: dir.appendingPathComponent(SharedBacklog.markerFileName), atomically: true, encoding: .utf8)
        try (SharedBacklog.normalizedRemote(remote) + "\n")
            .write(to: SharedBacklog.originFile(project: "wetterstation", stateDir: state), atomically: true, encoding: .utf8)
        return TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
    }

    func testSharedBacklogKeepsTheFolderInTheCopyAndDocWhenInThePool() throws {
        let shared = try sharedPool()
        let copy = SharedBacklog.copyDir(project: "wetterstation", stateDir: state)
        try shared.saveDocFolder("doku", project: "wetterstation")
        try shared.setDocWhen(.immer, project: "wetterstation")
        XCTAssertEqual(try json(copy.appendingPathComponent("doku.json"))["ordner"] as? String, "doku",
                       "the folder is the same for the whole team")
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsFile.path), "never in the pool")
        XCTAssertEqual(try shared.loadDocSettings(project: "wetterstation"), DocSettings(folder: "doku", when: .immer))
        // when to write stays with this person: nothing of it lies in the copy
        let files = FileManager.default.enumerator(atPath: copy.path)?.compactMap { $0 as? String } ?? []
        for file in files {
            let text = (try? String(contentsOf: copy.appendingPathComponent(file), encoding: .utf8)) ?? ""
            XCTAssertFalse(text.contains("dokuWann") || text.contains("immer"), file)
        }
        XCTAssertEqual((try json(organizeFile)["dokuWann"] as? [String: String]), ["wetterstation": "immer"])
    }

    func testSharedBacklogWithoutCopyReadsAndWritesNothing() throws {
        _ = try sharedPool()
        try FileManager.default.removeItem(at: SharedBacklog.copyDir(project: "wetterstation", stateDir: state))
        let p = TaskPool(poolPath: poolDir.path, machineName: "buero-mac", stateDir: state)
        XCTAssertThrowsError(try p.loadDocSettings(project: "wetterstation"))
        XCTAssertThrowsError(try p.saveDocFolder("doku", project: "wetterstation"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: settingsFile.path), "never falls back to the pool")
    }
}
