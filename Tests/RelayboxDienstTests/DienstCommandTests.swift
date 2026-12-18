import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// The commands of `rb-dienst` (RF-56): `einrichten`, `anmelden`, `pruefen`, `zugangscode neu`, `laeufe`, `status`,
/// `start` – on temp folders, with the AI stubs and a fixed search path.
final class DienstCommandTests: XCTestCase {
    // MARK: Basics

    func testVersionHelpAndUnknownCommand() throws {
        let scratch = try DienstScratch()
        XCTAssertEqual(scratch.run("--version"), 0)
        XCTAssertEqual(scratch.output, "rb-dienst \(RelayboxVersion.current)")
        XCTAssertEqual(scratch.run("hilfe"), 0)
        for usage in ["rb-dienst einrichten", "rb-dienst anmelden", "rb-dienst pruefen", "rb-dienst zugangscode neu",
                      "rb-dienst laeufe", "rb-dienst status", "rb-dienst start"] {
            XCTAssertTrue(scratch.output.contains(usage), usage)
        }
        XCTAssertEqual(scratch.run("laeufe", "--help"), 0)
        XCTAssertTrue(scratch.output.hasPrefix("Aufruf: rb-dienst laeufe [<Zahl>|keine|standard]"), scratch.output)
        XCTAssertEqual(scratch.run("bauen"), 2)
        XCTAssertTrue(scratch.errorOutput.contains("Unbekannter Befehl „bauen“"))
        XCTAssertEqual(scratch.run("status", "zuviel"), 2)
    }

    // MARK: laeufe

    func testRunsPerDayShowAndSet() throws {
        let scratch = try DienstScratch()
        let before = scratch.basicConfig() + "\n# Kommentar bleibt\nLAEUFE_PRO_TAG=\"10\"\nUNBELEGTE_KI=\"nein\"\n"
        try scratch.writeConfig(before)
        let bytes = try Data(contentsOf: scratch.configURL)

        XCTAssertEqual(scratch.run("laeufe"), 0)
        XCTAssertEqual(scratch.lines, ["Läufe je Tag: höchstens 10 (heute begonnen: 0)."])
        XCTAssertEqual(try Data(contentsOf: scratch.configURL), bytes, "showing writes nothing")

        XCTAssertEqual(scratch.run("laeufe", "25"), 0)
        XCTAssertEqual(scratch.lines, ["Gespeichert: „bauserver“ beginnt höchstens 25 Läufe je Tag.",
                                       "  Gilt ab dem nächsten Vorhaben – ein Neustart ist nicht nötig."])
        XCTAssertEqual(try String(contentsOf: scratch.configURL, encoding: .utf8),
                       before.replacingOccurrences(of: "LAEUFE_PRO_TAG=\"10\"", with: "LAEUFE_PRO_TAG=\"25\""))
        XCTAssertEqual(PrivateFiles.rights(scratch.configURL), 0o600)
        XCTAssertEqual(scratch.run("laeufe"), 0)
        XCTAssertEqual(scratch.lines, ["Läufe je Tag: höchstens 25 (heute begonnen: 0)."])

        XCTAssertEqual(scratch.run("laeufe", "keine"), 0)
        XCTAssertEqual(scratch.lines, [
            "Gespeichert: „bauserver“ baut ohne Tagesgrenze.",
            "  ! Ohne Grenze baut der Dienst jedes freigegebene Vorhaben – die Kosten eines Laufs begrenzt dann nur KOSTEN_MAX_USD (falls gesetzt).",
            "  Gilt ab dem nächsten Vorhaben – ein Neustart ist nicht nötig.",
        ])
        XCTAssertTrue(try String(contentsOf: scratch.configURL, encoding: .utf8).contains("LAEUFE_PRO_TAG=\"0\""))
        XCTAssertEqual(scratch.run("laeufe"), 0)
        XCTAssertEqual(scratch.lines, ["Läufe je Tag: keine Grenze (heute begonnen: 0)."])

        XCTAssertEqual(scratch.run("laeufe", "standard"), 0)
        XCTAssertEqual(scratch.lines.first, "Gespeichert: „bauserver“ beginnt höchstens 10 Läufe je Tag (Standard).")
        XCTAssertEqual(try String(contentsOf: scratch.configURL, encoding: .utf8), before)
    }

    func testRunsPerDayRejectsAnythingElse() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig(scratch.basicConfig())
        let bytes = try Data(contentsOf: scratch.configURL)
        for input in ["zehn", "-1", "1.5", "1000000", ""] {
            XCTAssertEqual(scratch.run("laeufe", input), 2, input)
            XCTAssertEqual(scratch.errors, ["  ✗ „\(input)“ ist keine Zahl von Läufen – bitte eine ganze Zahl ab 0 angeben "
                + "(0 oder „keine“ = keine Grenze, „standard“ = 10)."], input)
            XCTAssertEqual(try Data(contentsOf: scratch.configURL), bytes, input)
        }
        let long = String(repeating: "x", count: 60) + "\u{1B}[2J"
        XCTAssertEqual(scratch.run("laeufe", long), 2)
        XCTAssertTrue(scratch.errorOutput.contains("„\(String(repeating: "x", count: 40))“"), "cut to 40 characters")
        XCTAssertFalse(scratch.errorOutput.contains("\u{1B}"))
    }

    func testRunsPerDayAppendsAMissingLineAndNeedsASetup() throws {
        let scratch = try DienstScratch()
        XCTAssertEqual(scratch.run("laeufe", "5"), 1, "no dienst.conf yet")
        XCTAssertTrue(scratch.errorOutput.contains("Einrichten: rb-dienst einrichten"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.configURL.path))
        try scratch.writeConfig("NAME=\"bauserver\"\n")
        XCTAssertEqual(scratch.run("laeufe"), 0)
        XCTAssertEqual(scratch.lines, ["Läufe je Tag: höchstens 10 (heute begonnen: 0)."], "missing line: 10")
        XCTAssertEqual(scratch.run("laeufe", "5"), 0)
        XCTAssertEqual(try String(contentsOf: scratch.configURL, encoding: .utf8), "NAME=\"bauserver\"\nLAEUFE_PRO_TAG=\"5\"\n")
    }

    // MARK: einrichten

    private func setUpAnswers(limit: String?) -> [String] {
        ["bauserver", "/pool", "", "wetterstation, garten", "", "bauserver@users.noreply.example"] + (limit.map { [$0] } ?? [])
    }

    func testSetUpWritesTheFileWithDefaultLimit() throws {
        let scratch = try DienstScratch()
        try FileManager.default.removeItem(at: scratch.configDir)
        scratch.answers = setUpAnswers(limit: "")
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        let config = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        XCTAssertEqual(config.name, "bauserver")
        XCTAssertEqual(config.pool, "/pool")
        XCTAssertEqual(config.dataDir, scratch.state.appendingPathComponent("dienst").path)
        XCTAssertEqual(config.projects, ["wetterstation", "garten"])
        XCTAssertEqual(config.gitName, "Relaybox-Dienst bauserver")
        XCTAssertEqual(config.gitEmail, "bauserver@users.noreply.example")
        XCTAssertEqual(config.values["LAEUFE_PRO_TAG"], "10", "Enter: 10")
        XCTAssertEqual(PrivateFiles.rights(scratch.configURL), 0o600)
        XCTAssertEqual(PrivateFiles.rights(scratch.configDir), 0o700)
        XCTAssertTrue(scratch.output.contains("Nimm die noreply-Adresse deines Kontos beim Git-Server, keine private Adresse."))
        XCTAssertTrue(scratch.output.contains("Wie viele Läufe darf der Dienst höchstens je Tag beginnen? [10]"))
        let code = try XCTUnwrap(DienstAccessCode.read(DienstConfig.accessCodeURL(next: scratch.configURL)))
        XCTAssertTrue(scratch.output.contains("Zugangscode für die Web-Seite (nur jetzt sichtbar): \(code)"))
        XCTAssertEqual(PrivateFiles.rights(DienstConfig.accessCodeURL(next: scratch.configURL)), 0o600)

        // a second run keeps the code and every line it doesn't ask about
        var text = try String(contentsOf: scratch.configURL, encoding: .utf8)
        text += "PROJEKT.wetterstation.AUSLIEFERN=\"./deploy.sh staging\"\n"
        try scratch.writeConfig(text)
        scratch.answers = ["", "", "", "", "", "", "7"]
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        XCTAssertFalse(scratch.output.contains(code), "the code is shown only once")
        XCTAssertEqual(DienstAccessCode.read(DienstConfig.accessCodeURL(next: scratch.configURL)), code)
        let again = try String(contentsOf: scratch.configURL, encoding: .utf8)
        XCTAssertEqual(again, text.replacingOccurrences(of: "LAEUFE_PRO_TAG=\"10\"", with: "LAEUFE_PRO_TAG=\"7\""))
    }

    /// In the image (RELAYBOX_DIENST_IM_CONTAINER=ja) einrichten asks for the address of the web page – suggested from
    /// VPN_ADRESSE – and lets the page listen on every address (Stapel-D-Nachprüfung, RF-65).
    func testSetUpInTheContainerAsksForTheAddressOfTheWebPage() throws {
        let scratch = try DienstScratch()
        try FileManager.default.removeItem(at: scratch.configDir)
        scratch.extraEnvironment = ["RELAYBOX_DIENST_IM_CONTAINER": "ja", "RELAYBOX_DIENST_VPN_ADRESSE": "100.64.0.5"]
        scratch.answers = setUpAnswers(limit: "") + ["bauserver.example", ""]
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        XCTAssertTrue(scratch.output.contains("(z. B. http://<VPN-Adresse>:8787): [http://100.64.0.5:8787]"), scratch.output)
        XCTAssertTrue(scratch.output.contains("Bitte eine Adresse mit http:// oder https:// eingeben"), "no scheme: asked again")
        let config = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        XCTAssertEqual(config.listen, "0.0.0.0:8787")
        XCTAssertTrue(config.listenEverywhere)
        XCTAssertEqual(config.address, "http://100.64.0.5:8787")
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("Die Web-Seite lauscht auf 0.0.0.0:8787."), scratch.output)
        XCTAssertFalse(scratch.output.contains("ADRESSE ist leer"), scratch.output)

        // a second run keeps what stands in the file
        var text = try String(contentsOf: scratch.configURL, encoding: .utf8)
        text = ConfigLines.setting("LAUSCHT", to: "0.0.0.0:9000", in: text)
        try scratch.writeConfig(text)
        scratch.answers = ["", "", "", "", "", "", "", "https://bauserver.example.ts.net"]
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        let again = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        XCTAssertEqual(again.listen, "0.0.0.0:9000")
        XCTAssertEqual(again.address, "https://bauserver.example.ts.net")

        // outside the container nothing is asked about the web page
        let outside = try DienstScratch()
        outside.answers = setUpAnswers(limit: "")
        XCTAssertEqual(outside.run("einrichten"), 0, outside.errorOutput)
        XCTAssertFalse(outside.output.contains("Adresse der Web-Seite"))
        XCTAssertNil(DienstConfig.load(from: outside.configURL, environment: [:])?.address)
    }

    func testTheSuggestedAddressInTheContainer() {
        XCTAssertEqual(DienstCLI.containerAddressSuggestion(["RELAYBOX_DIENST_VPN_ADRESSE": "100.64.0.5"]), "http://100.64.0.5:8787")
        XCTAssertEqual(DienstCLI.containerAddressSuggestion(["RELAYBOX_DIENST_VPN_ADRESSE": "fd7a:115c::5"]), "http://[fd7a:115c::5]:8787")
        XCTAssertEqual(DienstCLI.containerAddressSuggestion(["RELAYBOX_DIENST_VPN_ADRESSE": "bauserver.example.ts.net"]),
                       "http://bauserver.example.ts.net:8787")
        XCTAssertNil(DienstCLI.containerAddressSuggestion([:]))
        XCTAssertNil(DienstCLI.containerAddressSuggestion(["RELAYBOX_DIENST_VPN_ADRESSE": "100.64.0.5:8787"]))
        XCTAssertNil(DienstCLI.containerAddressSuggestion(["RELAYBOX_DIENST_VPN_ADRESSE": "kein host/"]))
    }

    func testSetUpWithoutPoolAsksForTheRepositoryOfEachProject() throws {
        let scratch = try DienstScratch()
        try FileManager.default.removeItem(at: scratch.configDir)
        scratch.answers = ["bauserver", "", "", "wetterstation, garten", "-x", "https://github.com/beispiel/wetterstation.git",
                           "https://github.com/beispiel/garten.git", "", "bauserver@users.noreply.example", ""]
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        let config = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        XCTAssertTrue(config.withoutPool)
        XCTAssertEqual(config.repository(project: "wetterstation"), "https://github.com/beispiel/wetterstation.git")
        XCTAssertEqual(config.repository(project: "garten"), "https://github.com/beispiel/garten.git")
        XCTAssertEqual(config.backlogBranch(project: "garten"), BacklogSetting.defaultBranch)
        XCTAssertTrue(scratch.output.contains("Bitte die Adresse des Repos eingeben"), "„-x“ is no address")

        scratch.run("status")
        XCTAssertTrue(scratch.output.contains("Pool-Ordner: keiner – Betrieb ohne Pool"), scratch.output)

        // a second run offers the addresses as they are
        scratch.answers = ["", "", "", "", "", "", "", "", ""]
        XCTAssertEqual(scratch.run("einrichten"), 0, scratch.errorOutput)
        let again = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        XCTAssertEqual(again.repository(project: "garten"), "https://github.com/beispiel/garten.git")
        XCTAssertTrue(again.withoutPool)
    }

    func testSetUpLimitWordsAndRetries() throws {
        let scratch = try DienstScratch()
        scratch.answers = setUpAnswers(limit: "keine")
        XCTAssertEqual(scratch.run("einrichten"), 0)
        XCTAssertEqual(DienstConfig.load(from: scratch.configURL, environment: [:])?.values["LAEUFE_PRO_TAG"], "0")

        let second = try DienstScratch()
        second.answers = setUpAnswers(limit: "zehn") + ["-3", "12"]
        XCTAssertEqual(second.run("einrichten"), 0)
        XCTAssertEqual(second.lines.filter { $0 == "Bitte eine ganze Zahl ab 0 eingeben (0 = keine Grenze)." }.count, 2)
        XCTAssertEqual(DienstConfig.load(from: second.configURL, environment: [:])?.values["LAEUFE_PRO_TAG"], "12")

        let third = try DienstScratch()
        third.answers = setUpAnswers(limit: nil)
        XCTAssertEqual(third.run("einrichten"), 0, "end of input at the limit: 10")
        XCTAssertEqual(DienstConfig.load(from: third.configURL, environment: [:])?.values["LAEUFE_PRO_TAG"], "10")

        let fourth = try DienstScratch()
        fourth.answers = ["bauserver"]
        XCTAssertEqual(fourth.run("einrichten"), 1, "end of input earlier: nothing written")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fourth.configURL.path))
    }

    // MARK: zugangscode neu

    func testNewAccessCode() throws {
        let scratch = try DienstScratch()
        XCTAssertEqual(scratch.run("zugangscode"), 2)
        XCTAssertEqual(scratch.run("zugangscode", "neu"), 0)
        let code = try XCTUnwrap(DienstAccessCode.read(DienstConfig.accessCodeURL(next: scratch.configURL)))
        XCTAssertEqual(scratch.lines.first, "  ✓ Neuer Zugangscode für die Web-Seite (nur jetzt sichtbar): \(code)")
        XCTAssertTrue(scratch.output.contains("Alle Anmeldungen auf der Web-Seite sind damit ungültig."))
    }

    // MARK: anmelden

    func testSignInStartsTheProgramsOwnLogin() throws {
        let scratch = try DienstScratch()
        XCTAssertEqual(scratch.run("anmelden", "codex"), 0)
        XCTAssertEqual(scratch.attached.count, 1)
        XCTAssertEqual(scratch.attached[0].first.map { URL(fileURLWithPath: $0).lastPathComponent }, "codex")
        XCTAssertEqual(Array(scratch.attached[0].dropFirst()), ["login", "--device-auth"])
        XCTAssertTrue(scratch.output.contains("ist angemeldet."), scratch.output)
        XCTAssertEqual(scratch.run("anmelden", "copilot"), 2)
        XCTAssertEqual(scratch.run("anmelden"), 0)
        XCTAssertEqual(scratch.lines.count, 5, scratch.output)
        scratch.extraEnvironment["KI_ATTRAPPE_EXIT"] = "1"
        XCTAssertEqual(scratch.run("anmelden", "agy"), 1)
        XCTAssertTrue(scratch.output.contains("Antigravity"), scratch.output)
        XCTAssertTrue(scratch.output.contains("ist nicht angemeldet."), scratch.output)
    }

    // MARK: pruefen

    func testCheckReportsRightsAndMissingGitIdentity() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig("NAME=\"bauserver\"\nPOOL=\"\(scratch.pool.path)\"\nDATEN=\"\(scratch.data.path)\"\n")
        try PrivateFiles.setRights(0o644, of: scratch.configURL)
        XCTAssertEqual(scratch.run("pruefen"), 1)
        let out = scratch.output
        XCTAssertTrue(out.contains("✗ dienst.conf ist für andere lesbar (Rechte 644, erwartet 600). Beheben: chmod 600 \(scratch.configURL.path)"), out)
        XCTAssertTrue(out.contains("✗ Für die Commits des Dienstes fehlt GIT_NAME oder GIT_EMAIL (rb-dienst einrichten)."), out)
        XCTAssertTrue(out.contains("✗ Es gibt noch keinen Zugangscode für die Web-Seite. Erzeugen: rb-dienst zugangscode neu"), out)
        XCTAssertTrue(out.contains("✓ Höchstens 10 Läufe je Tag."), out)
        XCTAssertTrue(out.contains("✓ Pool-Ordner ist lesbar und beschreibbar"), out)
        XCTAssertTrue(out.contains("! In PROJEKTE ist noch kein Projekt eingetragen – der Dienst baut nichts."), out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.pool.appendingPathComponent("dienst/bauserver/.pruefen").path))

        try PrivateFiles.setRights(0o755, of: scratch.configDir)
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("✗ Der Ordner der Konfiguration ist für andere offen (Rechte 755, erwartet 700). "
            + "Beheben: chmod 700 \(scratch.configDir.path)"), scratch.output)
    }

    func testCheckDailyLimitLines() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig(scratch.basicConfig(extra: "LAEUFE_PRO_TAG=\"abc\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("✗ LAEUFE_PRO_TAG ist keine ganze Zahl ab 0 („abc“) – es gilt 10. Beheben: rb-dienst laeufe <Zahl>"),
                      scratch.output)
        try scratch.writeConfig(scratch.basicConfig(extra: "LAEUFE_PRO_TAG=\"0\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("! Für Läufe je Tag ist keine Grenze gesetzt (ändern: rb-dienst laeufe <Zahl>)."), scratch.output)
        try scratch.writeConfig(scratch.basicConfig(extra: "LAEUFE_PRO_TAG=\"250\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("✓ Höchstens 250 Läufe je Tag."), scratch.output)
    }

    func testCheckProjectsAndTheUploadProbe() throws {
        let scratch = try DienstScratch()
        let bare = scratch.root.appendingPathComponent("wetterstation.git")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        DienstScratch.git(["init", "-q", "--bare"], in: bare)
        let pool = scratch.taskPool()
        try pool.addProject(ProjectEntry(name: "wetterstation", remote: bare.path))
        try pool.addProject(ProjectEntry(name: "garten", remote: bare.path))
        try pool.updateDienstPermission(project: "wetterstation") { $0.allow("bauserver", by: "buero-mac") }
        try pool.updateDienstPermission(project: "garten") { $0.allow("bauserver", by: "buero-mac") }
        try scratch.writeConfig(scratch.basicConfig(projects: "wetterstation,fehlt"))
        try DienstAccessCode.renew(at: DienstConfig.accessCodeURL(next: scratch.configURL))

        XCTAssertEqual(scratch.run("pruefen"), 1, "„fehlt“ isn't in the pool")
        var out = scratch.output
        XCTAssertTrue(out.contains("✓ wetterstation: Bauen ist auf beiden Seiten erlaubt."), out)
        XCTAssertTrue(out.contains("✓ wetterstation: Zugriff auf das Repo klappt."), out)
        XCTAssertTrue(out.contains("✓ wetterstation: Hochladen ist erlaubt."), out)
        XCTAssertTrue(out.contains("! wetterstation: Ob der Standardzweig geschützt ist, kann der Dienst nicht sehen – bitte am Server prüfen."), out)
        XCTAssertTrue(out.contains("✗ fehlt: steht nicht in der Projektliste des Pools."), out)
        XCTAssertTrue(out.contains("! garten erlaubt „bauserver“ das Bauen, steht aber nicht in PROJEKTE."), out)
        XCTAssertTrue(out.contains("✓ Claude Code"), out)
        XCTAssertEqual(DienstScratch.git(["for-each-ref"], in: bare), "", "the probe creates no branch")

        // a server that refuses (as GitHub without the right to write: receive-pack fails)
        let refuse = scratch.root.appendingPathComponent("refuse.sh")
        try Data("#!/bin/sh\necho 'Keine Schreibrechte für dieses Repo' >&2\nexit 1\n".utf8).write(to: refuse)
        try PrivateFiles.setRights(0o755, of: refuse)
        scratch.extraEnvironment = ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "remote.origin.receivepack",
                                    "GIT_CONFIG_VALUE_0": refuse.path]
        scratch.run("pruefen")
        out = scratch.output
        XCTAssertTrue(out.contains("✗ wetterstation: Der Server nimmt Zweige des Dienstes nicht an (Keine Schreibrechte für dieses Repo)."), out)
        XCTAssertEqual(DienstScratch.git(["for-each-ref"], in: bare), "")

        // the project no longer allows it
        try pool.updateDienstPermission(project: "wetterstation") { $0.forbid("bauserver") }
        scratch.extraEnvironment = [:]
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("✗ wetterstation: Das Projekt erlaubt „bauserver“ das Bauen nicht"), scratch.output)
    }

    func testCheckShowsTheLastRejectedAddress() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig(scratch.basicConfig())
        try FileManager.default.createDirectory(at: scratch.data, withIntermediateDirectories: true)
        try Data("10.0.0.5\n172.18.0.1\n".utf8).write(to: scratch.data.appendingPathComponent(DienstCheck.rejectedFileName))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("! Zuletzt abgewiesen: 172.18.0.1 (nicht in ERLAUBTE_NETZE)"), scratch.output)
    }

    func testGitReason() {
        XCTAssertEqual(DienstCheck.gitReason("remote: Permission to a/b.git denied to bot.\nfatal: unable to access 'x': 403"),
                       "Permission to a/b.git denied to bot.")
        XCTAssertEqual(DienstCheck.gitReason("fatal: Could not read from remote repository.\n\nPlease make sure you have"),
                       "Could not read from remote repository.")
        XCTAssertEqual(DienstCheck.gitReason(""), "ohne Begründung")
    }

    // MARK: start, status – the name lock

    private func writeStatus(_ scratch: DienstScratch, instance: String, heartbeat: Date) throws {
        try scratch.taskPool(machine: "bauserver").writeDienstStatus(
            DienstStatus(name: "bauserver", version: "1.0.1", instance: instance, heartbeat: heartbeat))
    }

    func testStartWritesASignOfLife() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig(scratch.basicConfig(extra: "LAEUFE_PRO_TAG=\"25\""))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(scratch.run("start", now: now), 0, scratch.errorOutput)
        let status = try XCTUnwrap(try scratch.taskPool().dienstStatuses().first)
        XCTAssertEqual(status.name, "bauserver")
        XCTAssertEqual(status.version, RelayboxVersion.current)
        XCTAssertEqual(status.heartbeat, now)
        XCTAssertEqual(status.runsPerDay, 25)
        XCTAssertEqual(status.logins["codex"], "ok")
        let instance = try String(contentsOf: scratch.data.appendingPathComponent("instanz"), encoding: .utf8)
        XCTAssertEqual(status.instance, instance.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(scratch.run("start", now: now.addingTimeInterval(60)), 0, "the same installation may start again at once")
    }

    func testStartNeedsANameAndATakenNameIsRefused() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig("POOL=\"\(scratch.pool.path)\"\nDATEN=\"\(scratch.data.path)\"\n")
        XCTAssertEqual(scratch.run("start"), 1)
        XCTAssertEqual(scratch.errors, ["  ✗ Der Relaybox-Dienst braucht einen Namen. Einrichten: rb-dienst einrichten"])

        try scratch.writeConfig(scratch.basicConfig())
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try writeStatus(scratch, instance: "eine-andere", heartbeat: now.addingTimeInterval(-5 * 60))
        XCTAssertEqual(scratch.run("start", now: now), 1)
        XCTAssertEqual(scratch.errors, ["  ✗ Unter dem Namen „bauserver“ läuft schon ein Relaybox-Dienst. Bitte einen anderen Namen wählen."])
        try writeStatus(scratch, instance: "eine-andere", heartbeat: now.addingTimeInterval(-16 * 60))
        XCTAssertEqual(scratch.run("start", now: now), 0, "older than 15 minutes: it no longer runs")
    }

    func testOnlyOneDienstPerDataFolder() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig(scratch.basicConfig())
        try FileManager.default.createDirectory(at: scratch.data, withIntermediateDirectories: true)
        let held = try XCTUnwrap(try FileLock.tryAcquire(scratch.data.appendingPathComponent("dienst.lock")))
        XCTAssertEqual(scratch.run("start"), 1)
        XCTAssertTrue(scratch.errorOutput.contains("Auf diesem Server läuft der Dienst schon"), scratch.errorOutput)
        XCTAssertEqual(scratch.run("status"), 0)
        XCTAssertTrue(scratch.output.contains("Läuft auf diesem Server"), scratch.output)
        held.release()
        XCTAssertEqual(scratch.run("status"), 0)
        XCTAssertTrue(scratch.output.contains("Läuft gerade nicht auf diesem Server"), scratch.output)
        XCTAssertTrue(scratch.output.contains("Läufe je Tag: höchstens 10 (heute begonnen: 0)."), scratch.output)
    }
}
