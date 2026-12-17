import XCTest
@testable import RelayboxCore

/// `rb antriebe` (the table, with and without a project) and the sentences of setting AIs and models and of starts
/// (RF-78).
final class DriveOverviewTests: XCTestCase {
    /// The example of the plan: models for all projects, a project with its own builder, reviewer, documenting AI and
    /// models.
    private func exampleOrg() throws -> Organization {
        let json = #"""
        {"cli": {"develop": "claude", "plan": "claude", "review": "codex", "design": "codex", "document": "claude"},
         "modelle": {"bauen": {"claude": "opus"}, "planen": {"claude": "fable"}, "doku": {"claude": "sonnet"}},
         "modelleJeProjekt": {"wetterstation": {"bauen": {"claude": "sonnet", "codex": "gpt-x"}, "planen": {"claude": ""}}},
         "kiJeProjekt": {"wetterstation": {"bauen": "codex", "pruefen": "claude", "doku": "bau-ki"}}}
        """#
        return try JSONDecoder().decode(Organization.self, from: Data(json.utf8))
    }

    private func row(_ overview: DriveOverview, _ role: DriveRole) throws -> DriveOverview.Row {
        try XCTUnwrap(overview.rows.first { $0.role == role })
    }

    func testOverviewForAllProjects() throws {
        let o = DriveOverview.make(org: try exampleOrg(), project: nil)
        XCTAssertNil(o.header)
        XCTAssertEqual(o.rows.map(\.role), DriveRole.allCases)
        let expected: [(DriveRole, String, String, String)] = [
            (.bauen, "claude", "opus", "Standard-KI zum Entwickeln"),
            (.planen, "claude", "fable", "Planen & Ausarbeiten"),
            (.pruefen, "codex", "Standard der KI", "Zweit-KI, immer anderer Hersteller als „bauen“"),
            (.design, "codex", "Standard der KI", "Design & Bilder"),
            (.doku, "claude", "sonnet", "Dokumentieren (ohne eigene Wahl: die Bau-KI)"),
        ]
        for (role, drive, model, note) in expected {
            let r = try row(o, role)
            XCTAssertEqual(r.drive?.slug, drive, "\(role)")
            XCTAssertEqual(r.model, model, "\(role)")
            XCTAssertEqual(r.note, note, "\(role)")
            XCTAssertFalse(r.deviates)
        }
    }

    func testOverviewOfADeviatingProject() throws {
        let o = DriveOverview.make(org: try exampleOrg(), project: "wetterstation")
        XCTAssertEqual(o.header, "KI-Rollen in wetterstation · abweichend von allen Projekten: bauen, planen, pruefen, doku")
        let bauen = try row(o, .bauen)
        XCTAssertEqual(bauen.drive?.label, "ChatGPT (Codex)")
        XCTAssertEqual(bauen.model, "gpt-x")
        XCTAssertEqual(bauen.note, "nur hier · sonst Claude Code, Modell opus")
        let planen = try row(o, .planen)
        XCTAssertEqual(planen.drive?.slug, "claude")
        XCTAssertEqual(planen.model, "Standard der KI")
        XCTAssertEqual(planen.note, "nur hier (Modell) · sonst fable")
        let pruefen = try row(o, .pruefen)
        XCTAssertEqual(pruefen.drive?.slug, "claude")
        XCTAssertEqual(pruefen.note, "nur hier · sonst ChatGPT (Codex)")
        XCTAssertEqual(try row(o, .design).note, "Design & Bilder")
        let doku = try row(o, .doku)
        XCTAssertEqual(doku.drive?.slug, "codex")
        XCTAssertEqual(doku.model, "Standard der KI")
        XCTAssertEqual(doku.note, "nur hier · die Bau-KI des Projekts · sonst Claude Code, Modell sonnet")
        // another project is as all projects
        let other = DriveOverview.make(org: try exampleOrg(), project: "rezeptbuch")
        XCTAssertEqual(other.header, "KI-Rollen in rezeptbuch · wie in allen Projekten")
        XCTAssertEqual(try row(other, .bauen).note, "Standard-KI zum Entwickeln")
    }

    func testOverviewAdjustedReviewerFollowingDocumenterAndInvalidEntries() throws {
        let json = #"""
        {"cli": {"develop": "claude", "review": "codex"},
         "modelle": {"bauen": {"claude": "a b"}},
         "kiJeProjekt": {"w": {"bauen": "codex"}, "x": {"planen": "neue-ki", "bauen": "copilot"}}}
        """#
        let org = try JSONDecoder().decode(Organization.self, from: Data(json.utf8))
        let w = DriveOverview.make(org: org, project: "w")
        XCTAssertEqual(try row(w, .pruefen).note, "angepasst · ChatGPT (Codex) ist vom Hersteller der Bau-KI")
        // no documenting AI of its own: it follows the project's builder
        XCTAssertEqual(try row(w, .doku).drive?.slug, "codex")
        XCTAssertEqual(try row(w, .doku).note, "wie Bauen in diesem Projekt · sonst Claude Code")
        XCTAssertEqual(w.deviatingRoles, [.bauen, .pruefen, .doku])
        // a stored model of the wrong form
        let all = DriveOverview.make(org: org, project: nil)
        XCTAssertEqual(try row(all, .bauen).model, "ungültig – neu setzen")
        XCTAssertTrue(try row(all, .bauen).modelInvalid)
        // an invalid entry, and Copilot building with no documenting AI of its own
        let x = DriveOverview.make(org: org, project: "x")
        XCTAssertEqual(try row(x, .planen).problem,
                       "ungültig („neue-ki“) – neu setzen: rb antriebe setzen planen <KI> -p x")
        XCTAssertNil(try row(x, .planen).drive)
        XCTAssertEqual(try row(x, .doku).problem,
                       "nicht möglich mit GitHub Copilot – eigene KI wählen: rb antriebe setzen doku <KI>")
    }

    func testSettingSentences() {
        let claude = DriveName(DriveKind.claude), codex = DriveName(DriveKind.codex), agy = DriveName(DriveKind.agy)
        XCTAssertEqual(DriveMessages.savedProjectDrive(role: .bauen, project: "wetterstation", drive: codex, global: claude),
                       "Gespeichert: In wetterstation läuft Bauen mit ChatGPT (Codex) – in allen anderen Projekten weiter mit Claude Code.")
        XCTAssertEqual(DriveMessages.savedProjectDrive(role: .bauen, project: "wetterstation", drive: claude, global: claude),
                       "Gespeichert: In wetterstation läuft Bauen mit Claude Code – auch wenn du die KI für alle Projekte später änderst.")
        XCTAssertEqual(DriveMessages.savedProjectDrive(role: .doku, project: "wetterstation", drive: agy, global: claude),
                       "Gespeichert: In wetterstation läuft Dokumentieren mit Antigravity (Gemini) – in allen anderen Projekten weiter mit Claude Code.")
        XCTAssertEqual(DriveMessages.savedProjectDocumentByBuilder(project: "wetterstation", builder: codex),
                       "Gespeichert: In wetterstation dokumentiert die Bau-KI des Projekts (ChatGPT (Codex)).")
        XCTAssertEqual(DriveMessages.removedProjectDrive(role: .bauen, project: "wetterstation", global: claude),
                       "Gespeichert: wetterstation nutzt für Bauen wieder die KI aller Projekte (Claude Code).")
        XCTAssertEqual(DriveMessages.reviewerSwitchedInProject(from: .codex, to: .claude, developer: .codex, project: "wetterstation"),
                       "Zweit-KI-Prüfung auf Claude Code umgestellt – ChatGPT (Codex) darf Arbeit von ChatGPT (Codex) nicht prüfen. (nur in wetterstation)")
        XCTAssertEqual(DriveMessages.modelStaysWithItsDrive(model: "sonnet", old: claude, new: codex, newModel: nil, role: .bauen,
                                                            project: "wetterstation"),
                       "Das Modell „sonnet“ gehört zu Claude Code und gilt für ChatGPT (Codex) nicht – dort läuft das Modell, das in "
                       + "ChatGPT (Codex) eingestellt ist. Ändern: rb antriebe modell bauen <Modell> -p wetterstation")
        XCTAssertEqual(DriveMessages.projectsKeepTheirOwn(["wetterstation"]),
                       "Eigene Einstellung behalten: wetterstation (ansehen: rb antriebe -p wetterstation).")
        XCTAssertNil(DriveMessages.projectsKeepTheirOwn([]))
        XCTAssertEqual(DriveMessages.onlyForProjectHint(role: .bauen, value: "codex", project: "wetterstation"),
                       "Nur für wetterstation ändern: rb antriebe setzen bauen codex -p wetterstation")
        XCTAssertEqual(DriveMessages.projectDeviates("wetterstation"), "wetterstation weicht ab – ansehen: rb antriebe -p wetterstation")
        XCTAssertEqual(DriveMessages.unknownRole("zaubern"), "Unbekannte Rolle „zaubern“. Möglich: bauen, planen, pruefen, design, doku.")
        XCTAssertEqual(DriveMessages.unknownProject("x"), "Unbekanntes Projekt „x“.")
        // the app's settings: which projects deviate
        XCTAssertNil(DriveMessages.projectsDeviatingNote([]))
        XCTAssertEqual(DriveMessages.projectsDeviatingNote(["wetterstation"]), "Abweichend zurzeit: wetterstation.")
        XCTAssertEqual(DriveMessages.projectsDeviatingNote(["a", "b", "c"]), "Abweichend zurzeit: a, b, c.")
        XCTAssertEqual(DriveMessages.projectsDeviatingNote(["a", "b", "c", "d", "e"]), "Abweichend zurzeit: a, b, c und 2 weitere.")
    }

    func testModelSentences() throws {
        let claude = DriveName(DriveKind.claude), codex = DriveName(DriveKind.codex)
        let opus = try XCTUnwrap(ModelName("opus"))
        XCTAssertEqual(DriveMessages.savedModel(role: .bauen, drive: claude, model: opus, project: nil),
                       "Gespeichert: Bauen mit Claude Code läuft mit dem Modell „opus“.")
        XCTAssertEqual(DriveMessages.savedModel(role: .bauen, drive: claude, model: ModelName("sonnet"), project: "wetterstation"),
                       "Gespeichert: In wetterstation läuft Bauen mit Claude Code mit dem Modell „sonnet“.")
        XCTAssertEqual(DriveMessages.savedModel(role: .bauen, drive: claude, model: nil, project: nil),
                       "Gespeichert: Bauen mit Claude Code läuft mit dem Modell, das in Claude Code eingestellt ist.")
        XCTAssertEqual(DriveMessages.removedProjectModel(role: .bauen, drive: claude, global: opus, project: "wetterstation"),
                       "Gespeichert: wetterstation nutzt für Bauen wieder das Modell aller Projekte („opus“).")
        XCTAssertEqual(DriveMessages.modelNotChecked(claude), "Relaybox prüft nicht, ob es das Modell gibt – das sagt Claude Code beim Start.")
        XCTAssertEqual(DriveMessages.modelForOtherDrive(role: .bauen, current: codex, chosen: claude, project: "wetterstation"),
                       "In wetterstation läuft Bauen zurzeit mit ChatGPT (Codex) – dieses Modell gilt erst, wenn dort Claude Code baut.")
    }

    func testStartLines() throws {
        let claude = DriveName(DriveKind.claude), codex = DriveName(DriveKind.codex)
        XCTAssertEqual(DriveMessages.startDriveLine(role: .bauen, drive: codex, source: .project, project: "wetterstation"),
                       "KI: ChatGPT (Codex) (eingestellt für Bauen in wetterstation)")
        XCTAssertEqual(DriveMessages.startDriveLine(role: .pruefen, drive: claude, source: .adjusted(from: "codex"), project: "wetterstation"),
                       "KI: Claude Code (Prüfer in wetterstation umgestellt – ChatGPT (Codex) ist vom Hersteller der Bau-KI)")
        XCTAssertNil(DriveMessages.startDriveLine(role: .bauen, drive: claude, source: .global, project: "wetterstation"))
        XCTAssertNil(DriveMessages.startDriveLine(role: .bauen, drive: claude, source: nil, project: "wetterstation"))
        let opus = ModelName("opus")
        XCTAssertEqual(DriveMessages.startModelLine(role: .bauen, model: opus, source: .global, project: "w"), "Modell: opus (eingestellt für Bauen)")
        XCTAssertEqual(DriveMessages.startModelLine(role: .bauen, model: ModelName("sonnet"), source: .project, project: "wetterstation"),
                       "Modell: sonnet (eingestellt für Bauen in wetterstation)")
        XCTAssertEqual(DriveMessages.startModelLine(role: .bauen, model: opus, source: .call, project: "w"), "Modell: opus (--modell)")
        XCTAssertEqual(DriveMessages.startModelLine(role: .bauen, model: nil, source: .project, project: "w"),
                       "Modell: Standard der KI (eingestellt für Bauen in w)")
        XCTAssertNil(DriveMessages.startModelLine(role: .bauen, model: nil, source: .driveDefault, project: "w"))
        XCTAssertEqual(DriveMessages.invalidStoredModel(role: .bauen, drive: claude, project: nil),
                       "Für Bauen mit Claude Code ist ein ungültiger Modellname gespeichert. Neu setzen: rb antriebe modell bauen <Modell>  (oder: … standard)")
        let drives = DriveChoice.effective(cli: CLIDriveConfig(), project: "wetterstation",
                                           settings: DriveSettings(perProject: ["wetterstation": [.bauen: "neue-ki"]]))
        XCTAssertEqual(DriveMessages.invalidProjectDrive(drives, role: .bauen),
                       "Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht („neue-ki“). Neu setzen: "
                       + "rb antriebe setzen bauen <KI> -p wetterstation  (oder: … wie-alle)")
        XCTAssertNil(DriveMessages.invalidProjectDrive(drives, role: .planen))
        XCTAssertEqual(DriveMessages.modelMayBeUnknown(drive: claude, model: try XCTUnwrap(opus), role: .bauen, source: .global, project: "w"),
                       "Hinweis: Claude Code wurde mit dem Modell „opus“ gestartet (eingestellt für Bauen). Kennt Claude Code es nicht, "
                       + "ändere es: rb antriebe modell bauen <Modell>  – oder „standard“.")
    }

    func testFixCommandsNameTheAIWhenItIsNotTheRolesAI() throws {
        let codex = DriveName(DriveKind.codex)
        // `rb codex V-1` while Claude Code builds: without --ki the advice would set Claude Code's model
        XCTAssertEqual(DriveMessages.invalidStoredModel(role: .bauen, drive: codex, project: nil, roleDrive: "claude"),
                       "Für Bauen mit ChatGPT (Codex) ist ein ungültiger Modellname gespeichert. Neu setzen: rb antriebe modell bauen "
                       + "<Modell> --ki codex  (oder: … standard)")
        XCTAssertEqual(DriveMessages.invalidStoredModel(role: .bauen, drive: codex, project: "wetterstation", roleDrive: "claude"),
                       "Für Bauen mit ChatGPT (Codex) ist ein ungültiger Modellname gespeichert. Neu setzen: rb antriebe modell bauen "
                       + "<Modell> --ki codex -p wetterstation  (oder: … standard)")
        // the role's AI itself: no --ki
        XCTAssertFalse(DriveMessages.invalidStoredModel(role: .bauen, drive: codex, project: nil, roleDrive: "codex").contains("--ki"))
        let sonnet = try XCTUnwrap(ModelName("sonnet"))
        XCTAssertEqual(DriveMessages.modelMayBeUnknown(drive: codex, model: sonnet, role: .bauen, source: .project,
                                                       project: "wetterstation", roleDrive: "claude"),
                       "Hinweis: ChatGPT (Codex) wurde mit dem Modell „sonnet“ gestartet (eingestellt für Bauen in wetterstation). "
                       + "Kennt ChatGPT (Codex) es nicht, ändere es: rb antriebe modell bauen <Modell> --ki codex -p wetterstation  "
                       + "– oder „standard“.")
        XCTAssertFalse(DriveMessages.modelMayBeUnknown(drive: codex, model: sonnet, role: .bauen, source: .global,
                                                       project: "w", roleDrive: "codex").contains("--ki"))
    }

    func testWhenTheRejectionHintIsSaid() {
        XCTAssertTrue(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: false, exitCode: 1, seconds: 60))
        XCTAssertTrue(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: true, exitCode: 1, seconds: 2))
        XCTAssertFalse(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: true, exitCode: 1, seconds: 30))
        XCTAssertFalse(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: true, exitCode: 0, seconds: 1))
        XCTAssertFalse(DriveMessages.mayHaveRejectedModel(modelGiven: false, interactive: false, exitCode: 1, seconds: 1))
        XCTAssertFalse(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: true, exitCode: 127, seconds: 0))
        XCTAssertFalse(DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: false, exitCode: 126, seconds: 0))
    }
}
