import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// The local configuration of the dienst (RF-56): where it lies, how it is read, the access code, and the daily limit
/// that is freely settable (answer of the owner on F-8, default 10).
final class DienstConfigTests: XCTestCase {
    // MARK: Where

    func testConfigFileFromTheVariableOrTheConfigFolder() {
        XCTAssertEqual(DienstConfig.url(environment: ["RELAYBOX_DIENST_CONFIG": "/srv/dienst/dienst.conf"])?.path,
                       "/srv/dienst/dienst.conf")
        let home = "/home/anna"
        XCTAssertEqual(DienstConfig.url(environment: ["RELAYBOX_DIENST_CONFIG": "~/d.conf", "HOME": home])?.path, "/home/anna/d.conf")
        let standard = DienstConfig.url(environment: ["HOME": home, "XDG_CONFIG_HOME": "/home/anna/.cfg"])
        XCTAssertEqual(standard?.lastPathComponent, "dienst.conf")
        XCTAssertEqual(standard?.deletingLastPathComponent().path,
                       RelayboxPaths.configDir(environment: ["HOME": home, "XDG_CONFIG_HOME": "/home/anna/.cfg"]).path)
        XCTAssertNil(DienstConfig.variableProblem(environment: ["HOME": home]))
    }

    func testRelativeVariableIsUnusableAndNeverTheRealFile() {
        for raw in ["dienst.conf", "", "  ", "./x/dienst.conf"] {
            let env = ["RELAYBOX_DIENST_CONFIG": raw, "HOME": "/home/anna"]
            XCTAssertNil(DienstConfig.url(environment: env), raw)
            XCTAssertNotNil(DienstConfig.variableProblem(environment: env), raw)
        }
    }

    func testRelativeVariableStopsEveryCommand() throws {
        let scratch = try DienstScratch()
        scratch.extraEnvironment["RELAYBOX_DIENST_CONFIG"] = "relativ/dienst.conf"
        XCTAssertEqual(scratch.run("laeufe", "25"), 2)
        XCTAssertTrue(scratch.errorOutput.contains("RELAYBOX_DIENST_CONFIG muss ein absoluter Pfad sein"), scratch.errorOutput)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.root.appendingPathComponent("relativ").path))
    }

    // MARK: Reading

    func testRequiredAndDefaultValues() {
        let empty = DienstConfig.parse("")
        XCTAssertNil(empty.name)
        XCTAssertNil(empty.pool)
        XCTAssertNil(empty.gitName)
        XCTAssertEqual(empty.runsPerDay, 10)
        XCTAssertEqual(empty.settleSeconds, 30)
        XCTAssertEqual(empty.reworkRounds, 1)
        XCTAssertEqual(empty.buildMinutes, 60)
        XCTAssertEqual(empty.docMinutes, 15)
        XCTAssertEqual(DienstConfig.parse("ZEIT_DOKU_MIN=\"4\"").docMinutes, 4)
        XCTAssertTrue(DienstConfig.template.contains { $0.key == "ZEIT_DOKU_MIN" && $0.value == "15" })
        XCTAssertEqual(empty.listen, "127.0.0.1:8787")
        XCTAssertFalse(empty.listenEverywhere)
        XCTAssertFalse(empty.allowUnverifiedAI)
        XCTAssertEqual(empty.allowedNetworks, DienstConfig.defaultNetworks)
        XCTAssertNil(empty.maxCostUSD)

        let config = DienstConfig.parse("""
        # Kommentar
        NAME="bauserver"                 # Pflicht
        POOL='/pool'
        DATEN=/daten   # Arbeitskopien
        PROJEKTE=" wetterstation , ,garten "
        LAUSCHT_UEBERALL="ja"
        KOSTEN_MAX_USD="2.5"
        PROJEKT.wetterstation.AUSLIEFERN="./deploy.sh staging"
        NAME="bauserver"
        """)
        XCTAssertEqual(config.name, "bauserver")
        XCTAssertEqual(config.pool, "/pool")
        XCTAssertEqual(config.dataDir, "/daten")
        XCTAssertEqual(config.projects, ["wetterstation", "garten"])
        XCTAssertTrue(config.listenEverywhere)
        XCTAssertEqual(config.maxCostUSD, 2.5)
        XCTAssertEqual(config.deployCommand(project: "wetterstation"), "./deploy.sh staging")
        XCTAssertNil(config.deployCommand(project: "garten"))
    }

    func testNameMustBeUsable() {
        XCTAssertNil(DienstConfig.parse("NAME=\"..\"").name)
        XCTAssertNil(DienstConfig.parse("NAME=\"\"").name)
        XCTAssertEqual(DienstConfig.parse("NAME=\"bau server\"").name, "bau-server")
    }

    func testPoolVariableWins() {
        let config = DienstConfig.parse("POOL=\"/pool\"", environment: ["RELAYBOX_POOL": "/anderer/pool"])
        XCTAssertEqual(config.pool, "/anderer/pool")
    }

    // MARK: Daily limit

    func testParseRunsPerDay() {
        let good: [(String, Int)] = [("10", 10), ("0", 0), ("250", 250), ("999999", 999_999), (" 7 ", 7), ("keine", 0),
                                     ("Keine", 0), ("standard", 10)]
        for (input, expected) in good { XCTAssertEqual(DienstConfig.parseRunsPerDay(input), expected, input) }
        for input in ["-1", "1.5", "zehn", "1000000", "", " ", "+3", "1e3", "٣"] {
            XCTAssertNil(DienstConfig.parseRunsPerDay(input), input)
        }
    }

    func testLimitWhenReading() {
        XCTAssertEqual(DienstConfig.parse("NAME=\"a\"").runsPerDay, 10, "missing line: 10")
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"\"").runsPerDay, 10, "empty: 10")
        XCTAssertNil(DienstConfig.parse("LAEUFE_PRO_TAG=\"\"").runsPerDayProblem)
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"abc\"").runsPerDay, 10, "never „no limit“")
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"abc\"").runsPerDayProblem, "abc")
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"-5\"").runsPerDay, 10)
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"0\"").runsPerDay, 0)
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=\"250\"").runsPerDay, 250)
        XCTAssertEqual(DienstConfig.parse("LAEUFE_PRO_TAG=keine").runsPerDay, 10, "words only on input, not in the file")
    }

    func testSetRunsPerDayChangesOnlyThatLine() throws {
        let scratch = try DienstScratch()
        let before = """
        # Relaybox-Dienst
        NAME="bauserver"\r
        LAEUFE_PRO_TAG="10"              # höchstens so viele
          # eingerückter Kommentar
        PROJEKTE="wetterstation"
        """
        try scratch.writeConfig(before)
        try DienstConfig.setRunsPerDay(25, in: scratch.configURL)
        let after = try String(contentsOf: scratch.configURL, encoding: .utf8)
        XCTAssertEqual(after, before.replacingOccurrences(of: "LAEUFE_PRO_TAG=\"10\"", with: "LAEUFE_PRO_TAG=\"25\""))
        XCTAssertEqual(PrivateFiles.rights(scratch.configURL), 0o600)
    }

    func testSetRunsPerDayAppendsTheLine() throws {
        let scratch = try DienstScratch()
        try scratch.writeConfig("NAME=\"bauserver\"")
        try DienstConfig.setRunsPerDay(0, in: scratch.configURL)
        XCTAssertEqual(try String(contentsOf: scratch.configURL, encoding: .utf8), "NAME=\"bauserver\"\nLAEUFE_PRO_TAG=\"0\"\n")
        try scratch.writeConfig("NAME=\"bauserver\"\n")
        try DienstConfig.setRunsPerDay(3, in: scratch.configURL)
        XCTAssertEqual(try String(contentsOf: scratch.configURL, encoding: .utf8), "NAME=\"bauserver\"\nLAEUFE_PRO_TAG=\"3\"\n")
    }

    // MARK: Access code

    func testAccessCode() throws {
        var seen = Set<String>()
        for _ in 0..<50 {
            let code = DienstAccessCode.generate()
            XCTAssertEqual(code.count, 20)
            XCTAssertTrue(code.unicodeScalars.allSatisfy { DienstAccessCode.alphabet.contains($0) }, code)
            seen.insert(code)
        }
        XCTAssertEqual(seen.count, 50)
        XCTAssertEqual(DienstAccessCode.alphabet.count, 32, "5 bit per character – 100 bit for 20 characters")
        XCTAssertEqual(Set(DienstAccessCode.alphabet).count, 32)

        let scratch = try DienstScratch()
        let url = DienstConfig.accessCodeURL(next: scratch.configURL)
        let code = try DienstAccessCode.renew(at: url)
        XCTAssertEqual(DienstAccessCode.read(url), code)
        XCTAssertEqual(PrivateFiles.rights(url), 0o600)
        let before = try XCTUnwrap(DienstFileIdentity.of(url))
        let next = try DienstAccessCode.renew(at: url)
        XCTAssertNotEqual(next, code)
        XCTAssertNotEqual(DienstFileIdentity.of(url), before, "a new code is a changed file")
    }
}
