import Foundation
import XCTest
@testable import RelayboxCore

final class ModelChoiceTests: XCTestCase {
    // MARK: ModelName

    func testValidModelNames() {
        for name in ["opus", "claude-opus-5-5", "gpt-x.1", "anbieter/modell-1", "sonnet[1m]", "a", "o3", "Model@2+x:y_z",
                     String(repeating: "m", count: 100), "  opus  "] {
            XCTAssertNotNil(ModelName(name), name)
            XCTAssertNil(ModelName.problem(name), name)
        }
        XCTAssertEqual(ModelName("  opus \n")?.value, "opus", "whitespace around the name is cut off")
    }

    func testInvalidModelNames() {
        for name in ["", "   ", "-x", "--dangerously", "a b", "a;b", "a$(b)", "a\"b", "a\nb", "a\tb",
                     String(repeating: "m", count: 101), "../x", "a..b", ".x", "_x", "[x]", "a(b)", "ä", "a'b", "a|b",
                     "a&b", "a%b", "a!b", "a\u{7}b"] {
            XCTAssertNil(ModelName(name), name.debugDescription)
            XCTAssertNotNil(ModelName.problem(name), name.debugDescription)
        }
    }

    func testModelNameSentences() {
        XCTAssertEqual(ModelName.problem(""),
                       "Bitte einen Modellnamen angeben – oder „standard“ für das Modell, das in der KI eingestellt ist.")
        XCTAssertEqual(ModelName.problem("--dangerously"), "Ein Modellname kann nicht mit „-“ beginnen.")
        XCTAssertEqual(ModelName.problem("a b"),
                       "„a b“ ist kein Modellname: erlaubt sind Buchstaben, Ziffern und . _ - : / @ + [ ] ohne Leerzeichen (höchstens 100 Zeichen).")
        // control characters never reach the terminal, and a long input is cut to 40 columns
        let sentence = ModelName.problem("a\u{1B}]52;c;x\u{7}" + String(repeating: "y", count: 80)) ?? ""
        XCTAssertFalse(sentence.contains("\u{1B}"))
        XCTAssertFalse(sentence.contains("\u{7}"))
        XCTAssertTrue(sentence.contains("…“"), sentence)
        XCTAssertFalse(sentence.contains(String(repeating: "y", count: 40)), sentence)
    }

    // MARK: DriveRole

    func testDriveRoleWords() {
        XCTAssertEqual(DriveRole.fromCLI("prüfen"), .pruefen)
        XCTAssertEqual(DriveRole.fromCLI("Pruefen"), .pruefen)
        XCTAssertEqual(DriveRole.fromCLI("develop"), .bauen)
        XCTAssertEqual(DriveRole.fromCLI("plan"), .planen)
        XCTAssertEqual(DriveRole.fromCLI("review"), .pruefen)
        XCTAssertEqual(DriveRole.fromCLI("document"), .doku)
        XCTAssertEqual(DriveRole.fromCLI("design"), .design)
        XCTAssertNil(DriveRole.fromCLI("auto-merge"))
        XCTAssertEqual(DriveRole.allCases.map(\.label),
                       ["Bauen", "Planen & Ausarbeiten", "Prüfen", "Design & Bilder", "Dokumentieren"])
    }

    // MARK: ModelChoice.resolve

    private let settings = ModelSettings(
        global: [.bauen: ["claude": "opus", "codex": "gpt-x"], .planen: ["claude": "fable"], .pruefen: ["codex": "kaputt name"]],
        perProject: ["wetterstation": [.bauen: ["claude": "sonnet"], .planen: ["claude": ""]]]
    )

    func testResolveFollowsCallProjectGlobalDefault() {
        let explicit = ModelName("haiku")
        XCTAssertEqual(ModelChoice.resolve(role: .bauen, drive: "claude", project: "wetterstation", explicit: explicit,
                                           settings: settings).source, .call)
        XCTAssertEqual(ModelChoice.resolve(role: .bauen, drive: "claude", project: "wetterstation", explicit: explicit,
                                           settings: settings).model, explicit)
        let project = ModelChoice.resolve(role: .bauen, drive: "claude", project: "wetterstation", explicit: nil, settings: settings)
        XCTAssertEqual(project.model?.value, "sonnet")
        XCTAssertEqual(project.source, .project)
        let global = ModelChoice.resolve(role: .bauen, drive: "claude", project: nil, explicit: nil, settings: settings)
        XCTAssertEqual(global.model?.value, "opus")
        XCTAssertEqual(global.source, .global)
        let none = ModelChoice.resolve(role: .design, drive: "codex", project: "wetterstation", explicit: nil, settings: settings)
        XCTAssertNil(none.model)
        XCTAssertEqual(none.source, .driveDefault)
    }

    func testEmptyTextInProjectBeatsGlobal() {
        let r = ModelChoice.resolve(role: .planen, drive: "claude", project: "wetterstation", explicit: nil, settings: settings)
        XCTAssertNil(r.model)
        XCTAssertEqual(r.source, .project)
        // another project inherits all projects
        let other = ModelChoice.resolve(role: .planen, drive: "claude", project: "rezeptbuch", explicit: nil, settings: settings)
        XCTAssertEqual(other.model?.value, "fable")
        XCTAssertEqual(other.source, .global)
    }

    func testModelBelongsToItsDrive() {
        // another AI of the same role gets nothing of claude's
        let r = ModelChoice.resolve(role: .planen, drive: "codex", project: nil, explicit: nil, settings: settings)
        XCTAssertNil(r.model)
        XCTAssertEqual(r.source, .driveDefault)
        // the project's builder is codex: only bauen + codex counts, never claude's „sonnet“/„opus“
        let s = ModelSettings(global: [.bauen: ["claude": "opus"]])
        XCTAssertEqual(ModelChoice.resolve(role: .bauen, drive: "codex", project: "wetterstation", explicit: nil, settings: s).source,
                       .driveDefault)
    }

    func testStoredNonsenseIsInvalidAndNeverPassed() {
        let r = ModelChoice.resolve(role: .pruefen, drive: "codex", project: nil, explicit: nil, settings: settings)
        XCTAssertNil(r.model)
        XCTAssertEqual(r.source, .invalid(stored: "kaputt name"))
        let p = ModelSettings(perProject: ["w": [.bauen: ["claude": "--dangerously-skip-permissions"]]])
        XCTAssertEqual(ModelChoice.resolve(role: .bauen, drive: "claude", project: "w", explicit: nil, settings: p).source,
                       .invalid(stored: "--dangerously-skip-permissions"))
    }

    func testModelSettingsReadTolerantly() {
        let raw: [String: Any] = ["bauen": ["claude": "opus", "codex": 3], "zaubern": ["claude": "x"], "planen": "kein Objekt"]
        let perProject: [String: Any] = ["w": ["pruefen": ["codex": "m"], "neu": ["a": "b"]], "x": 1]
        let s = ModelSettings(rawGlobal: raw, rawPerProject: perProject)
        XCTAssertEqual(s.global, [.bauen: ["claude": "opus"]])
        XCTAssertEqual(s.perProject, ["w": [.pruefen: ["codex": "m"]]])
    }

    // MARK: DriveChoice

    private let cli = CLIDriveConfig(develop: .claude, plan: .claude, review: .codex, design: .codex,
                                     autoMergeAfterGreenReview: true, reviewMayRunCommands: false)

    private func effective(_ entries: [DriveRole: String], project: String? = "wetterstation") -> EffectiveDrives {
        DriveChoice.effective(cli: cli, project: project, settings: DriveSettings(perProject: ["wetterstation": entries]))
    }

    func testWithoutProjectOrEntryItIsCLI() {
        for e in [effective([.bauen: "codex"], project: nil), effective([:]), effective([.bauen: "codex"], project: "rezeptbuch")] {
            XCTAssertEqual(e.config, cli)
            XCTAssertEqual(e.sources, [.bauen: .global, .planen: .global, .pruefen: .global, .design: .global, .doku: .buildDrive])
            XCTAssertTrue(e.deviatingRoles.isEmpty)
            for role in DriveRole.allCases { XCTAssertNil(e.problem(role)) }
        }
    }

    func testProjectBuilderAndAnotherProjectStaysWithCLI() {
        let settings = DriveSettings(perProject: ["wetterstation": [.bauen: "codex"]])
        let w = DriveChoice.effective(cli: cli, project: "wetterstation", settings: settings)
        XCTAssertEqual(w.config.develop, .codex)
        XCTAssertEqual(w.sources[.bauen], .project)
        XCTAssertEqual(DriveChoice.effective(cli: cli, project: "rezeptbuch", settings: settings).config, cli)
    }

    func testOnlyBuilderDeviatesAndGlobalReviewerIsOfTheSameVendor() {
        let e = effective([.bauen: "codex"])
        XCTAssertNotEqual(e.config.review, .codex)
        XCTAssertTrue(DriveRules.canReview(reviewer: e.config.review, developedWith: .codex))
        XCTAssertEqual(e.sources[.pruefen], .adjusted(from: "codex"))
        XCTAssertEqual(e.deviatingRoles, [.bauen, .pruefen])
        XCTAssertNil(e.problem(.pruefen), "adjusted is no problem – the cross review comes first")
    }

    func testProjectReviewer() {
        let e = effective([.bauen: "codex", .pruefen: "claude"])
        XCTAssertEqual(e.config.review, .claude)
        XCTAssertEqual(e.sources[.pruefen], .project)
        // the rules still compare with the AIs that built: never Claude for Claude's work
        XCTAssertNotEqual(e.config.effectiveReview(developedWith: [.claude]), .claude)
        XCTAssertNotEqual(e.config.effectiveReview(developedWith: .claude), .claude)
    }

    func testCopilotAsProjectReviewerIsInvalid() {
        let e = effective([.pruefen: "copilot"])
        XCTAssertEqual(e.sources[.pruefen], .invalid(stored: "copilot"))
        XCTAssertNotEqual(e.config.review, .copilot)
        XCTAssertEqual(e.problem(.pruefen), "Für Prüfen ist in wetterstation eine KI eingetragen, die hier nicht geht („copilot“).")
    }

    func testDesignInProject() {
        XCTAssertEqual(effective([.design: "claude"]).sources[.design], .invalid(stored: "claude"))
        XCTAssertEqual(effective([.design: "claude"]).config.design, .codex, "the AI for all projects stays in config")
        XCTAssertEqual(effective([.design: "copilot"]).sources[.design], .invalid(stored: "copilot"))
        let e = effective([.design: "claude-design"])
        XCTAssertEqual(e.sources[.design], .project)
        XCTAssertEqual(e.config.design, .claudeDesign)
    }

    func testUnknownDriveIsInvalidAndNeverReplacedSilently() {
        let e = effective([.bauen: "neue-ki", .planen: "agy"])
        XCTAssertEqual(e.sources[.bauen], .invalid(stored: "neue-ki"))
        XCTAssertEqual(e.config.develop, .claude)
        XCTAssertEqual(e.problem(.bauen), "Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht („neue-ki“).")
        XCTAssertEqual(e.config.plan, .agy)
        XCTAssertEqual(e.deviatingRoles, [.bauen, .planen])
        XCTAssertEqual(effective([.doku: "neue-ki"]).sources[.doku], .invalid(stored: "neue-ki"))
        XCTAssertEqual(effective([.doku: "neue-ki"]).config, cli)
    }

    func testSwitchesAlwaysComeFromCLI() {
        let e = effective([.bauen: "agy", .planen: "codex", .pruefen: "claude", .design: "agy"])
        XCTAssertTrue(e.config.autoMergeAfterGreenReview)
        XCTAssertFalse(e.config.reviewMayRunCommands)
    }

    func testProblemBeforeSaving() {
        let base = effective([.bauen: "codex"])
        XCTAssertNil(DriveChoice.problem(setting: .bauen, to: "agy", base: base))
        XCTAssertEqual(DriveChoice.problem(setting: .bauen, to: "claude-design", base: base),
                       "Unbekannte KI „claude-design“. Erlaubt: claude, codex, agy, copilot.")
        XCTAssertEqual(DriveChoice.problem(setting: .pruefen, to: "codex", base: base),
                       "Prüfen muss in wetterstation eine KI eines anderen Herstellers sein als Bauen (dort: ChatGPT (Codex)).")
        XCTAssertEqual(DriveChoice.problem(setting: .pruefen, to: "copilot", base: base), DriveRules.copilotCannotReview)
        XCTAssertNil(DriveChoice.problem(setting: .pruefen, to: "claude", base: base))
        XCTAssertEqual(DriveChoice.problem(setting: .design, to: "claude", base: base), CLIArguments.designRule(.claude))
        XCTAssertEqual(DriveChoice.problem(setting: .design, to: "copilot", base: base), CLIArguments.designRule(.copilot))
        XCTAssertNil(DriveChoice.problem(setting: .design, to: "claude-design", base: base))
        XCTAssertEqual(DriveChoice.problem(setting: .design, to: "figma", base: base), CLIArguments.unknownDesignDrive("figma"))
        XCTAssertNil(DriveChoice.problem(setting: .doku, to: "codex", base: base))
        XCTAssertNil(DriveChoice.problem(setting: .doku, to: "bau-ki", base: base))
        XCTAssertEqual(DriveChoice.problem(setting: .doku, to: "copilot", base: base), DriveRules.documentProblem(.copilot))
        XCTAssertEqual(DriveChoice.problem(setting: .doku, to: "claude-design", base: base),
                       "Unbekannte KI „claude-design“. Erlaubt: claude, codex, agy, copilot.")
    }

    // MARK: the role „Dokumentieren“ (RF-77)

    func testDocumentRoleInAProject() {
        let withDoku = CLIDriveConfig(develop: .claude, review: .codex, document: .claude)
        func eff(_ entries: [DriveRole: String], cli: CLIDriveConfig) -> EffectiveDrives {
            DriveChoice.effective(cli: cli, project: "wetterstation", settings: DriveSettings(perProject: ["wetterstation": entries]))
        }
        // an AI of its own in the project
        let agy = eff([.doku: "agy"], cli: withDoku)
        XCTAssertEqual(agy.config.effectiveDocument, .agy)
        XCTAssertEqual(agy.sources[.doku], .project)
        XCTAssertEqual(agy.deviatingRoles, [.doku])
        // bau-ki: the project's builder, even though all projects have an AI of their own for documenting
        let buildDrive = eff([.bauen: "codex", .doku: "bau-ki"], cli: withDoku)
        XCTAssertEqual(buildDrive.config.effectiveDocument, .codex)
        XCTAssertEqual(buildDrive.sources[.doku], .buildDrive)
        XCTAssertEqual(buildDrive.entries[.doku], "bau-ki")
        XCTAssertTrue(buildDrive.deviatingRoles.contains(.doku))
        // no entry and no choice for all projects: the project's builder
        let inherited = eff([.bauen: "codex"], cli: cli)
        XCTAssertEqual(inherited.config.effectiveDocument, .codex)
        XCTAssertEqual(inherited.sources[.doku], .buildDrive)
        XCTAssertFalse(inherited.deviatingRoles.contains(.doku), "it only follows the builder")
        // no entry, a choice for all projects
        let global = eff([.bauen: "codex"], cli: withDoku)
        XCTAssertEqual(global.config.effectiveDocument, .claude)
        XCTAssertEqual(global.sources[.doku], .global)
        // Copilot never documents – entered for the project it is invalid, never replaced silently
        let copilot = eff([.doku: "copilot"], cli: withDoku)
        XCTAssertEqual(copilot.sources[.doku], .invalid(stored: "copilot"))
        XCTAssertEqual(copilot.problem(.doku), "Für Dokumentieren ist in wetterstation eine KI eingetragen, die hier nicht geht („copilot“).")
        XCTAssertEqual(copilot.config.effectiveDocument, .claude, "config keeps the AI for all projects")
        // the project's builder is Copilot and there is no choice for documenting: said, inherited case
        let copilotBuilds = eff([.bauen: "copilot"], cli: cli)
        XCTAssertEqual(copilotBuilds.config.effectiveDocument, .copilot)
        XCTAssertEqual(copilotBuilds.documentProblem, DriveRules.documentProblem(.copilot))
        XCTAssertNil(eff([.bauen: "copilot", .doku: "codex"], cli: cli).documentProblem)
        // without a project: the choice for all projects, else the builder
        XCTAssertEqual(DriveChoice.effective(cli: withDoku, project: nil, settings: DriveSettings()).sources[.doku], .global)
        XCTAssertEqual(DriveChoice.effective(cli: cli, project: nil, settings: DriveSettings()).sources[.doku], .buildDrive)
    }

    func testDriveSettingsReadTolerantly() {
        let raw: [String: Any] = ["w": ["bauen": "codex", "zaubern": "x", "planen": 7], "leer": [String: Any](), "x": "y"]
        XCTAssertEqual(DriveSettings(raw: raw).perProject, ["w": [.bauen: "codex"]])
    }

    // MARK: guard against call sites that read `organization.cli` directly

    /// Every AI of a role comes from `TaskPool.drives(project:)`. Only showing and setting the value for all projects
    /// reads `cli` itself. The table is the number of such spots per file; a new one makes this test fail. RF-78 lowered
    /// `rb` to the spots in `drivesCommand` (setting the AIs for all projects), RF-81 the
    /// cockpit to none, RF-82 the app to the spots that show or set the value for all projects
    /// (the settings and the store's functions that set them).
    func testNoNewCallSiteReadsTheDriveFromCLIDirectly() throws {
        let allowed: [String: Int] = [
            "Sources/rb/WorkflowCommands.swift": 5,
            "App/Mac/SettingsView.swift": 10,
            "App/Mac/RelayboxStore.swift": 3,
        ]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let names = ["develop", "plan", "review", "design", "document", "effectiveReview", "effectiveDesign", "effectiveDocument"]
        var found: [String: Int] = [:]
        var looked = 0
        for folder in ["Sources/rb", "App/Mac", "Sources/RelayboxDienst"] {
            let dir = root.appendingPathComponent(folder)
            guard let files = FileManager.default.enumerator(atPath: dir.path) else { continue }
            for case let file as String in files where file.hasSuffix(".swift") {
                let text = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
                looked += 1
                let count = Self.occurrences(in: text, names: names)
                if count > 0 { found[folder + "/" + file] = count }
            }
        }
        XCTAssertGreaterThan(looked, 0, "the sources of rb were not found at \(root.path)")
        for (file, count) in found.sorted(by: { $0.key < $1.key }) {
            let limit = allowed[file] ?? 0
            XCTAssertLessThanOrEqual(count, limit, "\(file): \(count) spots read the AI of a role from `cli` directly "
                + "(allowed \(limit)) – ask TaskPool.drives(project:) instead")
            XCTAssertGreaterThanOrEqual(count, limit, "\(file): only \(count) spots left – lower the table to \(count)")
        }
        for (file, limit) in allowed where found[file] == nil {
            XCTAssertEqual(limit, 0, "\(file): no spot left – remove it from the table")
        }
    }

    /// `.cli.<name>` not followed by a letter, digit or `_` (so `.cli.reviewMayRunCommands` doesn't count).
    static func occurrences(in text: String, names: [String]) -> Int {
        var count = 0
        for name in names {
            let needle = ".cli." + name
            var rest = text[...]
            while let range = rest.range(of: needle) {
                let next = rest[range.upperBound...].first
                if !(next.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false) { count += 1 }
                rest = rest[range.upperBound...]
            }
        }
        return count
    }

    func testOccurrenceCounting() {
        XCTAssertEqual(Self.occurrences(in: "org.cli.develop org.cli.reviewMayRunCommands $0.cli.review = x; a.cli.effectiveReview(",
                                        names: ["develop", "review", "effectiveReview"]), 3)
    }

    // MARK: ModelSuggestions (RF-83)

    func testSuggestionsUsedNamesFirstThenShortNames() {
        let settings = ModelSettings(
            global: [.planen: ["claude": "fable"], .bauen: ["claude": "claude-opus-5-5", "codex": "gpt-x"]],
            perProject: ["zebra": [.bauen: ["claude": "eigen-z"]], "anton": [.pruefen: ["claude": "eigen-a"], .bauen: ["claude": ""]]])
        // roles in their order (bauen before planen), then projects by name, then the short names – fable only once
        XCTAssertEqual(ModelSuggestions.list(for: "claude", settings: settings),
                       ["claude-opus-5-5", "fable", "eigen-a", "eigen-z", "opus", "sonnet", "haiku"])
        XCTAssertEqual(ModelSuggestions.list(for: "codex", settings: settings), ["gpt-x"])
    }

    func testSuggestionsWithoutUsedNames() {
        XCTAssertEqual(ModelSuggestions.list(for: "codex", settings: ModelSettings()), [], "nothing built in for codex")
        XCTAssertEqual(ModelSuggestions.list(for: "agy", settings: ModelSettings()), [])
        XCTAssertEqual(ModelSuggestions.list(for: "copilot", settings: ModelSettings()), [])
        XCTAssertEqual(ModelSuggestions.list(for: "claude", settings: ModelSettings()), ["fable", "opus", "sonnet", "haiku"])
        XCTAssertEqual(ModelSuggestions.list(for: "claude-design", settings: ModelSettings()), ["fable", "opus", "sonnet", "haiku"])
        XCTAssertEqual(ModelSuggestions.list(for: "unbekannt", settings: ModelSettings()), [])
    }

    func testSuggestionsLeaveOutBrokenNamesAndStopAtTwelve() {
        var many: [String: [DriveRole: [String: String]]] = [:]
        for i in 0..<20 { many[String(format: "p%02d", i)] = [.bauen: ["codex": "m\(i)"]] }
        let settings = ModelSettings(global: [.bauen: ["codex": "-x"], .planen: ["codex": "a b"], .pruefen: ["codex": " m0 "]],
                                     perProject: many)
        let list = ModelSuggestions.list(for: "codex", settings: settings)
        XCTAssertEqual(list.count, ModelSuggestions.limit)
        XCTAssertEqual(Set(list).count, list.count, "no duplicates")
        XCTAssertFalse(list.contains("-x"))
        XCTAssertFalse(list.contains("a b"))
        XCTAssertEqual(list.first, "m0", "the trimmed name of all projects comes first, its project twin not again")
        XCTAssertEqual(Array(list.prefix(3)), ["m0", "m1", "m2"])
    }

    func testSuggestionsShareClaudeAndClaudeDesign() {
        let settings = ModelSettings(global: [.design: ["claude-design": "design-modell"], .bauen: ["claude": "opus"]])
        XCTAssertEqual(ModelSuggestions.list(for: "claude", settings: settings).prefix(2), ["opus", "design-modell"])
        XCTAssertEqual(ModelSuggestions.list(for: "claude-design", settings: settings).prefix(2), ["opus", "design-modell"])
    }

    func testSuggestionHints() {
        XCTAssertEqual(ModelSuggestions.hint(for: "claude"), "Auch volle Modellnamen gehen.")
        XCTAssertEqual(ModelSuggestions.hint(for: "claude-design"), "Auch volle Modellnamen gehen.")
        XCTAssertEqual(ModelSuggestions.hint(for: "codex"), "Modellnamen stehen in der Hilfe von Codex.")
        XCTAssertEqual(ModelSuggestions.hint(for: "agy"),
                       "Alle Modelle zeigt: agy models – mit einem Claude- oder GPT-Modell zählt agy bei der Kreuz-Prüfung auch als dieser Hersteller.")
        XCTAssertEqual(ModelSuggestions.hint(for: "copilot"), "Modellnamen zeigt: copilot help")
        XCTAssertNil(ModelSuggestions.hint(for: "unbekannt"))
    }

    func testAgyListIsFilteredAndOnlyShown() {
        XCTAssertEqual(ModelSuggestions.agyListLines(exitCode: 0, stdout: "\n\u{1B}[31mgemini-x\u{1B}[0m\r\nmodell-2\n\n"),
                       [" [31mgemini-x [0m", "modell-2"])
        XCTAssertNil(ModelSuggestions.agyListLines(exitCode: 1, stdout: "Fehler"))
        XCTAssertNil(ModelSuggestions.agyListLines(exitCode: 0, stdout: " \n\n"))
        XCTAssertNil(ModelSuggestions.agyListLines(exitCode: 0, stdout: "a", timedOut: true))
    }
}
