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

    // MARK: - --modell (RF-78)

    func testModelFlag() throws {
        XCTAssertNil(try CLIArguments.modelFlag("--modell", in: ["V-1"]).get())
        XCTAssertEqual(try CLIArguments.modelFlag("--modell", in: ["V-1", "--modell", "opus"]).get()?.value, "opus")
        XCTAssertEqual(try CLIArguments.modelFlag("--modell", in: ["--modell", "anbieter/modell-1", "V-1"]).get()?.value,
                       "anbieter/modell-1")
        XCTAssertEqual(error(CLIArguments.modelFlag("--modell", in: ["V-1", "--modell"])), "Nach --modell fehlt der Modellname.")
        XCTAssertEqual(error(CLIArguments.modelFlag("--modell", in: ["--modell", "--auto"])), "Nach --modell fehlt der Modellname.")
        XCTAssertEqual(error(CLIArguments.modelFlag("--modell", in: ["--modell", "a;b"])), ModelName.problem("a;b"))
        // after `--` it is text
        XCTAssertNil(try CLIArguments.modelFlag("--modell", in: ["--", "--modell", "x"]).get())
    }

    func testModelIsAValueOptionOfEveryStartCommand() throws {
        for word in ["start", "claude", "codex", "agy", "copilot", "vorschlagen", "ausarbeiten", "pruefen", "design", "bild", "release"] {
            let command = try XCTUnwrap(CLICommands.find(word), word)
            XCTAssertTrue(command.valueOptions.contains("--modell"), word)
            XCTAssertEqual(try CLIArguments.checkOptions(["V-1", "--modell", "opus"], for: command, typed: word).get(), .proceed, word)
            XCTAssertTrue(command.usage.joined().contains("--modell <Modell>"), word)
        }
        // the value isn't taken as the item
        XCTAssertEqual(CLIArguments.positionals(["--modell", "x", "V-1"], valueOptions: ["--modell"]), ["V-1"])
        XCTAssertNotNil(CLIHelp.body.range(of: "--modell <Modell>              Modell nur für diesen Aufruf"))
    }

    func testDrivesCommandForms() throws {
        let drives = try XCTUnwrap(CLICommands.find("antriebe"))
        XCTAssertEqual(try CLIArguments.checkOptions(["modell", "bauen", "opus", "--ki", "codex"], for: drives, typed: "antriebe").get(),
                       .proceed)
        XCTAssertEqual(CLIArguments.positionals(["modell", "bauen", "--ki", "codex", "opus"], valueOptions: ["--ki"]),
                       ["modell", "bauen", "opus"])
        // -p is taken out before the command sees its words
        let split = try CLIArguments.splitProjectOption(["antriebe", "setzen", "bauen", "codex", "-p", "wetterstation"]).get()
        XCTAssertEqual(split.project, "wetterstation")
        XCTAssertEqual(split.rest, ["antriebe", "setzen", "bauen", "codex"])
        XCTAssertEqual(try CLIArguments.splitProjectOption(["antriebe", "-p", "wetterstation"]).get().rest, ["antriebe"])
        XCTAssertTrue(drives.usage.contains("rb antriebe modell <Rolle> <Modell|standard|wie-alle> [--ki <KI>] [-p <Projekt>]"))
        for needed in ["rb antriebe setzen <Rolle> <KI>", "rb antriebe modell <Rolle> <Modell>", "doku: claude|codex|agy|bau-ki"] {
            XCTAssertTrue(CLIHelp.body.contains(needed), needed)
        }
    }

    func testDrivesModelSuggestionsSubcommand() throws {
        let drives = try XCTUnwrap(CLICommands.find("antriebe"))
        XCTAssertEqual(try CLIArguments.checkOptions(["modelle", "agy"], for: drives, typed: "antriebe").get(), .proceed)
        XCTAssertEqual(try CLIArguments.checkOptions(["modelle"], for: drives, typed: "antriebe").get(), .proceed)
        XCTAssertEqual(CLIArguments.positionals(["modelle", "agy"], valueOptions: ["--ki"]), ["modelle", "agy"])
        XCTAssertTrue(drives.usage.contains("rb antriebe modelle [claude|codex|agy|copilot|claude-design]"))
        XCTAssertTrue(CLIHelp.body.contains("rb antriebe modelle [<KI>]     Vorschläge für Modellnamen je KI"))
    }

    // MARK: - rb design / rb bild: the design AI

    func testDesignFlagNamesAndAliases() throws {
        XCTAssertNil(try CLIArguments.designFlag("--mit", in: ["V-3"]).get())
        XCTAssertNil(try CLIArguments.designFlag("--mit", in: ["--", "--mit", "codex"]).get())
        XCTAssertEqual(try CLIArguments.designFlag("--mit", in: ["V-3", "--mit", "claude-design"]).get(), .claudeDesign)
        XCTAssertEqual(try CLIArguments.designFlag("--mit", in: ["--mit", "ClaudeDesign", "Logo"]).get(), .claudeDesign)
        XCTAssertEqual(try CLIArguments.designFlag("--mit", in: ["--mit", "gpt"]).get(), .codex)
        XCTAssertEqual(try CLIArguments.designFlag("--mit", in: ["--mit", "gemini"]).get(), .agy)
        XCTAssertEqual(try check(["\"Logo\"", "--mit", "claude-design"], "bild").get(), .proceed)
        XCTAssertEqual(try check(["V-3", "--mit", "claude-design"], "design").get(), .proceed)
    }

    func testDesignFlagErrors() {
        let rule = "Erlaubt: codex (GPT), agy (Gemini) oder claude-design (Claude Design)."
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["V-3", "--mit", "claude"])),
                       "Design-Regel: Claude Code ist für Design und Bilder gesperrt. \(rule)")
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["--mit", "claude-code", "V-3"])),
                       "Design-Regel: Claude Code ist für Design und Bilder gesperrt. \(rule)")
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["--mit", "copilot"])),
                       "Design-Regel: GitHub Copilot ist für Design und Bilder gesperrt. \(rule)")
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["--mit", "figma"])),
                       "Unbekannte Design-KI „figma“. Erlaubt: codex, agy, claude-design.")
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["V-3", "--mit"])),
                       "Nach --mit fehlt die Design-KI. Erlaubt: codex, agy, claude-design.")
        XCTAssertEqual(error(CLIArguments.designFlag("--mit", in: ["--mit", "--x"])),
                       "Nach --mit fehlt die Design-KI. Erlaubt: codex, agy, claude-design.")
    }

    func testHelpAndUsageNameClaudeDesign() {
        XCTAssertTrue(CLIHelp.body.contains("rb design <V-Nr>               UI-Entwurf erstellen (codex, agy oder claude-design)"))
        XCTAssertTrue(CLIHelp.body.contains("rb bild \"Beschreibung\"         Bild/Asset erstellen (codex, agy oder claude-design)"))
        XCTAssertTrue(CLIHelp.body.contains("design und bild: codex|agy|claude-design"))
        XCTAssertFalse(CLIHelp.body.contains("nur codex"))
        XCTAssertEqual(CLICommands.find("design")?.usage, ["rb design <V-Nr> [--mit codex|agy|claude-design] [--modell <Modell>]"])
        XCTAssertEqual(CLICommands.find("bild")?.usage, ["rb bild \"Beschreibung\" [--mit codex|agy|claude-design] [--modell <Modell>]"])
        XCTAssertTrue(CLICommands.find("antriebe")?.usage.contains("rb antriebe setzen design codex|agy|claude-design [-p <Projekt>]") == true)
    }

    func testDesignBriefs() {
        let subject = DesignDrive.subject(tag: "V-3", title: "Startseite", details: "Wetterwerte groß")
        XCTAssertEqual(subject, "V-3: Startseite (Wetterwerte groß)")
        XCTAssertEqual(DesignDrive.subject(tag: "V-3", title: "Startseite", details: " \n"), "V-3: Startseite")
        let claude = DesignDrive.claudeDesign.brief(for: subject)
        XCTAssertEqual(claude, "UI-Entwurf für V-3: Startseite (Wetterwerte groß) – im Stil dieses Projekts, zwei bis drei Varianten. "
                       + "Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt.")
        XCTAssertEqual(DesignDrive.claudeDesign.firstPrompt(brief: claude), "/design " + claude)
        // codex and agy keep their text, without the sentence
        for drive in [DesignDrive.codex, .agy] {
            XCTAssertEqual(drive.brief(for: subject),
                           "Erstelle einen klaren, modernen UI-Entwurf für V-3: Startseite (Wetterwerte groß) im Stil dieses Projekts.")
            XCTAssertFalse(drive.brief(for: subject).contains("entwirf nichts selbst"))
            XCTAssertEqual(drive.imageBrief("Logo"), "Erstelle das folgende Bild/Asset und lege es sauber im Projekt ab: Logo")
            XCTAssertFalse(drive.imageBrief("Logo").contains("entwirf nichts selbst"))
        }
        XCTAssertEqual(DesignDrive.claudeDesign.imageBrief("Logo in Blau"),
                       "Logo in Blau. Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt.")
        XCTAssertEqual(DesignDrive.claudeDesign.imageBrief("Ein Logo!"),
                       "Ein Logo! Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt.")
        XCTAssertTrue(DesignDrive.claudeDesign.imageBrief("Logo").hasSuffix("sag, was fehlt."))
    }

    func testClaudeDesignCheckSentences() {
        let claudeAi = #"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty"}"#
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.349 (Claude Code)", statusOutput: claudeAi, environment: [:]), .ready)
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.200 (Claude Code)", statusOutput: claudeAi, environment: [:]),
                       .blocked("Claude Design braucht Claude Code 2.1.265 oder neuer (installiert: 2.1.200). Aktualisieren: claude update"))
        XCTAssertEqual(ClaudeDesignCheck.versionProblem(""),
                       "Claude Design braucht Claude Code 2.1.265 oder neuer (installiert: Fassung nicht erkennbar). Aktualisieren: claude update")
        XCTAssertNil(ClaudeDesignCheck.versionProblem("2.1.265 (Claude Code)"))
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.349", statusOutput: #"{"loggedIn":true,"authMethod":"apiKey"}"#,
                                                  environment: [:]),
                       .blocked("Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier mit API-Schlüssel angemeldet."))
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.349", statusOutput: claudeAi, environment: ["ANTHROPIC_API_KEY": "x"]),
                       .blocked("Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier mit API-Schlüssel angemeldet."))
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.349", statusOutput: #"{"loggedIn":false}"#, environment: [:]),
                       .blocked("Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier nicht angemeldet. Anmelden: claude auth login"))
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.349", statusOutput: "", environment: [:]),
                       .unchecked("Die Anmeldeart von Claude Code ließ sich nicht prüfen. Entwirft Claude ohne /design, die Sitzung bitte beenden."))
        // the version is checked first
        XCTAssertEqual(ClaudeDesignCheck.evaluate(versionOutput: "2.1.0", statusOutput: "", environment: ["ANTHROPIC_API_KEY": "x"]),
                       .blocked("Claude Design braucht Claude Code 2.1.265 oder neuer (installiert: 2.1.0). Aktualisieren: claude update"))
        XCTAssertEqual(ClaudeDesignCheck.notInstalled, "Claude Code (`claude`) ist auf diesem Rechner nicht installiert.")
        XCTAssertEqual(ClaudeDesignCheck.needsClaudeCode, "Claude Design braucht Claude Code 2.1.265 oder neuer auf diesem Rechner.")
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
                        "RELAYBOX-DIENST (optional – baut freigegebene Vorhaben auf einem Server)",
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

    // MARK: - rb projekt backlog (RF-23a)

    private func backlog(_ args: [String], p: String? = nil) throws -> CLIArguments.BacklogCall {
        try CLIArguments.backlogCall(args, explicitProject: p).get()
    }

    func testBacklogCallModesAndProjects() throws {
        XCTAssertEqual(try backlog([]), CLIArguments.BacklogCall(project: nil, mode: .show))
        XCTAssertEqual(try backlog([], p: "demo"), CLIArguments.BacklogCall(project: "demo", mode: .show))
        XCTAssertEqual(try backlog(["wetterstation"]), CLIArguments.BacklogCall(project: "wetterstation", mode: .show))
        XCTAssertEqual(try backlog(["wetterstation", "gemeinsam"]), CLIArguments.BacklogCall(project: "wetterstation", mode: .shared))
        XCTAssertEqual(try backlog(["wetterstation", "Privat"]), CLIArguments.BacklogCall(project: "wetterstation", mode: .private))
        // with -p the mode alone is enough
        XCTAssertEqual(try backlog(["gemeinsam"], p: "demo"), CLIArguments.BacklogCall(project: "demo", mode: .shared))
        XCTAssertEqual(try backlog(["privat"], p: "demo"), CLIArguments.BacklogCall(project: "demo", mode: .private))
        // the flags
        XCTAssertEqual(try backlog(["demo", "gemeinsam", "--zweig", "team/backlog"]),
                       CLIArguments.BacklogCall(project: "demo", mode: .shared, branch: "team/backlog"))
        XCTAssertEqual(try backlog(["demo", "gemeinsam", "--wiederherstellen"]),
                       CLIArguments.BacklogCall(project: "demo", mode: .shared, restore: true))
        XCTAssertEqual(try backlog(["--neu-verbinden", "demo", "gemeinsam"]),
                       CLIArguments.BacklogCall(project: "demo", mode: .shared, reconnect: true))
    }

    func testBacklogCallNeverSwitchesWithoutANamedProject() {
        // switching needs a project named here or with -p – never the current folder's
        XCTAssertEqual(error(CLIArguments.backlogCall(["gemeinsam"], explicitProject: nil)),
                       "Für welches Projekt? rb projekt backlog <Projekt> gemeinsam")
        XCTAssertEqual(error(CLIArguments.backlogCall(["privat"], explicitProject: nil)),
                       "Für welches Projekt? rb projekt backlog <Projekt> privat")
    }

    func testBacklogCallErrors() {
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "teilen"], explicitProject: nil)),
                       "„teilen“ kenne ich hier nicht. Möglich: rb projekt backlog <Projekt> gemeinsam · rb projekt backlog <Projekt> privat")
        XCTAssertNotNil(error(CLIArguments.backlogCall(["demo", "gemeinsam", "noch"], explicitProject: nil)))
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "gemeinsam", "--zweig"], explicitProject: nil)),
                       "Nach --zweig fehlt der Name des Zweigs.")
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "privat", "--zweig", "x"], explicitProject: nil)),
                       "--zweig gibt es nur bei rb projekt backlog <Projekt> gemeinsam.")
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "--wiederherstellen"], explicitProject: nil)),
                       "--wiederherstellen gibt es nur bei rb projekt backlog <Projekt> gemeinsam.")
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "gemeinsam", "--wiederherstellen", "--neu-verbinden"],
                                                      explicitProject: nil)),
                       "Entweder --wiederherstellen oder --neu-verbinden, nicht beides.")
        XCTAssertEqual(error(CLIArguments.backlogCall(["demo", "gemeinsam", "--zweig", "x", "--neu-verbinden"],
                                                      explicitProject: nil)),
                       "--zweig gibt es nur beim Umstellen, nicht zusammen mit --neu-verbinden.")
    }

    func testProjectCommandKnowsTheBacklogSwitches() throws {
        let command = try XCTUnwrap(CLICommands.find("projekt"))
        for args in [["backlog", "demo", "gemeinsam", "--zweig", "x"], ["backlog", "demo", "gemeinsam", "--wiederherstellen"],
                     ["backlog", "demo", "gemeinsam", "--neu-verbinden"]] {
            XCTAssertEqual(try CLIArguments.checkOptions(args, for: command, typed: "projekt").get(), .proceed, "\(args)")
        }
        XCTAssertNotNil(error(CLIArguments.checkOptions(["backlog", "demo", "--force"], for: command, typed: "projekt")))
        for form in ["rb projekt backlog [Projekt]", "rb projekt backlog <Projekt> privat",
                     "rb projekt backlog <Projekt> gemeinsam [--zweig <Name>]",
                     "rb projekt backlog <Projekt> gemeinsam --wiederherstellen|--neu-verbinden"] {
            XCTAssertTrue(command.usage.contains(form), form)
        }
    }

    func testHelpNamesTheBacklogCommands() {
        for line in ["rb projekt backlog [Projekt]   Zeigt, wo das Backlog liegt",
                     "(privat im Pool | gemeinsam im Projekt-Repo)",
                     "rb projekt backlog <Projekt> gemeinsam",
                     "Backlog im Projekt-Repo führen – für alle, die daran arbeiten",
                     "rb projekt backlog <Projekt> privat",
                     "Backlog wieder nur im eigenen Pool führen"] {
            XCTAssertTrue(CLIHelp.body.contains(line), line)
        }
        // under EINRICHTUNG
        let body = CLIHelp.body
        let setup = try? XCTUnwrap(body.range(of: "  EINRICHTUNG"))
        let archive = try? XCTUnwrap(body.range(of: "  ARCHIV"))
        let backlog = body.range(of: "rb projekt backlog [Projekt]")
        if let setup, let archive, let backlog {
            XCTAssertTrue(setup.upperBound < backlog.lowerBound && backlog.upperBound < archive.lowerBound)
        } else {
            XCTFail("Abschnitte fehlen")
        }
    }

    // MARK: - carrying shared backlogs after a call (RF-23b)

    func testReadingCallsNeverCarry() {
        for args in [["ideen"], ["ideen", "--alle"], ["ls"], ["show", "V-3"], ["status"], ["st"], ["hilfe"], ["help"],
                     ["version"], ["--version"], ["archiv"], ["kriterium", "V-3"], ["antriebe"], ["antriebe", "modelle", "agy"],
                     ["projekt"], ["projekt", "backlog"], ["projekt", "backlog", "demo"], ["pool"], ["pool", "--details"],
                     ["rechner"], ["update"], ["neu", "--help"], ["fertig", "-h"]] {
            XCTAssertTrue(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertFalse(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
    }

    func testChangingCallsCarryAfterwards() {
        for args in [["neu", "Titel"], ["bug", "Absturz"], ["fertig", "V-3"], ["zuordnen", "V-1", "demo"],
                     ["kriterium", "V-3", "neu", "Text"], ["kriterium", "V-3", "ab", "1"], ["claude", "V-3"], ["start"],
                     ["pruefen", "V-3"], ["ausarbeiten", "V-3"], ["vorschlagen"], ["design", "V-2"], ["bild", "Logo"],
                     ["release"], ["antriebe", "setzen", "bauen", "codex"], ["archivieren", "demo"], ["reaktivieren", "demo"]] {
            XCTAssertFalse(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertTrue(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
    }

    func testCallsThatCarryThemselvesOrTouchNoItems() {
        // sync/park and the switches carry themselves; the settings of this machine change no items
        for args in [["sync"], ["park", "--alle"], ["projekt", "backlog", "demo", "gemeinsam"], ["projekt", "backlog", "demo", "privat"],
                     ["projekt", "backlog", "demo", "gemeinsam", "--wiederherstellen"], ["projekt", "add", "."],
                     ["pool", "setzen", "/x"], ["rechner", "neu"], ["install"]] {
            XCTAssertFalse(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertFalse(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
        // the cockpit and words that are no command
        for args in [[], ["wetterstation"], ["xyz", "neu"]] {
            XCTAssertFalse(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
    }

    // MARK: - rb doku (RF-92)

    private func doku(_ args: [String]) throws -> CLIArguments.DocCall {
        try CLIArguments.docCall(args).get()
    }

    private func dokuError(_ args: [String]) -> String? {
        if case .failure(let e) = CLIArguments.docCall(args) { return e.message }
        return nil
    }

    func testDocForms() throws {
        XCTAssertEqual(try doku([]), .overview)
        XCTAssertEqual(try doku(["V-12"]), .write(ref: "V-12", drive: nil, model: nil, fresh: false))
        XCTAssertEqual(try doku(["V-12", "--mit", "agy", "--modell", "sonnet", "--neu"]),
                       .write(ref: "V-12", drive: .agy, model: ModelName("sonnet"), fresh: true))
        XCTAssertEqual(try doku(["--neu", "B-4"]), .write(ref: "B-4", drive: nil, model: nil, fresh: true))
        XCTAssertEqual(try doku(["--mit", "copilot", "V-1"]), .write(ref: "V-1", drive: .copilot, model: nil, fresh: false),
                       "Copilot is refused when the run is checked, with the sentence of the rule")
        XCTAssertEqual(try doku(["zeigen", "V-12"]), .show(ref: "V-12"))
        XCTAssertEqual(try doku(["zeigen", "F-3"]), .show(ref: "F-3"))
        XCTAssertEqual(try doku(["ordner", "doku/intern"]), .folder("doku/intern"))
        XCTAssertEqual(try doku(["wann", "immer"]), .when(.immer))
        XCTAssertEqual(try doku(["wann", "NIE"]), .when(.nie))
        XCTAssertEqual(try doku(["wann", "fragen"]), .when(.fragen))
        // RF-94: a feature's overview, and refreshing the feature documentation without an AI
        XCTAssertEqual(try doku(["F-3", "--neu"]), .write(ref: "F-3", drive: nil, model: nil, fresh: true))
        XCTAssertEqual(try doku(["auffrischen"]), .refresh)
        // the options of rb doku are known, --neu among them
        let command = try XCTUnwrap(CLICommands.find("doku"))
        XCTAssertEqual(try CLIArguments.checkOptions(["V-1", "--neu", "--mit", "codex", "--modell", "x"], for: command, typed: "doku").get(),
                       .proceed)
        XCTAssertTrue(CLICommands.runsFromCockpit("doku"))
    }

    func testDocErrors() {
        XCTAssertEqual(dokuError(["V-1", "--mit"]), "Nach --mit fehlt die KI. Erlaubt: \(CLIArguments.driveNames).")
        XCTAssertEqual(dokuError(["V-1", "--mit", "quatsch"]), "Unbekannte KI „quatsch“ bei --mit. Erlaubt: \(CLIArguments.driveNames).")
        XCTAssertEqual(dokuError(["V-1", "--modell"]), "Nach --modell fehlt der Modellname.")
        XCTAssertNotNil(dokuError(["V-1", "--modell", "a b"]))
        XCTAssertEqual(dokuError(["V-1", "V-2"]), "Nutzung: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]")
        XCTAssertEqual(dokuError(["auffrischen", "F-3"]), "Nutzung: rb doku auffrischen")
        XCTAssertEqual(dokuError(["auffrischen", "--neu"]),
                       "--neu gibt es nur beim Schreiben: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]")
        XCTAssertEqual(dokuError(["zeigen"]), "Nutzung: rb doku zeigen <V-Nr|F-Nr>")
        XCTAssertEqual(dokuError(["ordner"]), "Nutzung: rb doku ordner <Ordner>")
        XCTAssertEqual(dokuError(["ordner", "../x"]),
                       "Der Doku-Ordner muss im Projekt liegen – bitte einen Ordnernamen ohne „..“ und ohne „/“ am Anfang angeben.")
        XCTAssertEqual(dokuError(["ordner", ".git"]), "„.git“ geht nicht als Doku-Ordner.")
        XCTAssertEqual(dokuError(["wann"]), "Nutzung: rb doku wann fragen|immer|nie")
        XCTAssertEqual(dokuError(["wann", "manchmal"]), "„manchmal“ gibt es bei rb doku wann nicht. Möglich: fragen, immer, nie.")
        // the switches of writing mean nothing elsewhere – never ignored without a word
        XCTAssertEqual(dokuError(["--mit", "codex"]),
                       "--mit gibt es nur beim Schreiben: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]")
        XCTAssertEqual(dokuError(["zeigen", "V-1", "--neu"]),
                       "--neu gibt es nur beim Schreiben: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]")
        XCTAssertEqual(dokuError(["wann", "immer", "--modell", "x"]),
                       "--modell gibt es nur beim Schreiben: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]")
    }

    func testDocReadsOnlyWhenItShows() {
        XCTAssertTrue(CLIArguments.isReadOnly(["doku"]))
        XCTAssertTrue(CLIArguments.isReadOnly(["doku", "zeigen", "V-1"]))
        for args in [["doku", "V-1"], ["doku", "F-3"], ["doku", "auffrischen"], ["doku", "ordner", "doku"], ["doku", "wann", "immer"]] {
            XCTAssertFalse(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertTrue(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
    }

    func testHelpNamesDoc() {
        XCTAssertTrue(CLIHelp.body.contains("rb doku [<V-Nr|F-Nr>]          Doku ansehen oder von der Doku-KI schreiben lassen"))
        XCTAssertTrue(CLIHelp.body.contains("(zeigen <V-Nr|F-Nr> · auffrischen · ordner <Ordner> ·"))
        XCTAssertTrue(CLIHelp.body.contains("bild, release, doku; design und bild"))
    }

    // MARK: - rb dienst / rb freigeben (RF-63)

    private func dienst(_ args: [String]) throws -> CLIArguments.DienstCall {
        try CLIArguments.dienstCall(args).get()
    }

    private func dienstError(_ args: [String]) -> String? {
        if case .failure(let e) = CLIArguments.dienstCall(args) { return e.message }
        return nil
    }

    func testDienstForms() throws {
        XCTAssertEqual(try dienst([]), .list)
        XCTAssertEqual(try dienst(["zeigen"]), .show)
        XCTAssertEqual(try dienst(["erlauben", "bauserver"]), .allow("bauserver"))
        XCTAssertEqual(try dienst(["sperren", "bauserver"]), .forbid("bauserver"))
        XCTAssertEqual(try dienst(["ausliefern", "an", "bauserver"]), .deploy(on: true, dienst: "bauserver"))
        XCTAssertEqual(try dienst(["ausliefern", "aus", "bauserver"]), .deploy(on: false, dienst: "bauserver"))
        XCTAssertEqual(try dienst(["ki", "bauen", "codex"]), .drive(role: .bauen, value: "codex"))
        XCTAssertEqual(try dienst(["ki", "prüfen", "standard"]), .drive(role: .pruefen, value: "standard"))
        XCTAssertEqual(try dienst(["modell", "wetterstation", "bauen", "opus"]),
                       .model(project: "wetterstation", role: .bauen, value: "opus", drive: nil))
        XCTAssertEqual(try dienst(["modell", "wetterstation", "pruefen", "standard", "--ki", "codex"]),
                       .model(project: "wetterstation", role: .pruefen, value: "standard", drive: "codex"))
        XCTAssertEqual(try dienst(["ziel", "vorschlag"]), .target(.vorschlag))
        XCTAssertEqual(try dienst(["ziel", "zweig"]), .target(.zweig))
        XCTAssertEqual(try dienst(["abbrechen", "V-12"]), .stop(ref: "V-12"))
        // RF-97: documenting after a passed review
        XCTAssertEqual(try dienst(["doku", "an"]), .document(on: true))
        XCTAssertEqual(try dienst(["doku", "aus"]), .document(on: false))
        XCTAssertEqual(try dienst(["ki", "doku", "agy"]), .drive(role: .doku, value: "agy"))
        XCTAssertEqual(try dienst(["ki", "dokumentieren", "standard"]), .drive(role: .doku, value: "standard"))
        XCTAssertEqual(try dienst(["modell", "wetterstation", "doku", "haiku"]),
                       .model(project: "wetterstation", role: .doku, value: "haiku", drive: nil))
    }

    func testDienstErrors() {
        XCTAssertEqual(dienstError(["ki", "planen", "codex"]), "Für den Dienst gibt es nur die Rollen bauen, pruefen und doku (nicht „planen“).")
        XCTAssertEqual(dienstError(["ki", "bauen"]), "Nutzung: rb dienst ki bauen|pruefen|doku <KI|standard> [-p <Projekt>]")
        XCTAssertEqual(dienstError(["doku"]), "Nutzung: rb dienst doku an|aus [-p <Projekt>]")
        XCTAssertEqual(dienstError(["doku", "vielleicht"]), "Bei rb dienst doku bitte „an“ oder „aus“ angeben.")
        XCTAssertEqual(dienstError(["ausliefern", "vielleicht", "bauserver"]),
                       "Bei rb dienst ausliefern bitte „an“ oder „aus“ angeben, z. B.: rb dienst ausliefern an bauserver")
        XCTAssertEqual(dienstError(["ziel", "irgendwo"]), "Bei rb dienst ziel bitte „vorschlag“ oder „zweig“ angeben.")
        XCTAssertEqual(dienstError(["zeigen", "--ki", "codex"]), "--ki gibt es nur bei rb dienst modell.")
        XCTAssertTrue(dienstError(["quatsch"])?.hasPrefix("Unbekannt: „rb dienst quatsch“. Möglich: rb dienst · ") == true)
        // the daily limit is no setting of rb
        XCTAssertNotNil(dienstError(["laeufe", "25"]))
    }

    func testReleaseCall() throws {
        XCTAssertEqual(try CLIArguments.releaseCall(["V-12"]).get(), .init(ref: "V-12", dienst: nil, withdraw: false))
        XCTAssertEqual(try CLIArguments.releaseCall(["V-12", "--dienst", "bauserver"]).get(),
                       .init(ref: "V-12", dienst: "bauserver", withdraw: false))
        XCTAssertEqual(try CLIArguments.releaseCall(["--zurueck", "V-12"]).get(), .init(ref: "V-12", dienst: nil, withdraw: true))
        for args in [[], ["V-1", "V-2"], ["V-12", "--dienst"], ["V-12", "--zurueck", "--dienst", "x"]] {
            guard case .failure = CLIArguments.releaseCall(args) else { return XCTFail("\(args)") }
        }
    }

    func testDienstOptionsAndReading() throws {
        let dienstCommand = try XCTUnwrap(CLICommands.find("dienst"))
        XCTAssertEqual(try CLIArguments.checkOptions(["modell", "w", "bauen", "opus", "--ki", "codex"], for: dienstCommand, typed: "dienst").get(),
                       .proceed)
        let release = try XCTUnwrap(CLICommands.find("freigeben"))
        XCTAssertEqual(try CLIArguments.checkOptions(["V-1", "--zurueck"], for: release, typed: "freigeben").get(), .proceed)
        XCTAssertEqual(try CLIArguments.checkOptions(["V-1", "--dienst", "bauserver"], for: release, typed: "freigeben").get(), .proceed)
        for args in [["dienst"], ["dienst", "zeigen"]] {
            XCTAssertTrue(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertFalse(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
        for args in [["dienst", "erlauben", "bauserver"], ["dienst", "abbrechen", "V-1"], ["freigeben", "V-1"], ["dienst", "doku", "aus"]] {
            XCTAssertFalse(CLIArguments.isReadOnly(args), "\(args)")
            XCTAssertTrue(CLIArguments.carriesBacklogAfterwards(args), "\(args)")
        }
        for needed in ["rb dienst erlauben <Dienst>", "rb freigeben <V-Nr> [--dienst <Name>]", "--zurueck", "rb dienst abbrechen <V-Nr>",
                       "rb dienst ki bauen|pruefen|doku <KI|standard>", "rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard>",
                       "rb dienst doku an|aus",
                       "rb-dienst laeufe"] {
            XCTAssertTrue(CLIHelp.body.contains(needed), needed)
        }
    }
}
