import Foundation
import XCTest
@testable import RelayboxCore

/// The documentation of a feature (RF-94): put together from its items' documentation without an AI, refreshed only by
/// commands that write, its overview part by the documentation AI (a stand-in here – no real AI CLI is started).
final class FeatureDocTests: XCTestCase {
    private var tmp: URL!
    private var projectDir: URL!
    private let utc = TimeZone(identifier: "UTC")!
    private let settings = DocSettings()
    private let project = ProjectEntry(name: "wetterstation")

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-featuredoc-\(UUID().uuidString)")
        projectDir = tmp.appendingPathComponent("wetterstation")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    /// 16.12.2026 plus `hours`, UTC.
    private func date(_ hours: Double = 0) -> Date {
        Date(timeIntervalSince1970: 1_797_379_200 + hours * 3600)
    }

    private let feature = Feature(id: "feat-3", number: 3, project: "wetterstation", title: "Auswertung",
                                  details: "Alles rund ums Auswerten der Messwerte.")

    private func item(_ number: Int, _ title: String, stage: Stage, notes: [String] = [], feature: String? = "feat-3",
                      discarded: Bool = false) -> WorkItem {
        WorkItem(id: "item-\(number)", number: number, project: "wetterstation", title: title, stage: stage,
                 featureID: feature, notes: notes.map { ItemNote(date: date(), machine: "m", text: $0) }, isDiscarded: discarded)
    }

    private var items: [WorkItem] {
        [item(14, "Legende", stage: .build),
         item(12, "Messwerte als Diagramm", stage: .done, notes: ["[pruefung:ok:codex] Gut"]),
         item(13, "Export als CSV", stage: .done, notes: ["[pruefung:zurueck:codex] (Modell: gpt-5) Test fehlt"]),
         item(15, "Verworfen", stage: .ideas, discarded: true),
         item(16, "Anderes Feature", stage: .done, feature: "feat-9")]
    }

    private func itemDocText(_ item: WorkItem, goal: String, open: String = "Keine.") -> String {
        DocPaths.compose(kind: .vorhaben, id: item.id, stand: date(),
                         body: "# \(item.tag) · \(item.title)\n\n- **Feature:** x\n\n## Ziel\n\(goal)\n\n## Technische Umsetzung\nEin View.\n\n"
                            + "## Offene Punkte\n\(open)\n")
    }

    @discardableResult
    private func writeItemDoc(_ item: WorkItem, goal: String, open: String = "Keine.") throws -> URL {
        let relative = DocPaths.itemDoc(item, settings: settings)
        let url = projectDir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(itemDocText(item, goal: goal, open: open).utf8).write(to: url)
        return url
    }

    private var featureFile: URL { projectDir.appendingPathComponent("docs/features/F-3-auswertung.md") }

    // MARK: Render

    func testRenderWithoutDocumentedItems() {
        let text = FeatureDoc.render(feature: feature, items: items, docs: [:], overview: nil, settings: settings, now: date(),
                                     timeZone: utc)
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(DocPaths.header(line: lines[0])?.kind, .feature)
        XCTAssertEqual(DocPaths.header(line: lines[0])?.id, "feat-3")
        XCTAssertEqual(lines.dropFirst().joined(separator: "\n"), """
        # F-3 · Auswertung

        Alles rund ums Auswerten der Messwerte.

        - **Stand:** 16.12.2026 · 2 von 3 Vorhaben fertig · 0 dokumentiert

        ## Überblick
        <!-- relaybox-doku: ueberblick anfang -->
        Noch kein Überblick – schreiben lassen: rb doku F-3
        <!-- relaybox-doku: ueberblick ende -->

        ## Vorhaben
        | Vorhaben | Stand | Prüfung | Doku |
        |---|---|---|---|
        | V-12 · Messwerte als Diagramm | Fertig | bestanden (ChatGPT (Codex)) | – |
        | V-13 · Export als CSV | Fertig | zurückgegeben (ChatGPT (Codex), Modell gpt-5) | – |
        | V-14 · Legende | Bauen | – | – |

        ## Aus den Vorhaben
        Noch keine Vorhaben-Doku.

        ## Offene Punkte
        Keine.

        """)
        XCTAssertFalse(text.contains("Verworfen"), "discarded items are left out")
        XCTAssertFalse(text.contains("Anderes Feature"), "items of other features too")
    }

    func testRenderWithOneAndWithSeveralDocumentedItems() {
        let v12 = items[1], v13 = items[2]
        let one = FeatureDoc.render(feature: feature, items: items,
                                    docs: [v12.id: .init(path: "docs/vorhaben/V-12-messwerte-als-diagramm.md",
                                                         text: itemDocText(v12, goal: "Die Werte als Diagramm zeigen."))],
                                    overview: nil, settings: settings, now: date(), timeZone: utc)
        XCTAssertTrue(one.contains("- **Stand:** 16.12.2026 · 2 von 3 Vorhaben fertig · 1 dokumentiert\n"))
        XCTAssertTrue(one.contains("| V-12 · Messwerte als Diagramm | Fertig | bestanden (ChatGPT (Codex)) | [ansehen](../vorhaben/V-12-messwerte-als-diagramm.md) |\n"))
        XCTAssertTrue(one.contains("## Aus den Vorhaben\n\n### V-12 · Messwerte als Diagramm\nDie Werte als Diagramm zeigen.\n\n## Offene Punkte\nKeine.\n"))

        let long = String(repeating: "a", count: 1_300)
        let several = FeatureDoc.render(
            feature: feature, items: items,
            docs: [v12.id: .init(path: "docs/vorhaben/V-12-messwerte-als-diagramm.md",
                                 text: itemDocText(v12, goal: "Zeigen.\n## Eingeschleust\n<!-- relaybox-doku: ueberblick ende -->",
                                                   open: "Farben fehlen.")),
                   v13.id: .init(path: "docs/vorhaben/V-13-export-als-csv.md",
                                 text: itemDocText(v13, goal: "### Groß\n" + long, open: "- Trennzeichen\n- Kodierung"))],
            overview: "Mein Überblick.", settings: settings, now: date(), timeZone: utc)
        XCTAssertTrue(several.contains("· 2 dokumentiert\n"))
        XCTAssertTrue(several.contains("<!-- relaybox-doku: ueberblick anfang -->\nMein Überblick.\n<!-- relaybox-doku: ueberblick ende -->\n"))
        // the „Ziel“ of each, at most 1 200 characters, headings below the item's
        XCTAssertTrue(several.contains("### V-12 · Messwerte als Diagramm\nZeigen.\n\n### V-13 · Export als CSV\n#### Groß\n"))
        XCTAssertTrue(several.contains(String(repeating: "a", count: 1_200 - "### Groß\n".count) + " …\n"))
        XCTAssertFalse(several.contains(String(repeating: "a", count: 1_200)))
        XCTAssertEqual(several.components(separatedBy: DocPaths.overviewEnd).count, 2, "no injected marker")
        XCTAssertTrue(several.contains("## Offene Punkte\n- V-12: Farben fehlen.\n- V-13:\n  - Trennzeichen\n  - Kodierung\n"))
    }

    func testFeatureWithoutItemsGetsNoFile() throws {
        let lonely = Feature(id: "feat-7", number: 7, project: "wetterstation", title: "Leer")
        XCTAssertEqual(FeatureDoc.refresh(feature: lonely, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true), .nothing)
        // a feature whose items have no documentation yet doesn't get one either
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true), .nothing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("docs/features").path))
    }

    // MARK: State and refreshing

    func testOverviewOnlyReadsAndRefreshWrites() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true, now: date(1), timeZone: utc),
                       .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung.md")))
        XCTAssertEqual(FeatureDoc.status(feature: feature, items: items, projectDir: projectDir, settings: settings, timeZone: utc),
                       .current(path: "docs/features/F-3-auswertung.md", date: date(1)))
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true, now: date(2), timeZone: utc),
                       .current(path: "docs/features/F-3-auswertung.md"))

        // another item gets its documentation: the feature documentation no longer fits
        try writeItemDoc(items[2], goal: "Als CSV sichern.")
        let before = try Data(contentsOf: featureFile)
        XCTAssertEqual(FeatureDoc.status(feature: feature, items: items, projectDir: projectDir, settings: settings, timeZone: utc),
                       .outdated(path: "docs/features/F-3-auswertung.md", date: date(1)))
        let rows = DocOverview.rows(items: items, features: [feature], projectDir: projectDir, settings: settings)
        XCTAssertEqual(rows.last?.state, .outdated(path: "docs/features/F-3-auswertung.md", date: date(1)))
        XCTAssertEqual(try Data(contentsOf: featureFile), before, "the overview writes nothing")

        // a changed state of an item is enough as well
        var changed = items
        changed[0].stage = .done
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: changed, projectDir: projectDir, settings: settings,
                                          createIfMissing: false, now: date(3), timeZone: utc),
                       .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung.md")))
        let text = try String(contentsOf: featureFile, encoding: .utf8)
        XCTAssertTrue(text.contains("3 von 3 Vorhaben fertig · 2 dokumentiert"))
        XCTAssertTrue(text.contains("### V-13 · Export als CSV\nAls CSV sichern."))
        XCTAssertTrue(DocPaths.isUntouched(featureFile))
    }

    func testWrittenInAnotherTimeZoneStaysCurrent() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        // 16.12. 23:30 in UTC is already 17.12. in Berlin
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true, now: date(23.5), timeZone: utc),
                       .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung.md")))
        XCTAssertTrue(try String(contentsOf: featureFile, encoding: .utf8).contains("- **Stand:** 16.12.2026 ·"))
        for zone in [utc, berlin, TimeZone(identifier: "America/Los_Angeles")!] {
            XCTAssertEqual(FeatureDoc.status(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                             timeZone: zone),
                           .current(path: "docs/features/F-3-auswertung.md", date: date(23.5)), zone.identifier)
        }
        let before = try Data(contentsOf: featureFile)
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true, now: date(30), timeZone: berlin),
                       .current(path: "docs/features/F-3-auswertung.md"))
        XCTAssertEqual(try Data(contentsOf: featureFile), before, "nothing rewritten")
    }

    func testRefreshKeepsTheOverviewByteForByte() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        let overview = "Das Feature zeigt und sichert Messwerte.\n\n### Noch offen\n  - eingerückt  \n"
        try FileManager.default.createDirectory(at: featureFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let docs = FeatureDoc.itemFiles(for: items, projectDir: projectDir, settings: settings)
        try Data(FeatureDoc.render(feature: feature, items: items, docs: docs, overview: overview, settings: settings,
                                   now: date(1), timeZone: utc).utf8).write(to: featureFile)
        XCTAssertTrue(DocPaths.isUntouched(featureFile))

        try writeItemDoc(items[2], goal: "Als CSV sichern.")
        guard case .written = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                                 createIfMissing: false, now: date(2), timeZone: utc) else {
            return XCTFail("refreshed")
        }
        let text = try String(contentsOf: featureFile, encoding: .utf8)
        XCTAssertTrue(text.contains(DocPaths.overviewStart + "\n" + overview + "\n" + DocPaths.overviewEnd + "\n"))
        XCTAssertEqual(FeatureDoc.overview(in: text), overview)
        XCTAssertTrue(text.contains("Als CSV sichern."))
    }

    func testANewOverviewIsNoChangeByHandButAnythingElseIs() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        _ = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings, createIfMissing: true,
                               now: date(1), timeZone: utc)
        var text = try String(contentsOf: featureFile, encoding: .utf8)
        // the overview part doesn't count
        text = text.replacingOccurrences(of: "Noch kein Überblick – schreiben lassen: rb doku F-3", with: "Von Hand geschrieben.")
        try Data(text.utf8).write(to: featureFile)
        XCTAssertTrue(DocPaths.isUntouched(featureFile))
        // everything else does: it stays as it is
        text += "Ergänzt.\n"
        try Data(text.utf8).write(to: featureFile)
        try writeItemDoc(items[2], goal: "Als CSV sichern.")
        XCTAssertEqual(FeatureDoc.status(feature: feature, items: items, projectDir: projectDir, settings: settings, timeZone: utc),
                       .changedByHand(path: "docs/features/F-3-auswertung.md", date: date(1)))
        XCTAssertEqual(FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: true, now: date(2), timeZone: utc),
                       .changedByHand(path: "docs/features/F-3-auswertung.md"))
        XCTAssertEqual(try String(contentsOf: featureFile, encoding: .utf8), text)
        XCTAssertEqual(FeatureDoc.changedByHandLine(tag: "F-3"),
                       "Die Feature-Doku F-3 wurde von Hand geändert – sie bleibt, wie sie ist (neu: rb doku F-3 --neu).")
        XCTAssertEqual(FeatureDoc.refreshedLine(tag: "F-3", path: "docs/features/F-3-auswertung.md"),
                       "Feature-Doku F-3 aufgefrischt: docs/features/F-3-auswertung.md")
    }

    func testWindowsLineEndsAreNoChangeByHand() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        _ = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings, createIfMissing: true,
                               now: date(1), timeZone: utc)
        let text = try String(contentsOf: featureFile, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "\n", with: "\r\n").utf8).write(to: featureFile)
        XCTAssertTrue(DocPaths.isUntouched(featureFile))
        XCTAssertEqual(FeatureDoc.status(feature: feature, items: items, projectDir: projectDir, settings: settings, timeZone: utc),
                       .current(path: "docs/features/F-3-auswertung.md", date: date(1)))
        // an item documentation with `\r\n` is found by its first line as well
        let itemDoc = try writeItemDoc(items[2], goal: "Als CSV sichern.")
        let itemText = try String(contentsOf: itemDoc, encoding: .utf8)
        try Data(itemText.replacingOccurrences(of: "\n", with: "\r\n").utf8).write(to: itemDoc)
        XCTAssertEqual(DocPaths.existing(id: items[2].id, kind: .vorhaben, projectDir: projectDir, settings: settings)?.lastPathComponent,
                       itemDoc.lastPathComponent)
    }

    func testRenamedFeatureMovesItsFile() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        _ = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings, createIfMissing: true,
                               now: date(1), timeZone: utc)
        var renamed = feature
        renamed.title = "Auswertung neu"
        XCTAssertEqual(FeatureDoc.refresh(feature: renamed, items: items, projectDir: projectDir, settings: settings,
                                          createIfMissing: false, now: date(2), timeZone: utc),
                       .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung-neu.md",
                                                    removedOld: "docs/features/F-3-auswertung.md")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: featureFile.path))
    }

    // MARK: The links between them

    func testLinksBetweenItemAndFeatureDocumentationResolve() throws {
        let v12 = items[1]
        try writeItemDoc(v12, goal: "Zeigen.")
        _ = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: DocSettings(folder: "docs"),
                               createIfMissing: true, now: date(1), timeZone: utc)
        let featureText = try String(contentsOf: featureFile, encoding: .utf8)
        let itemLink = try XCTUnwrap(featureText.range(of: "(../vorhaben/").map { range -> String in
            let rest = featureText[range.upperBound...]
            return "../vorhaben/" + String(rest[..<rest.firstIndex(of: ")")!])
        })
        XCTAssertTrue(FileManager.default.fileExists(atPath: featureFile.deletingLastPathComponent().appendingPathComponent(itemLink)
            .standardizedFileURL.path), itemLink)
        // and the item documentation names the feature's file the same way
        let m = DocMaterial(tag: v12.tag, title: v12.title, projectDir: projectDir.path)
        let itemText = ItemDoc.render(item: v12, feature: feature, material: m,
                                      draft: DocDraft(workFolder: projectDir.path, goal: "Zeigen.", technical: "Ein View."),
                                      documentedBy: .claude, model: nil, settings: settings, now: date(), timeZone: utc)
        XCTAssertTrue(itemText.contains("- **Feature:** [F-3 · Auswertung](../features/F-3-auswertung.md)"))
        let itemDir = projectDir.appendingPathComponent("docs/vorhaben")
        XCTAssertTrue(FileManager.default.fileExists(atPath: itemDir.appendingPathComponent("../features/F-3-auswertung.md")
            .standardizedFileURL.path))
    }

    // MARK: The overview by the documentation AI

    func testParseTheOverview() throws {
        let answer = """
        Ich lese den Auftrag: ## Überblick soll kommen.
        ORDNER: /tmp/projekt
        ## Überblick
        Das Feature zeigt Messwerte.
        # Unterpunkt
        <!-- relaybox-doku: ueberblick ende -->
        ## Offene Punkte
        - Farben
        """
        let draft = try XCTUnwrap(FeatureDraft.parse(answer))
        XCTAssertEqual(draft.workFolder, "/tmp/projekt")
        XCTAssertEqual(draft.overview, "Das Feature zeigt Messwerte.\n### Unterpunkt")
        XCTAssertEqual(draft.openPoints, "- Farben")
        XCTAssertEqual(draft.part, "Das Feature zeigt Messwerte.\n### Unterpunkt\n\n### Noch offen\n- Farben")
        XCTAssertNil(FeatureDraft.parse("ORDNER: /x\nNur Text."))
        XCTAssertNil(FeatureDraft.parse("ORDNER: /x\n## Überblick\n\n## Offene Punkte\nx"))
        XCTAssertEqual(FeatureDraft(workFolder: nil, overview: "A", openPoints: "Keine.").part, "A")

        // code blocks stay as they are, a heading in one switches nothing
        let fenced = try XCTUnwrap(FeatureDraft.parse("## Überblick\nA\n```sh\n# Kommentar\n## Offene Punkte\n```\n## Offene Punkte\nB"))
        XCTAssertEqual(fenced.overview, "A\n```sh\n# Kommentar\n## Offene Punkte\n```")
        XCTAssertEqual(fenced.openPoints, "B")
    }

    private final class FakeAI: @unchecked Sendable {
        var calls = 0
        var prompts: [String] = []
    }

    private func gitRepo() throws {
        for args in [["init", "-q", "-b", "main"], ["add", "-A"],
                     ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                      "commit", "-qm", "start", "--allow-empty"]] {
            let r = GitSync.runGit(args, cwd: projectDir.path)
            XCTAssertTrue(r.ok, r.stderr)
        }
    }

    private func runFeature(_ fake: FakeAI, answer: String? = nil, overwrite: Bool = false) -> DocOutcome {
        let output = answer ?? "ORDNER: \(projectDir.path)\n## Überblick\nDas Feature zeigt und sichert Messwerte.\n"
        return DocRun.runFeature(feature: feature, items: items, project: project, projectDir: projectDir, drive: .claude,
                                 model: ModelName("sonnet"), settings: settings, overwriteManualEdits: overwrite,
                                 isInstalled: { _ in true }, runner: { _, _, prompt, _, _ in
                                     fake.calls += 1
                                     fake.prompts.append(prompt)
                                     return GitSync.ShellResult(exitCode: 0, stdout: output, stderr: "")
                                 })
    }

    func testThePromptStaysWithinWhatOneArgumentMayCarry() throws {
        // 12 items, each with a doc of almost 20 000 characters (with umlauts: two bytes each in UTF-8)
        let many = (1...12).map { item(20 + $0, "Teil \($0)", stage: .done) }
        var docs: [String: FeatureDoc.ItemFile] = [:]
        for (index, member) in many.enumerated() {
            let long = String(repeating: "Größe ändern. ", count: 1_400)
            docs[member.id] = FeatureDoc.ItemFile(path: "docs/vorhaben/\(member.tag).md",
                                                  text: "<!-- kopf -->\n## Ziel\nZiel \(index).\n\(long)")
        }
        // a short one keeps all of it
        let short = item(40, "Kurz", stage: .done)
        docs[short.id] = FeatureDoc.ItemFile(path: "docs/vorhaben/V-40.md", text: "<!-- kopf -->\n## Ziel\nNur kurz.")
        let all = many + [short]
        for style in [PathStyle.posix, .windows] {
            let material = FeatureDocPrompt.materialText(feature: feature, items: all, docs: docs, style: style)
            XCTAssertLessThanOrEqual(DocPrompt.promptSize(material, style: style), DocPrompt.materialBudget(style: style))
            XCTAssertTrue(material.contains("Doku zu V-40 (docs/vorhaben/V-40.md):\n## Ziel\nNur kurz."), "\(style)")
            for (index, member) in many.enumerated() {
                XCTAssertTrue(material.contains("Doku zu \(member.tag)"), "every doc has its part")
                XCTAssertTrue(material.contains("Ziel \(index)."), "each is shortened from its end")
            }
            let prompt = FeatureDocPrompt.text(feature: feature, items: all, docs: docs, style: style)
            XCTAssertTrue(prompt.hasSuffix(DocPrompt.materialEnd))
        }
        // the whole command line fits Windows
        let prompt = FeatureDocPrompt.text(feature: feature, items: all, docs: docs, style: .windows)
        let args = try XCTUnwrap(AIRunner.readOnlyArguments(for: .claude, prompt: prompt, model: nil, timeout: 600))
        let tool = AIRunner.FoundTool(path: "C:\\Programme\\claude\\claude.exe", kind: .executable)
        guard case .start = AIRunner.launchDecision(tool: tool, arguments: args, hasFreeText: true, style: .windows) else {
            return XCTFail("refused")
        }
        // a few small docs stay as they are
        let few = FeatureDocPrompt.materialText(feature: feature, items: [short], docs: docs, style: .windows)
        XCTAssertFalse(few.contains("…"))
    }

    func testFeatureWithoutDocumentedItemRunsNoAI() throws {
        try gitRepo()
        let fake = FakeAI()
        let outcome = runFeature(fake)
        XCTAssertEqual(outcome, .failed(.noItemDocs(tag: "F-3")))
        XCTAssertEqual(fake.calls, 0)
        if case .failed(let failure) = outcome {
            XCTAssertEqual(failure.sentence, "Zu F-3 gibt es noch keine Vorhaben-Doku – erst ein Vorhaben dokumentieren: rb doku <V-Nr>")
        }
    }

    func testTheAIWritesTheOverviewRelayboxTheFile() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        try gitRepo()
        let fake = FakeAI()
        XCTAssertEqual(runFeature(fake), .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung.md"), replacedManualEdit: false))
        XCTAssertEqual(fake.calls, 1)
        XCTAssertTrue(fake.prompts[0].contains("Ändere keine Datei und führe nichts aus"))
        XCTAssertTrue(fake.prompts[0].contains("Doku zu V-12 (docs/vorhaben/V-12-messwerte-als-diagramm.md):\n# V-12"))
        XCTAssertFalse(fake.prompts[0].contains("relaybox-doku: vorhaben="), "without the items' first lines")
        let text = try String(contentsOf: featureFile, encoding: .utf8)
        XCTAssertTrue(text.contains(DocPaths.overviewStart + "\nDas Feature zeigt und sichert Messwerte.\n" + DocPaths.overviewEnd))
        XCTAssertTrue(DocPaths.isUntouched(featureFile))

        // changed by hand: without permission no run
        try Data((text + "x\n").utf8).write(to: featureFile)
        XCTAssertEqual(runFeature(fake), .failed(.manualEdits(tag: "F-3", path: "docs/features/F-3-auswertung.md")))
        XCTAssertEqual(fake.calls, 1)
        XCTAssertEqual(runFeature(fake, overwrite: true),
                       .written(ItemDoc.WriteResult(path: "docs/features/F-3-auswertung.md"), replacedManualEdit: true))
        // no usable answer, another folder
        XCTAssertEqual(runFeature(fake, answer: "ORDNER: \(projectDir.path)\nNichts."), .failed(.noResult))
        XCTAssertEqual(runFeature(fake, answer: "ORDNER: /woanders\n## Überblick\nText"), .failed(.wrongFolder))
    }

    func testCopilotCanNotWriteTheOverview() throws {
        try writeItemDoc(items[1], goal: "Zeigen.")
        let outcome = DocRun.runFeature(feature: feature, items: items, project: project, projectDir: projectDir, drive: .copilot,
                                        model: nil, settings: settings, overwriteManualEdits: false, isInstalled: { _ in true },
                                        runner: { _, _, _, _, _ in XCTFail("no run"); return GitSync.ShellResult(exitCode: 0, stdout: "", stderr: "") })
        guard case .failed(.blocked) = outcome else { return XCTFail("\(outcome)") }
    }
}
