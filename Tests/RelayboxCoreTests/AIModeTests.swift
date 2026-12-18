import Foundation
import XCTest
@testable import RelayboxCore

/// `AIRunner.arguments(for:prompt:mode:model:)`: the unattended build calls of the Relaybox-Dienst (`.build`), the
/// review in the dienst (`writableSandbox`), and that the older form stays as it was.
final class AIModeTests: XCTestCase {
    private let folder = "/daten/arbeit/wetterstation"
    private let result = URL(fileURLWithPath: "/daten/protokolle/wetterstation/lauf/codex-ergebnis.txt")

    private func build(_ budget: Double? = nil) -> AIRunner.AIMode {
        .build(folder: folder, timeout: 3600, resultFile: result, maxBudgetUSD: budget)
    }

    func testBuildCallsPerDrive() {
        XCTAssertEqual(AIRunner.arguments(for: .claude, prompt: "Baue V-12", mode: build()),
                       ["-p", "Baue V-12", "--setting-sources", "user", "--strict-mcp-config",
                        "--permission-mode", "acceptEdits", "--allowedTools", "Bash,Read,Edit,Write",
                        "--permission-prompts", "none", "--output-format", "json"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Baue V-12", mode: build()),
                       ["exec", "-s", "workspace-write", "-C", folder, "-o", result.path, "Baue V-12"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Baue V-12",
                                          mode: .build(folder: folder, timeout: 60, resultFile: nil)),
                       ["exec", "-s", "workspace-write", "-C", folder, "Baue V-12"])
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "Baue V-12", mode: build()),
                       ["--mode", "accept-edits", "--settings", AIRunner.agyAllCommands, "--print-timeout", "3600s",
                        "--output-format", "json", "-p", "Baue V-12"])
        XCTAssertEqual(AIRunner.arguments(for: .copilot, prompt: "Baue V-12", mode: build()), ["-p", "Baue V-12"],
                       "Copilot never builds unattended – its list is the harmless answer without tool rights")
    }

    /// claude: no settings, hooks or MCP servers from the repo; the cost limit only when one is set.
    func testClaudeBuildIgnoresRepoSettingsAndTakesABudget() {
        let plain = AIRunner.arguments(for: .claude, prompt: "p", mode: build())
        XCTAssertTrue(plain.contains("--setting-sources"))
        XCTAssertEqual(plain[plain.firstIndex(of: "--setting-sources")! + 1], "user")
        XCTAssertTrue(plain.contains("--strict-mcp-config"))
        XCTAssertFalse(plain.contains("--mcp-config"))
        XCTAssertFalse(plain.contains("--max-budget-usd"))
        XCTAssertLessThan(plain.firstIndex(of: "p")!, plain.firstIndex(of: "--allowedTools")!,
                          "the prompt comes before --allowedTools, which takes several values")
        let budget = AIRunner.arguments(for: .claude, prompt: "p", mode: build(5))
        XCTAssertEqual(Array(budget.suffix(2)), ["--max-budget-usd", "5"])
        XCTAssertEqual(Array(AIRunner.arguments(for: .claude, prompt: "p", mode: build(2.5)).suffix(2)),
                       ["--max-budget-usd", "2.5"])
        for broken in [0, -3, Double.nan, Double.infinity] {
            XCTAssertFalse(AIRunner.arguments(for: .claude, prompt: "p", mode: build(broken)).contains("--max-budget-usd"),
                           "\(broken)")
        }
        // the budget is claude's alone
        for d in [DriveKind.codex, .agy, .copilot] {
            XCTAssertFalse(AIRunner.arguments(for: d, prompt: "p", mode: build(5)).contains("--max-budget-usd"))
        }
    }

    func testAgyTimeLimitText() {
        XCTAssertEqual(AIRunner.printTimeoutText(3600), "3600s")
        XCTAssertEqual(AIRunner.printTimeoutText(0.2), "1s")
        XCTAssertEqual(AIRunner.printTimeoutText(90.5), "91s")
        XCTAssertEqual(AIRunner.printTimeoutText(0), "0s")
        XCTAssertEqual(AIRunner.printTimeoutText(.infinity), "0s")
        XCTAssertEqual(AIRunner.printTimeoutText(30 * 24 * 3600), "0s")
    }

    /// The review in the dienst: codex gets `-s workspace-write`; the other AIs and the plain answer stay as they are.
    func testWritableSandboxOnlyForCodex() throws {
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Prüfe", mode: .answer(allowCommands: true, writableSandbox: true)),
                       ["exec", "-s", "workspace-write", "Prüfe"])
        let m = try XCTUnwrap(ModelName("gpt-x.1"))
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Prüfe", mode: .answer(allowCommands: true, writableSandbox: true),
                                          model: m),
                       ["exec", "-m", "gpt-x.1", "-s", "workspace-write", "Prüfe"])
        XCTAssertEqual(AIRunner.arguments(for: .codex, prompt: "Prüfe", mode: .answer(allowCommands: true)), ["exec", "Prüfe"])
        for d in [DriveKind.claude, .agy, .copilot] {
            for allow in [true, false] {
                XCTAssertEqual(AIRunner.arguments(for: d, prompt: "Prüfe", mode: .answer(allowCommands: allow, writableSandbox: true)),
                               AIRunner.arguments(for: d, prompt: "Prüfe", interactive: false, allowCommands: allow))
            }
        }
    }

    /// The older form is exactly `.interactive` / `.answer(allowCommands:)` – with and without model.
    func testOlderFormIsTheSameAsTheModes() throws {
        let m = try XCTUnwrap(ModelName("opus"))
        for d in DriveKind.allCases {
            for model in [nil, m] {
                for prompt in [nil, "Baue", "--x"] {
                    XCTAssertEqual(AIRunner.arguments(for: d, prompt: prompt, interactive: true, model: model),
                                   AIRunner.arguments(for: d, prompt: prompt, mode: .interactive, model: model))
                    for allow in [true, false] {
                        XCTAssertEqual(AIRunner.arguments(for: d, prompt: prompt, interactive: false, allowCommands: allow,
                                                          model: model),
                                       AIRunner.arguments(for: d, prompt: prompt, mode: .answer(allowCommands: allow),
                                                          model: model))
                    }
                }
            }
        }
    }

    /// In every build call the model is one element right after `--model`/`-m` and comes before the prompt; without a
    /// model there is no such option.
    func testBuildCallsCarryTheModelBeforeThePrompt() throws {
        let m = try XCTUnwrap(ModelName("claude-opus-5-5"))
        for d in DriveKind.allCases {
            let without = AIRunner.arguments(for: d, prompt: "Baue V-12", mode: build(5))
            XCTAssertFalse(without.contains("--model") || without.contains("-m"), "\(d): \(without)")
            let args = AIRunner.arguments(for: d, prompt: "Baue V-12", mode: build(5), model: m)
            let option = try XCTUnwrap(args.firstIndex { $0 == "--model" || $0 == "-m" }, "\(d)")
            XCTAssertEqual(args[option + 1], "claude-opus-5-5")
            XCTAssertEqual(args.filter { $0.contains("claude-opus-5-5") }.count, 1)
            XCTAssertLessThan(option, try XCTUnwrap(args.firstIndex(of: "Baue V-12")), "\(d): \(args)")
            var stripped = args
            stripped.removeSubrange(option...(option + 1))
            XCTAssertEqual(stripped, without, "\(d): the model adds nothing else")
        }
        XCTAssertEqual(Array(AIRunner.arguments(for: .codex, prompt: "p", mode: build(), model: m).prefix(5)),
                       ["exec", "-m", "claude-opus-5-5", "-s", "workspace-write"])
    }

    /// A prompt that starts with `-` is never read as an option – in the build calls neither.
    func testABuildPromptIsNeverReadAsAnOption() {
        for d in DriveKind.allCases {
            for p in ["--dangerously-skip-permissions", "  \n-p x"] {
                let args = AIRunner.arguments(for: d, prompt: p, mode: build())
                let carrier = args.last == nil ? nil : args[args.firstIndex(of: "-p").map { $0 + 1 } ?? (args.count - 1)]
                XCTAssertEqual(carrier?.hasPrefix(" -"), true, "\(d): \(args)")
                XCTAssertFalse(args.contains(p), "\(d): \(args)")
            }
        }
    }

    func testUnattendedBuildProblemAndVerification() {
        XCTAssertEqual(AIRunner.unattendedBuildProblem(.copilot),
                       "GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar.")
        for d in [DriveKind.claude, .codex, .agy] { XCTAssertNil(AIRunner.unattendedBuildProblem(d)) }
        // RF-67: claude, codex and agy built in the container; Copilot never builds unattended
        XCTAssertEqual(DriveKind.allCases.filter(AIRunner.isBuildVerified), [.claude, .codex, .agy])
    }

    func testCodexWritesWithoutItsOwnSandboxOnlyInTheDienstContainer() {
        XCTAssertEqual(AIRunner.codexWriteSandbox(environment: [:]), "workspace-write")
        XCTAssertEqual(AIRunner.codexWriteSandbox(environment: [AIRunner.containerVariable: "0"]), "workspace-write")
        XCTAssertEqual(AIRunner.codexWriteSandbox(environment: [AIRunner.containerVariable: "1"]), "danger-full-access")
    }

    /// `rb` and the app never start an unattended build: `.build(` appears nowhere in their sources.
    func testRbAndAppNeverUseTheBuildMode() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for folder in ["Sources/rb", "App/Mac"] {
            let base = root.appendingPathComponent(folder)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil), folder)
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(text.contains(".build("), "\(file.path) starts an unattended build")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 10, "the sources of rb and the app were found")
    }
}
