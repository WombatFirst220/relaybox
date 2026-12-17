import XCTest
@testable import RelayboxCore

final class CLIArgumentsTests: XCTestCase {
    func testOptionValue() {
        XCTAssertEqual(try CLIArguments.optionValue("--projekte", in: ["/p", "--projekte", "~/code"], what: "der Ordner").get(), "~/code")
        XCTAssertNil(try CLIArguments.optionValue("--projekte", in: ["/p"], what: "der Ordner").get())
        XCTAssertNil(try CLIArguments.optionValue("--projekte", in: ["/p", "--", "--projekte", "x"], what: "der Ordner").get())
        for bad in [["/p", "--projekte"], ["--projekte", "--help"]] {
            XCTAssertThrowsError(try CLIArguments.optionValue("--projekte", in: bad, what: "der Ordner").get()) { error in
                XCTAssertEqual((error as? UsageError)?.message, "Nach --projekte fehlt der Ordner.")
            }
        }
        XCTAssertEqual(CLICommands.find("pool")?.valueOptions, ["--projekte"])
    }

    func testProjectFirstHintNamesTheMeantCall() {
        XCTAssertEqual(CLIArguments.projectFirstHint(typed: ["WETTER", "ideen"], project: "wetterstation"),
                       "„rb WETTER ideen“ gibt es so nicht. Meintest du: rb -p wetterstation ideen")
        // words that need it are quoted, so the call can be copied as it is
        XCTAssertEqual(CLIArguments.projectFirstHint(typed: ["wetter", "neu", "Regen messen", "--bug"], project: "wetterstation"),
                       "„rb wetter neu Regen messen --bug“ gibt es so nicht. Meintest du: rb -p wetterstation neu 'Regen messen' --bug")
    }

    private func error<T>(_ result: Result<T, UsageError>) -> String? {
        if case .failure(let e) = result { return e.message }
        return nil
    }

    func testDriveFlagAbsentIsNil() throws {
        XCTAssertNil(try CLIArguments.driveFlag("--mit", in: ["V-3"]).get())
        XCTAssertNil(try CLIArguments.driveFlag("--mit", in: []).get())
        XCTAssertNil(try CLIArguments.driveFlag("--entwickelt-mit", in: ["--mit", "codex"]).get())
    }

    func testDriveFlagKnownNamesAndAliases() throws {
        XCTAssertEqual(try CLIArguments.driveFlag("--mit", in: ["V-3", "--mit", "codex"]).get(), .codex)
        XCTAssertEqual(try CLIArguments.driveFlag("--mit", in: ["--mit", "gpt", "V-3"]).get(), .codex)
        XCTAssertEqual(try CLIArguments.driveFlag("--mit", in: ["--mit", "Gemini"]).get(), .agy)
        XCTAssertEqual(try CLIArguments.driveFlag("--entwickelt-mit", in: ["--entwickelt-mit", "claude"]).get(), .claude)
        XCTAssertEqual(try CLIArguments.driveFlag("--mit", in: ["--mit", "copilot"]).get(), .copilot)
    }

    func testDriveFlagWithoutValue() {
        XCTAssertEqual(error(CLIArguments.driveFlag("--mit", in: ["V-3", "--mit"])),
                       "Nach --mit fehlt die KI. Erlaubt: claude, codex, agy, copilot.")
        // the next word is another option, not a name
        XCTAssertEqual(error(CLIArguments.driveFlag("--mit", in: ["--mit", "--auto", "V-3"])),
                       "Nach --mit fehlt die KI. Erlaubt: claude, codex, agy, copilot.")
        XCTAssertEqual(error(CLIArguments.driveFlag("--entwickelt-mit", in: ["--entwickelt-mit"])),
                       "Nach --entwickelt-mit fehlt die KI. Erlaubt: claude, codex, agy, copilot.")
    }

    func testDriveFlagUnknownValue() {
        XCTAssertEqual(error(CLIArguments.driveFlag("--mit", in: ["--mit", "quatsch", "V-99"])),
                       "Unbekannte KI „quatsch“ bei --mit. Erlaubt: claude, codex, agy, copilot.")
        XCTAssertEqual(error(CLIArguments.driveFlag("--entwickelt-mit", in: ["--entwickelt-mit", "V-3"])),
                       "Unbekannte KI „V-3“ bei --entwickelt-mit. Erlaubt: claude, codex, agy, copilot.")
    }

    func testTitleAndDetails() throws {
        let plain = try CLIArguments.titleAndDetails(["A"]).get()
        XCTAssertEqual(plain.title, "A")
        XCTAssertEqual(plain.details, "")
        let both = try CLIArguments.titleAndDetails(["Neue", "Idee", "-d", "B"]).get()
        XCTAssertEqual(both.title, "Neue Idee")
        XCTAssertEqual(both.details, "B")
        XCTAssertEqual(try CLIArguments.titleAndDetails(["--details", "B", "Titel"]).get().title, "Titel")
        // a description may start with a dash
        XCTAssertEqual(try CLIArguments.titleAndDetails(["A", "-d", "- Punkt"]).get().details, "- Punkt")
    }

    func testDetailsFlagWithoutText() {
        XCTAssertEqual(error(CLIArguments.titleAndDetails(["-d"])),
                       "Nach -d fehlt der Beschreibungstext, z. B.: rb neu \"Titel\" -d \"Text\"")
        XCTAssertEqual(error(CLIArguments.titleAndDetails(["Titel", "--details"])),
                       "Nach --details fehlt der Beschreibungstext, z. B.: rb neu \"Titel\" -d \"Text\"")
    }

    func testMissingProjectName() {
        XCTAssertEqual(CLIArguments.missingProjectName(after: "-p").message,
                       "Nach -p fehlt der Projektname, z. B.: rb -p <Projekt> ideen")
    }

    // MARK: - Options (rb <Befehl> --help, unknown options, --)

    private func command(_ word: String) throws -> CLICommand {
        try XCTUnwrap(CLICommands.find(word))
    }

    private func check(_ args: [String], _ word: String) throws -> Result<CLIArguments.OptionCheck, UsageError> {
        CLIArguments.checkOptions(args, for: try command(word), typed: word)
    }

    func testHelpAnywhereBeforeSeparator() throws {
        XCTAssertEqual(try check(["--help"], "neu").get(), .help)
        XCTAssertEqual(try check(["Titel", "-h"], "neu").get(), .help)
        XCTAssertEqual(try check(["wetter", "--help"], "sync").get(), .help)
        XCTAssertEqual(try check(["--help"], "status").get(), .help)
        XCTAssertEqual(try check(["setzen", "x", "--help"], "pool").get(), .help)
        // help wins over an unknown option next to it
        XCTAssertEqual(try check(["--bugg", "--help"], "neu").get(), .help)
        // after -- it's text; as the value of -d it's the description
        XCTAssertEqual(try check(["--", "--help"], "neu").get(), .proceed)
        XCTAssertEqual(try check(["Titel", "-d", "--help"], "neu").get(), .proceed)
    }

    func testUnknownOptionIsRejected() throws {
        XCTAssertEqual(error(try check(["--bugg", "x"], "neu")),
                       "Unbekannte Option „--bugg“ für rb neu. Hilfe: rb neu --help")
        XCTAssertEqual(error(try check(["V-3", "--auto"], "show")),
                       "Unbekannte Option „--auto“ für rb show. Hilfe: rb show --help")
        // the word the user typed is named, not the main word
        XCTAssertEqual(error(try check(["-x"], "idee")),
                       "Unbekannte Option „-x“ für rb idee. Hilfe: rb idee --help")
        XCTAssertEqual(error(try check(["--alle"], "status")),
                       "Unbekannte Option „--alle“ für rb status. Hilfe: rb status --help")
        XCTAssertEqual(error(try check(["setzen", "/x", "--ordner", "/y"], "pool")),
                       "Unbekannte Option „--ordner“ für rb pool. Hilfe: rb pool --help")
    }

    func testKnownOptionsPass() throws {
        XCTAssertEqual(try check(["Titel", "-d", "Text", "--bug"], "neu").get(), .proceed)
        XCTAssertEqual(try check(["setzen", "/x", "--projekte", "/y"], "pool").get(), .proceed)
        XCTAssertEqual(try check(["--details", "Text", "Titel"], "bug").get(), .proceed)
        XCTAssertEqual(try check(["laden"], "pool").get(), .proceed)
        XCTAssertEqual(try check(["V-3", "--auto", "--mit", "codex", "--entwickelt-mit", "claude"], "pruefen").get(), .proceed)
        XCTAssertEqual(try check(["--alle"], "ideen").get(), .proceed)
        XCTAssertEqual(try check(["-a"], "park").get(), .proceed)
        XCTAssertEqual(try check(["demo", "-y"], "archivieren").get(), .proceed)
        XCTAssertEqual(try check(["\"Logo\"", "--mit", "agy"], "bild").get(), .proceed)
        // a description starting with an option-like word is the value of -d, not an option
        XCTAssertEqual(try check(["Titel", "-d", "-x als Kurzform"], "neu").get(), .proceed)
    }

    func testDashWordsThatAreText() throws {
        XCTAssertFalse(CLIArguments.looksLikeOption("-"))
        XCTAssertFalse(CLIArguments.looksLikeOption("–"))
        XCTAssertFalse(CLIArguments.looksLikeOption("-10"))
        XCTAssertFalse(CLIArguments.looksLikeOption("--"))
        XCTAssertFalse(CLIArguments.looksLikeOption("--1"))
        XCTAssertTrue(CLIArguments.looksLikeOption("-x"))
        XCTAssertTrue(CLIArguments.looksLikeOption("--wort"))
        // a quoted text of several words is never an option, even with a dash in front
        XCTAssertFalse(CLIArguments.looksLikeOption("-x als Kurzform"))
        XCTAssertFalse(CLIArguments.looksLikeOption("-Fehler beim Login"))
        XCTAssertEqual(try check(["-Fehler beim Login"], "neu").get(), .proceed)
        XCTAssertEqual(try CLIArguments.titleAndDetails(["-Fehler beim Login"]).get().title, "-Fehler beim Login")
        XCTAssertEqual(try check(["-Logo in Blau, rund"], "bild").get(), .proceed)
        XCTAssertEqual(CLIArguments.positionals(["-Logo in Blau, rund"], valueOptions: ["--mit"]), ["-Logo in Blau, rund"])
        XCTAssertEqual(try check(["Export", "-", "CSV"], "neu").get(), .proceed)
        XCTAssertEqual(try check(["-10", "Grad"], "neu").get(), .proceed)
        XCTAssertEqual(try CLIArguments.titleAndDetails(["Export", "-", "CSV"]).get().title, "Export - CSV")
        XCTAssertEqual(try CLIArguments.titleAndDetails(["-10", "Grad"]).get().title, "-10 Grad")
    }

    func testSeparatorEndsOptions() throws {
        XCTAssertEqual(try check(["--", "-x als Kurzform"], "neu").get(), .proceed)
        XCTAssertEqual(try CLIArguments.titleAndDetails(["--", "-x als Kurzform"]).get().title, "-x als Kurzform")
        XCTAssertEqual(try CLIArguments.titleAndDetails(["--", "--help"]).get().title, "--help")
        // --bug and -d count before --, after it they are title words
        let mixed = try CLIArguments.titleAndDetails(["--bug", "-d", "Text", "--", "--bug", "-d"]).get()
        XCTAssertEqual(mixed.title, "--bug -d")
        XCTAssertEqual(mixed.details, "Text")
        XCTAssertTrue(CLIArguments.has("--bug", in: ["--bug", "--", "x"]))
        XCTAssertFalse(CLIArguments.has("--bug", in: ["--", "--bug"]))
        XCTAssertEqual(CLIArguments.positionals(["--mit", "agy", "Logo", "-", "rot", "--", "-x"], valueOptions: ["--mit"]),
                       ["Logo", "-", "rot", "-x"])
        XCTAssertEqual(CLIArguments.positionals(["--auto", "V-3"]), ["V-3"])
        // what the app passes for „Bild erzeugen …“: `rb bild -- <Text>` – the text is never read as an option
        XCTAssertEqual(try check(["--", "--help"], "bild").get(), .proceed)
        XCTAssertEqual(try check(["--", "-Logo"], "bild").get(), .proceed)
        XCTAssertNil(try CLIArguments.driveFlag("--mit", in: ["--", "--mit", "Farbe"]).get())
        XCTAssertEqual(CLIArguments.positionals(["--", "--mit", "Farbe"], valueOptions: ["--mit"]), ["--mit", "Farbe"])
    }

    func testProjectOptionIsTakenOut() throws {
        let split = try CLIArguments.splitProjectOption(["-p", "demo", "neu", "Titel"]).get()
        XCTAssertEqual(split.project, "demo")
        XCTAssertEqual(split.rest, ["neu", "Titel"])
        let afterSeparator = try CLIArguments.splitProjectOption(["neu", "--", "-p", "x"]).get()
        XCTAssertNil(afterSeparator.project)
        XCTAssertEqual(afterSeparator.rest, ["neu", "--", "-p", "x"])
        XCTAssertEqual(error(CLIArguments.splitProjectOption(["ideen", "--projekt"])),
                       "Nach --projekt fehlt der Projektname, z. B.: rb -p <Projekt> ideen")
    }

    func testEveryCommandHasUsage() {
        var seen: Set<String> = []
        for c in CLICommands.all {
            XCTAssertFalse(c.usage.isEmpty, c.name)
            XCTAssertFalse(c.summary.isEmpty, c.name)
            for line in c.usage { XCTAssertTrue(line.hasPrefix("rb "), line) }
            for w in c.words {
                XCTAssertTrue(seen.insert(w).inserted, "Wort doppelt: \(w)")
                XCTAssertEqual(w, w.lowercased())
            }
        }
        XCTAssertEqual(CLICommands.find("Prüfen")?.name, "pruefen")
        XCTAssertEqual(CLICommands.find("codex")?.name, "claude")
        XCTAssertNil(CLICommands.find("wetterstation"))
    }

    func testCockpitCommandLineRunsOnlyKnownWords() {
        for w in ["status", "Neu", "prüfen", "hilfe", "help", "version", "pool", "install", "-p", "--version"] {
            XCTAssertTrue(CLICommands.runsFromCockpit(w), w)
        }
        for w in ["xyz", "wetterstation", "stauts", ""] {
            XCTAssertFalse(CLICommands.runsFromCockpit(w), w)
        }
    }

    // MARK: - rb hilfe

    func testHelpNamesEveryCommandAndOption() {
        let text = CLIHelp.body
        for needed in ["-p, --projekt", "--mit", "--entwickelt-mit", "rb start", "projekt entfernen", "antriebe setzen",
                       "--version", "rb <Befehl> --help", "pruef-befehle", "rb install"] {
            XCTAssertTrue(text.contains(needed), needed)
        }
        for gone in ["refs/relaybox", "Multi-Machine", "erledigt"] {
            XCTAssertFalse(text.contains(gone), gone)
            XCTAssertFalse(CLIHelp.subtitle.contains(gone), gone)
        }
    }

    func testHelpAndUsageNameRbPoolLaden() {
        XCTAssertTrue(CLIHelp.body.contains("rb pool laden                  Dateien laden lassen, die nur online liegen"))
        XCTAssertTrue(CLICommands.find("pool")?.usage.contains("rb pool laden") == true)
    }

    func testHelpFitsHundredColumns() {
        let header = "  \(CLIHelp.title(version: "10.10.10"))  ·  \(CLIHelp.subtitle)"
        XCTAssertLessThanOrEqual(header.count, 100)
        for line in CLIHelp.body.split(separator: "\n") {
            XCTAssertLessThanOrEqual(line.count, 100, String(line))
        }
    }

    func testHelpSectionTitles() {
        let titles = CLIHelp.body.split(separator: "\n").map(String.init).filter(CLIHelp.isSectionTitle)
        XCTAssertEqual(titles.map { $0.trimmingCharacters(in: .whitespaces) },
                       ["EINSTIEG", "STAND ZWISCHEN RECHNERN (ohne Rechner-Kopplung)", "PROJEKT-BACKLOG", "KI-ARBEIT & QUALITÄT",
                        "EINRICHTUNG", "ARCHIV (braucht gh, die GitHub CLI)", "OPTIONEN"])
    }

    /// Every command word in the help is one rb knows (no help line for something that doesn't exist).
    func testHelpOnlyNamesExistingCommands() {
        for line in CLIHelp.body.split(separator: "\n") {
            // only the command column (up to where the explanations start)
            let words = line.prefix(35).split(separator: " ")
            guard words.first == "rb", words.count > 1 else { continue }
            let word = String(words[1])
            if word.hasPrefix("-") || word.hasPrefix("<") || word.hasPrefix("\"") { continue }
            for part in word.split(separator: "|") {
                XCTAssertNotNil(CLICommands.find(String(part)), String(line))
            }
        }
    }

    // MARK: - rb sync / rb park: which projects

    private func scope(_ args: [String], p: String? = nil, folder: String? = nil) throws -> (project: String?, scopedByFolder: Bool) {
        try CLIArguments.syncScope(args, explicitProject: p, folderProject: folder).get()
    }

    func testSyncScope() throws {
        // --alle / -a: all, also in a project folder and with a -p the cockpit put in front
        XCTAssertNil(try scope(["--alle"], folder: "rezeptbuch").project)
        XCTAssertNil(try scope(["-a"], p: "rezeptbuch").project)
        XCTAssertFalse(try scope(["--alle"], folder: "rezeptbuch").scopedByFolder)
        // nothing given: the folder's project, with the hint
        let folder = try scope([], folder: "rezeptbuch")
        XCTAssertEqual(folder.project, "rezeptbuch")
        XCTAssertTrue(folder.scopedByFolder)
        // outside a project: all, no hint
        let outside = try scope([])
        XCTAssertNil(outside.project)
        XCTAssertFalse(outside.scopedByFolder)
        // named or -p: that one, no hint
        XCTAssertEqual(try scope(["wetter"], folder: "rezeptbuch").project, "wetter")
        XCTAssertFalse(try scope(["wetter"], folder: "rezeptbuch").scopedByFolder)
        XCTAssertEqual(try scope([], p: "wetterstation").project, "wetterstation")
        XCTAssertFalse(try scope([], p: "wetterstation").scopedByFolder)
        // a name and --alle together
        XCTAssertEqual(error(CLIArguments.syncScope(["wetter", "--alle"], explicitProject: nil, folderProject: nil)),
                       "Entweder ein Projekt nennen oder --alle.")
    }
}
