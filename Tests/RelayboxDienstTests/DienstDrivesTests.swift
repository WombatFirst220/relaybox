import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// Which AI and which model the dienst uses per role (RF-84): `dienst.json` first, then the project's AI roles and
/// models in the dienst's pool, without a pool only `dienst.json`; the dienst's locks hold for the result.
final class DienstDrivesTests: XCTestCase {
    private func permission(_ json: String = "{}") throws -> DienstPermission {
        try DienstPermission(data: Data(json.utf8))
    }

    private func poolDrives(cli: CLIDriveConfig = CLIDriveConfig(), project: [DriveRole: String] = [:]) -> EffectiveDrives {
        DriveChoice.effective(cli: cli, project: "wetterstation",
                              settings: DriveSettings(perProject: project.isEmpty ? [:] : ["wetterstation": project]))
    }

    private func resolve(_ json: String = "{}", pool: EffectiveDrives?) throws -> DienstDrives.Resolved {
        DienstDrives.resolve(project: "wetterstation", permission: try permission(json), poolDrives: pool)
    }

    // MARK: The AI

    func testDienstJSONBeatsTheProjectsAI() throws {
        let r = try resolve(#"{"bauen": "agy", "pruefen": "claude"}"#, pool: poolDrives(project: [.bauen: "codex"]))
        XCTAssertEqual(r.build, .success(.agy))
        XCTAssertEqual(r.review, .success(.claude))
        XCTAssertEqual(r.sources[.bauen], .dienst)
        XCTAssertEqual(r.sources[.pruefen], .dienst)
    }

    func testTheProjectsAIBeatsAllProjects() throws {
        let r = try resolve(pool: poolDrives(cli: CLIDriveConfig(develop: .claude, review: .codex), project: [.bauen: "codex"]))
        XCTAssertEqual(r.build, .success(.codex))
        XCTAssertEqual(r.sources[.bauen], .pool(.project))
        // the project's reviewer is adjusted to another vendor than the project's builder
        guard case .success(let reviewer?) = r.review else { return XCTFail("\(r.review)") }
        XCTAssertNotEqual(reviewer, .codex)
        XCTAssertEqual(r.sources[.pruefen], .pool(.adjusted(from: "codex")))
    }

    func testAllProjectsWithoutEntries() throws {
        let r = try resolve(pool: poolDrives(cli: CLIDriveConfig(develop: .agy, review: .claude)))
        XCTAssertEqual(r.build, .success(.agy))
        XCTAssertEqual(r.review, .success(.claude))
        XCTAssertEqual(r.sources[.bauen], .pool(.global))
        XCTAssertEqual(DienstDrives.sourceText(r.sources[.bauen]!, project: "wetterstation"), "aus den KI-Rollen von wetterstation")
        XCTAssertEqual(DienstDrives.sourceText(.dienst, project: "wetterstation"), "für den Dienst eingestellt")
    }

    func testWithoutAPoolOnlyDienstJSON() throws {
        let named = try resolve(#"{"bauen": "codex"}"#, pool: nil)
        XCTAssertEqual(named.build, .success(.codex))
        XCTAssertEqual(named.review, .success(nil), "no wish: the first allowed reviewer")
        XCTAssertEqual(named.document, .success(.codex), "the builder of this run documents")
        XCTAssertEqual(named.sources[.doku], .buildDrive)
        let none = try resolve(pool: nil)
        XCTAssertEqual(none.build, .failure(DienstRunProblem("Für Bauen ist in wetterstation keine KI für den Dienst eingestellt.")))
    }

    func testAnInvalidProjectAIWithoutDienstJSONStartsNothing() throws {
        let r = try resolve(pool: poolDrives(project: [.bauen: "neue-ki", .pruefen: "copilot"]))
        XCTAssertEqual(r.build, .failure(DienstRunProblem("Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht.")))
        XCTAssertEqual(r.review, .failure(DienstRunProblem("Für Prüfen ist in wetterstation eine KI eingetragen, die hier nicht geht.")))
        // dienst.json names one: that one counts
        let named = try resolve(#"{"bauen": "claude"}"#, pool: poolDrives(project: [.bauen: "neue-ki"]))
        XCTAssertEqual(named.build, .success(.claude))
        // an unknown name in dienst.json itself
        let unknown = try resolve(#"{"bauen": "claude-design"}"#, pool: poolDrives())
        XCTAssertEqual(unknown.build, .failure(DienstRunProblem("Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht.")))
    }

    func testCopilotNeverBuildsWhereverItComesFrom() throws {
        let sentence = "GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar."
        XCTAssertEqual(try resolve(pool: poolDrives(project: [.bauen: "copilot"])).build, .failure(DienstRunProblem(sentence)))
        XCTAssertEqual(try resolve(pool: poolDrives(cli: CLIDriveConfig(develop: .copilot))).build, .failure(DienstRunProblem(sentence)))
        XCTAssertEqual(try resolve(#"{"bauen": "copilot"}"#, pool: nil).build, .failure(DienstRunProblem(sentence)))
    }

    func testTheDocumentingAI() throws {
        // the project's own documenting AI
        XCTAssertEqual(try resolve(pool: poolDrives(project: [.doku: "agy"])).document, .success(.agy))
        // all projects
        XCTAssertEqual(try resolve(pool: poolDrives(cli: CLIDriveConfig(document: .codex))).document, .success(.codex))
        // `bau-ki` or no choice: the builder of this run – also when dienst.json names it
        let byBuilder = try resolve(#"{"bauen": "agy"}"#, pool: poolDrives(project: [.doku: "bau-ki"]))
        XCTAssertEqual(byBuilder.document, .success(.agy))
        XCTAssertEqual(byBuilder.sources[.doku], .buildDrive)
        XCTAssertEqual(try resolve(#"{"bauen": "codex"}"#, pool: poolDrives()).document, .success(.codex))
        // Copilot never documents
        XCTAssertEqual(try resolve(pool: poolDrives(project: [.doku: "copilot"])).document,
                       .failure(DienstRunProblem("Für Dokumentieren ist in wetterstation eine KI eingetragen, die hier nicht geht.")))
    }

    // MARK: The model

    private let settings = ModelSettings(
        global: [.bauen: ["claude": "sonnet", "codex": "gpt-alle"], .pruefen: ["codex": "gpt-pruef"]],
        perProject: ["wetterstation": [.bauen: ["claude": "opus"]], "anderes": [.bauen: ["claude": "fable"]]])

    private func model(_ json: String = "{}", role: DriveRole = .bauen, drive: DriveKind = .claude,
                       pool: ModelSettings?) throws -> (model: ModelName?, origin: DienstDrives.ModelOrigin) {
        DienstDrives.model(role: role, drive: drive, project: "wetterstation", permission: try permission(json), poolModels: pool)
    }

    func testModelInFourSteps() throws {
        // 1. dienst.json
        let dienst = try model(#"{"modelle": {"bauen": {"claude": "claude-opus-5-5"}}}"#, pool: settings)
        XCTAssertEqual(dienst.model, ModelName("claude-opus-5-5"))
        XCTAssertEqual(dienst.origin, .dienst)
        // 2. the project's entry in the pool
        let project = try model(pool: settings)
        XCTAssertEqual(project.model, ModelName("opus"))
        XCTAssertEqual(project.origin, .pool(.project))
        // 3. all projects
        let global = try model(drive: .codex, pool: settings)
        XCTAssertEqual(global.model, ModelName("gpt-alle"))
        XCTAssertEqual(global.origin, .pool(.global))
        // 4. the AI's own default
        let none = try model(drive: .agy, pool: settings)
        XCTAssertNil(none.model)
        XCTAssertEqual(none.origin, .pool(.driveDefault))
        // without a pool only dienst.json
        XCTAssertEqual(try model(pool: nil).origin, .pool(.driveDefault))
    }

    func testTheModelFollowsTheAI() throws {
        // dienst.json names a model for claude – codex runs: its own entries count
        let other = try model(#"{"modelle": {"bauen": {"claude": "opus"}}}"#, drive: .codex, pool: nil)
        XCTAssertNil(other.model)
        XCTAssertEqual(try model(#"{"modelle": {"pruefen": {"claude": "opus"}}}"#, role: .bauen, pool: nil).model, nil,
                       "another role's model never")
    }

    func testEmptyInDienstJSONIsTheAIsOwnDefault() throws {
        let empty = try model(#"{"modelle": {"bauen": {"claude": ""}}}"#, pool: settings)
        XCTAssertNil(empty.model)
        XCTAssertEqual(empty.origin, .dienst)
    }

    func testABrokenNameIsInvalidWhereverItStands() throws {
        XCTAssertEqual(try model(#"{"modelle": {"bauen": {"claude": "--dangerously"}}}"#, pool: settings).origin,
                       .invalid(stored: "--dangerously"))
        let broken = ModelSettings(global: [:], perProject: ["wetterstation": [.bauen: ["claude": "a;b"]]])
        XCTAssertEqual(try model(pool: broken).origin, .invalid(stored: "a;b"))
        XCTAssertEqual(DienstDrives.checkedModel(role: .bauen, drive: .claude, project: "wetterstation", permission: try permission(),
                                                 poolModels: broken, config: DienstConfig()),
                       .failure(DienstRunProblem("Für Bauen ist ein ungültiger Modellname eingestellt.")))
    }

    func testAllowedModels() throws {
        let check = { (line: String, json: String) -> Result<ModelName?, DienstRunProblem> in
            DienstDrives.checkedModel(role: .bauen, drive: .claude, project: "wetterstation", permission: try self.permission(json),
                                      poolModels: nil, config: DienstConfig.parse(line))
        }
        let opus = #"{"modelle": {"bauen": {"claude": "opus"}}}"#
        XCTAssertEqual(try check("MODELLE_ERLAUBT=\"sonnet, opus\"", opus), .success(ModelName("opus")), "allowed")
        XCTAssertEqual(try check("MODELLE_ERLAUBT=\"sonnet\"", opus),
                       .failure(DienstRunProblem("Das Modell „opus“ ist auf diesem Dienst nicht erlaubt.")), "not allowed")
        XCTAssertEqual(try check("MODELLE_ERLAUBT=\"\"", opus), .success(ModelName("opus")), "empty: any")
        XCTAssertEqual(try check("", opus), .success(ModelName("opus")), "missing: any")
        XCTAssertEqual(try check("MODELLE_ERLAUBT=\"sonnet\"", "{}"), .success(nil), "the AI's own default always runs")
        XCTAssertEqual(DienstConfig.parse("MODELLE_ERLAUBT=\" sonnet ,, opus \"").allowedModels, ["sonnet", "opus"])
        XCTAssertTrue(DienstConfig.newFileText([]).contains("MODELLE_ERLAUBT=\"\""))
    }

    func testTheLineOfTheWebPage() {
        XCTAssertEqual(DienstDrives.line(role: .bauen, drive: .claude, model: ModelName("opus")), "Bauen: Claude Code · Modell opus")
        XCTAssertEqual(DienstDrives.line(role: .pruefen, drive: .codex, model: nil), "Prüfen: ChatGPT (Codex)")
    }
}
