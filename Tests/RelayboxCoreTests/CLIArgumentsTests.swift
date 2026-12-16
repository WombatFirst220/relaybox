import XCTest
@testable import RelayboxCore

final class CLIArgumentsTests: XCTestCase {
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
}
