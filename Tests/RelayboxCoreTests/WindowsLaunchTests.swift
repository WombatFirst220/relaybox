import Foundation
import XCTest
@testable import RelayboxCore

/// Starting AI CLIs under Windows safely (RF-38): the start decision for real programs and script links
/// (`.cmd`/`.bat`), the length of the command line, the reviewer choice, the install folders – as pure functions on
/// every system; the real starts only under Windows (CI).
final class WindowsLaunchTests: XCTestCase {
    private let npmCodex = AIRunner.FoundTool(path: #"C:\Users\anna\AppData\Roaming\npm\codex.cmd"#, kind: .script)
    private let claudeExe = AIRunner.FoundTool(path: #"C:\Users\anna\.local\bin\claude.exe"#, kind: .executable)
    private let cmd = #"C:\Windows\System32\cmd.exe"#

    private func decide(_ tool: AIRunner.FoundTool, _ arguments: [String], text: Bool,
                        style: PathStyle = .windows) -> AIRunner.LaunchDecision {
        AIRunner.launchDecision(tool: tool, arguments: arguments, hasFreeText: text, style: style, interpreter: cmd)
    }

    // MARK: launch decision

    func testScriptWithPromptIsRefusedWithTheSentence() {
        let expected = "`codex` ist auf diesem Rechner nur als Skript-Verknüpfung installiert "
            + #"(C:\Users\anna\AppData\Roaming\npm\codex.cmd). "#
            + "Damit kann rb keinen Auftragstext sicher übergeben. Bitte `codex` über das Installationsprogramm des Herstellers "
            + "oder über winget installieren – oder die Sitzung ohne Auftrag starten (`rb codex`)."
        XCTAssertEqual(decide(npmCodex, ["Bau V-3 & räum auf"], text: true), .refuse(expected))
        // the same for a prompt without any special character: free text never goes through cmd.exe
        XCTAssertEqual(decide(npmCodex, ["Hallo"], text: true), .refuse(expected))
        XCTAssertEqual(AIRunner.scriptOnlyMessage(name: "codex", file: npmCodex.path), expected)
    }

    func testScriptWithoutPromptStartsThroughCmd() {
        XCTAssertEqual(decide(npmCodex, [], text: false), .start(executable: cmd, arguments: ["/d", "/c", npmCodex.path]))
    }

    func testScriptWithoutPromptKeepsTheModel() {
        let model = AIRunner.modelArguments(for: .codex, model: ModelName("gpt-5.2-codex")) ?? []
        XCTAssertEqual(decide(npmCodex, model, text: false),
                       .start(executable: cmd, arguments: ["/d", "/c", npmCodex.path, "-m", "gpt-5.2-codex"]))
        let opus = AIRunner.FoundTool(path: #"C:\Users\anna\AppData\Roaming\npm\claude.cmd"#, kind: .script)
        XCTAssertEqual(decide(opus, ["--model", "opus"], text: false),
                       .start(executable: cmd, arguments: ["/d", "/c", opus.path, "--model", "opus"]))
    }

    func testScriptArgumentWithACharacterCmdInterpretsIsRefusedLikeAPrompt() {
        // a model name with a space or brackets (should the form ever allow them) never reaches cmd.exe
        for bad in ["claude opus", "modell(neu)", "a&b", "%PATH%", "x^y", "a|b", "a<b", "a>b", "a!b", "a\"b", "a\tb"] {
            guard case .refuse(let message) = decide(npmCodex, ["--model", bad], text: false) else {
                return XCTFail("not refused: \(bad)")
            }
            XCTAssertTrue(message.hasPrefix("`codex` ist auf diesem Rechner nur als Skript-Verknüpfung installiert"), bad)
        }
    }

    func testScriptInAFolderCmdWouldMisreadIsRefused() {
        let x86 = AIRunner.FoundTool(path: #"C:\Program Files (x86)\nodejs\codex.cmd"#, kind: .script)
        XCTAssertEqual(decide(x86, [], text: false),
                       .refuse("`codex` ist auf diesem Rechner nur als Skript-Verknüpfung installiert, in einem Ordner mit "
                               + #"Zeichen, die die Eingabeaufforderung deutet (C:\Program Files (x86)\nodejs\codex.cmd). "#
                               + "Damit kann rb `codex` nicht sicher starten. Bitte `codex` über das Installationsprogramm "
                               + "des Herstellers oder über winget installieren."))
        for bad in [#"C:\Users\A&B\npm\codex.cmd"#, #"C:\a,b\codex.cmd"#, #"C:\100%\codex.cmd"#] {
            guard case .refuse = decide(AIRunner.FoundTool(path: bad, kind: .script), [], text: false) else {
                return XCTFail("not refused: \(bad)")
            }
        }
        // spaces alone are fine: Windows quotes the path, cmd.exe keeps the quotes
        let spaced = AIRunner.FoundTool(path: #"C:\Users\Anna Muster\AppData\Roaming\npm\codex.cmd"#, kind: .script)
        XCTAssertEqual(decide(spaced, [], text: false), .start(executable: cmd, arguments: ["/d", "/c", spaced.path]))
    }

    func testRealProgramTakesAnyPrompt() {
        let prompt = "Bau \"V-3\" & räum %PATH% auf ^ jetzt\nzweite Zeile – äöü"
        XCTAssertEqual(decide(claudeExe, ["-p", prompt], text: true),
                       .start(executable: claudeExe.path, arguments: ["-p", prompt]))
    }

    func testPosixStartsAsItIs() {
        let tool = AIRunner.FoundTool(path: "/usr/local/bin/codex", kind: .executable)
        let long = String(repeating: "x", count: 40_000)
        XCTAssertEqual(decide(tool, [long], text: true, style: .posix), .start(executable: tool.path, arguments: [long]))
        // a script link doesn't exist there; should one come along, it starts as before
        let script = AIRunner.FoundTool(path: "/h/codex.cmd", kind: .script)
        XCTAssertEqual(decide(script, ["x"], text: true, style: .posix), .start(executable: script.path, arguments: ["x"]))
    }

    func testTooLongForWindows() {
        // command line: the program, a space, the prompt (no spaces: not quoted)
        let room = AIRunner.windowsCommandLineLimit - claudeExe.path.count - 1
        let fits = String(repeating: "x", count: room)
        XCTAssertEqual(decide(claudeExe, [fits], text: true), .start(executable: claudeExe.path, arguments: [fits]))
        let tooLong = fits + "x"
        XCTAssertEqual(decide(claudeExe, [tooLong], text: true),
                       .refuse("Der Auftrag ist für Windows zu lang (32001 Zeichen, höchstens 32 000). Bitte das Vorhaben "
                               + "kürzen oder die Sitzung ohne Auftrag starten."))
    }

    func testWindowsQuotingAsTheCRuntimeReadsIt() {
        XCTAssertEqual(AIRunner.windowsQuoted("abc"), "abc")
        XCTAssertEqual(AIRunner.windowsQuoted(""), "\"\"")
        XCTAssertEqual(AIRunner.windowsQuoted("a b"), "\"a b\"")
        XCTAssertEqual(AIRunner.windowsQuoted(#"sag "hallo""#), #""sag \"hallo\"""#)
        XCTAssertEqual(AIRunner.windowsQuoted(#"C:\x y\"#), #""C:\x y\\""#)
        XCTAssertEqual(AIRunner.windowsQuoted(#"a\\"b"#), #""a\\\\\"b""#)
        XCTAssertEqual(AIRunner.windowsQuoted(#"C:\pfad\ohne"#), #"C:\pfad\ohne"#)
        XCTAssertEqual(AIRunner.windowsCommandLine(executable: #"C:\a b\x.exe"#, arguments: ["-p", "1 2"]),
                       #""C:\a b\x.exe" -p "1 2""#)
    }

    /// No character a model name may hold is one `cmd.exe` interprets – so model arguments may go to a script link.
    func testNoModelNameCharacterIsInterpretedByCmd() {
        for value in UInt32(0)...UInt32(0x24F) {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let char = Character(scalar)
            guard ModelName("a\(char)b") != nil || ModelName("\(char)") != nil else { continue }
            XCTAssertFalse(AIRunner.cmdInterpretedCharacters.contains(char), "U+\(String(value, radix: 16))")
            XCTAssertFalse(char.isWhitespace, "U+\(String(value, radix: 16))")
            XCTAssertFalse(AIRunner.hasCmdInterpretedCharacter("a\(char)b"), "U+\(String(value, radix: 16))")
        }
        for char in "&|<>^%!\"() \t" {
            XCTAssertNil(ModelName("a\(char)b"), String(char))
        }
    }

    func testCanTakePrompt() {
        XCTAssertTrue(AIRunner.canTakePrompt(claudeExe, style: .windows))
        XCTAssertFalse(AIRunner.canTakePrompt(npmCodex, style: .windows))
        XCTAssertTrue(AIRunner.canTakePrompt(npmCodex, style: .posix))
    }

    func testToolName() {
        XCTAssertEqual(AIRunner.toolName(npmCodex.path), "codex")
        XCTAssertEqual(AIRunner.toolName("/usr/local/bin/agy"), "agy")
        XCTAssertEqual(AIRunner.toolName(#"D:\tools\gh.exe"#), "gh")
    }

    // MARK: reviewer choice

    private let builtWithClaude = [DeveloperSession(drive: .claude)]
    private let agyExe = AIRunner.FoundTool(path: #"C:\Users\anna\AppData\Local\agy\bin\agy.exe"#, kind: .executable)

    func testReviewerSkipsAScriptLinkUnderWindows() {
        let tools: [DriveKind: AIRunner.FoundTool] = [.claude: claudeExe, .codex: npmCodex, .agy: agyExe]
        XCTAssertEqual(AIRunner.reviewerPick(sessions: builtWithClaude, configured: .codex, tools: tools, style: .windows),
                       .chosen(.agy))
        // the same tools under POSIX (no script links there): the configured reviewer, as before
        XCTAssertEqual(AIRunner.reviewerPick(sessions: builtWithClaude, configured: .codex, tools: tools, style: .posix),
                       .chosen(.codex))
    }

    func testNoReviewerCanTakeThePrompt() {
        let tools: [DriveKind: AIRunner.FoundTool] = [.claude: claudeExe, .codex: npmCodex]
        let pick = AIRunner.reviewerPick(sessions: builtWithClaude, configured: .codex, tools: tools, style: .windows)
        XCTAssertEqual(pick, .noneCanTakePrompt(scriptOnly: [.codex]))
        let said = AIRunner.noReviewerCanTakePromptMessage(scriptOnly: [.codex])
        XCTAssertEqual(said.message,
                       "Keine Prüf-KI eines anderen Herstellers kann hier einen Auftrag annehmen (codex ist nur als Skript-Verknüpfung installiert).")
        XCTAssertEqual(said.hint, "Bitte `codex` über das Installationsprogramm des Herstellers oder über winget installieren.")
        let two = AIRunner.noReviewerCanTakePromptMessage(scriptOnly: [.codex, .agy])
        XCTAssertEqual(two.message,
                       "Keine Prüf-KI eines anderen Herstellers kann hier einen Auftrag annehmen (codex, agy sind nur als Skript-Verknüpfung installiert).")
        XCTAssertEqual(two.hint, "Bitte `codex`, `agy` über das Installationsprogramm des Herstellers oder über winget installieren.")
    }

    func testReviewerChoiceWithoutScriptLinksIsAsBefore() {
        // nothing installed: the configured one (its own sentence „nicht installiert“ follows), as DriveRules says
        for configured in [DriveKind.codex, .agy, .claude, .copilot] {
            for sessions in [builtWithClaude, [DeveloperSession(drive: .codex)], [], [DeveloperSession(drive: .claude),
                                                                                     DeveloperSession(drive: .codex)]] {
                let before = DriveRules.defaultReviewer(forSessions: sessions, configured: configured)
                let now = AIRunner.reviewerPick(sessions: sessions, configured: configured, tools: [:], style: .windows)
                XCTAssertEqual(now, before.map(AIRunner.ReviewerPick.chosen) ?? .noneAllowed)
            }
        }
        // three vendors built on it: nobody may review, script links or not
        let all = [DeveloperSession(drive: .claude), DeveloperSession(drive: .codex), DeveloperSession(drive: .agy)]
        XCTAssertEqual(AIRunner.reviewerPick(sessions: all, configured: .codex, tools: [.codex: npmCodex], style: .windows),
                       .noneAllowed)
    }

    func testPromptProblemOnlyForAScriptLink() {
        let tools: [DriveKind: AIRunner.FoundTool] = [.claude: claudeExe, .codex: npmCodex]
        XCTAssertEqual(AIRunner.promptProblem(.codex, tools: tools, style: .windows),
                       AIRunner.scriptOnlyMessage(name: "codex", file: npmCodex.path))
        XCTAssertNil(AIRunner.promptProblem(.claude, tools: tools, style: .windows))
        XCTAssertNil(AIRunner.promptProblem(.agy, tools: tools, style: .windows), "not installed: its own sentence")
        XCTAssertNil(AIRunner.promptProblem(.codex, tools: tools, style: .posix))
    }

    // MARK: install folders and cmd.exe

    func testWindowsInstallFoldersAfterThePath() {
        let environment = [
            "Path": #"C:\Windows\system32"#,
            "LOCALAPPDATA": #"C:\Users\anna\AppData\Local"#,
            "AppData": #"C:\Users\anna\AppData\Roaming"#,
            "ProgramFiles": #"C:\Program Files"#
        ]
        XCTAssertEqual(AIRunner.searchPaths(environment: environment, home: #"C:\Users\anna"#, style: .windows), [
            #"C:\Windows\system32"#,
            #"C:\Users\anna\.local\bin"#,
            #"C:\Users\anna\AppData\Local\agy\bin"#,
            #"C:\Users\anna\AppData\Roaming\npm"#,
            #"C:\Users\anna\AppData\Local\Microsoft\WinGet\Links"#,
            #"C:\Program Files\Git\cmd"#,
            #"C:\Program Files\GitHub CLI"#
        ])
        // a variable that is no Windows path is left out
        XCTAssertEqual(AIRunner.windowsInstallFolders(environment: ["APPDATA": "relativ"], home: "/h"), [])
    }

    func testCommandInterpreter() {
        XCTAssertEqual(AIRunner.commandInterpreter(environment: ["ComSpec": #"D:\Win\system32\cmd.exe"#]), #"D:\Win\system32\cmd.exe"#)
        XCTAssertEqual(AIRunner.commandInterpreter(environment: ["COMSPEC": #"C:\evil\other.exe"#, "SystemRoot": #"E:\Windows"#]),
                       #"E:\Windows\System32\cmd.exe"#)
        XCTAssertEqual(AIRunner.commandInterpreter(environment: [:]), #"C:\Windows\System32\cmd.exe"#)
    }

    #if os(Windows)
    // MARK: real starts (Windows CI only)

    private func tempFolder() throws -> URL {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A stub `claude.exe` (a copy of `rbtestkind`; with `argumente` it prints every argument on a line of its own)
    /// takes a prompt with `"`, `&`, `%PATH%`, `^`, a line break and umlauts unchanged as one argument.
    func testRealProgramGetsThePromptUnchanged() throws {
        let folder = try tempFolder()
        let stub = folder.appendingPathComponent("claude.exe")
        try FileManager.default.copyItem(atPath: try TestEnvironment.testChildPath(), toPath: stub.path)
        // rbtestkind wants its command first (the one-shot call of claude starts with `-p`): the start goes through
        // `launchDecision` and `Shell.run` – the way `runPrompt` takes – with `argumente` in front
        let prompt = "Bau \"V-3\" & räum %PATH% auf ^ jetzt\nzweite Zeile – äöü"
        let decision = AIRunner.launchDecisionHere(tool: AIRunner.FoundTool(path: stub.path, kind: .executable),
                                                   arguments: ["argumente", prompt], hasFreeText: true)
        guard case .start(let executable, let arguments) = decision else { return XCTFail("refused: \(decision)") }
        let result = Shell.run(executable: executable, arguments: arguments, cwd: folder.path, timeout: 20)
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        XCTAssertEqual(result.stdout.replacingOccurrences(of: "\r\n", with: "\n"), prompt + "\n")
    }

    /// `codex.cmd` and a prompt: refused, nothing starts; without a prompt it starts through cmd.exe.
    func testScriptLinkRefusedWithPromptAndStartedWithout() throws {
        let folder = try tempFolder()
        let marker = folder.appendingPathComponent("gestartet.txt")
        let script = folder.appendingPathComponent("codex.cmd")
        try Data("@echo gestartet>\"\(marker.path)\"\r\n@exit /b 7\r\n".utf8).write(to: script)
        let refused = AIRunner.runPrompt(drive: .codex, cwd: folder.path, prompt: "Hallo & tschüss", searchPaths: [folder.path])
        XCTAssertEqual(refused.exitCode, 126)
        XCTAssertTrue(refused.stderr.contains("nur als Skript-Verknüpfung installiert"), refused.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "nothing may start")
        let code = AIRunner.launchInteractive(drive: .codex, cwd: folder.path, searchPaths: [folder.path])
        XCTAssertEqual(code, 7)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }
    #endif
}
