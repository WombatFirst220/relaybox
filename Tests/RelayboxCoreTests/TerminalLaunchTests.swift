import Foundation
import XCTest
@testable import RelayboxCore

/// Hält fest, dass Projektnamen und Ordner aus dem Pool beim Start von `rb` im Terminal unverändert als je ein
/// Argument ankommen – über die Shell und über AppleScript. Startet kein Terminal und braucht keine Freigabe.
final class TerminalLaunchTests: XCTestCase {
    static let names = [
        "O'Brien App",
        "Mein \"Projekt\"",
        "back\\slash",
        "$HOME `id` $(id)",
        "Zeile eins\nZeile\tzwei",
        "Größe – ü",
        "a;b&&c|d>e",
        "'; rm -rf x; '",
    ]

    // Windows: startet /bin/sh; TerminalLaunch gehört zur Mac-App – ausgenommen.
    #if !os(Windows)
    func testShellQuoteKeepsEveryNameAsOneArgument() {
        for name in Self.names {
            let r = Shell.run(executable: "/bin/sh", arguments: ["-c", "printf '%s\\n' " + TerminalLaunch.shellQuote(name)])
            XCTAssertEqual(r.exitCode, 0, name)
            XCTAssertEqual(r.stdout, name + "\n", name)
        }
    }
    #endif

    // Windows: startet /bin/sh; TerminalLaunch gehört zur Mac-App – ausgenommen.
    #if !os(Windows)
    func testCommandLineQuotesEveryPart() {
        XCTAssertEqual(
            TerminalLaunch.commandLine(rbPath: "/Apps/Relay box/rb", folder: "/p/O'Brien", project: "O'Brien", args: ["start", "V-3"]),
            "cd '/p/O'\\''Brien' && '/Apps/Relay box/rb' '-p' 'O'\\''Brien' 'start' 'V-3'"
        )
        // the shell sees exactly the parts the app meant, whatever the name contains
        for name in Self.names {
            let cmd = TerminalLaunch.commandLine(rbPath: "/bin/echo", folder: "/", project: name, args: ["start"])
                .replacingOccurrences(of: "'/bin/echo'", with: "printf '%s|'")
            let r = Shell.run(executable: "/bin/sh", arguments: ["-c", cmd])
            XCTAssertEqual(r.stdout, "-p|\(name)|start|", name)
        }
    }
    #endif

    func testAppleScriptAndCommandFileText() {
        let cmd = TerminalLaunch.commandLine(rbPath: "/x/rb", folder: "/p", project: "Mein \"Projekt\"", args: [])
        XCTAssertEqual(TerminalLaunch.appleScript(running: cmd), """
            tell application "Terminal"
                activate
                do script "cd '/p' && '/x/rb' '-p' 'Mein \\"Projekt\\"'"
            end tell
            """)
        XCTAssertEqual(TerminalLaunch.commandFile(running: "cd '/p' && 'rb'"),
                       "#!/bin/sh\nrm -f \"$0\"\nexec \"${SHELL:-/bin/zsh}\" -l -c 'cd '\\''/p'\\'' && '\\''rb'\\'''\n")
    }

    // Windows: startet /bin/sh; TerminalLaunch gehört zur Mac-App – ausgenommen.
    #if !os(Windows)
    /// The `.command` file hands the line to a shell that again sees every name as one argument.
    func testCommandFileRunsTheLineUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (i, name) in Self.names.enumerated() {
            let cmd = "printf '%s|' " + TerminalLaunch.shellQuote(name)
            let file = dir.appendingPathComponent("\(i).command")
            // run it with a plain sh instead of the user's login shell (no profile files in a test)
            let body = TerminalLaunch.commandFile(running: cmd)
                .replacingOccurrences(of: "exec \"${SHELL:-/bin/zsh}\" -l -c", with: "exec /bin/sh -c")
            try body.write(to: file, atomically: true, encoding: .utf8)
            let r = Shell.run(executable: "/bin/sh", arguments: [file.path])
            XCTAssertEqual(r.stdout, name + "|", name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the file deletes itself")
        }
    }
    #endif

    /// Only programs that run `.command` files count as terminal programs – not every text editor that opens them.
    func testRunsCommandFilesOnlyForTerminalPrograms() {
        // as in the Info.plist of Terminal.app, of a third-party terminal and of text programs
        let terminal: [[String: Any]] = [["CFBundleTypeRole": "Shell", "LSItemContentTypes": ["com.apple.terminal.shell-script"]]]
        let otherTerminal: [[String: Any]] = [["CFBundleTypeRole": "Editor", "CFBundleTypeExtensions": ["Command", "tool", "sh"]],
                                              ["CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["public.data"]]]
        let textEdit: [[String: Any]] = [["CFBundleTypeRole": "Editor", "LSItemContentTypes": ["public.plain-text"]],
                                         ["CFBundleTypeRole": "Viewer", "LSItemContentTypes": ["public.data"]]]
        let codeEditor: [[String: Any]] = [["CFBundleTypeRole": "Editor", "LSItemContentTypes": ["public.shell-script", "public.script"]]]
        XCTAssertTrue(TerminalLaunch.runsCommandFiles(documentTypes: terminal))
        XCTAssertTrue(TerminalLaunch.runsCommandFiles(documentTypes: otherTerminal))
        XCTAssertFalse(TerminalLaunch.runsCommandFiles(documentTypes: textEdit))
        XCTAssertFalse(TerminalLaunch.runsCommandFiles(documentTypes: codeEditor))
        XCTAssertFalse(TerminalLaunch.runsCommandFiles(documentTypes: []))
    }

    #if os(macOS)
    /// AppleScript gives the masked command line back unchanged (`return "…"` starts no terminal).
    func testAppleScriptKeepsTheCommandLine() {
        for name in Self.names {
            let cmd = TerminalLaunch.commandLine(rbPath: "/Applications/Relaybox.app/Contents/MacOS/rb",
                                                 folder: "/Users/x/Projekte/\(name)", project: name, args: ["start", "V-1"])
            let r = Shell.run(executable: "/usr/bin/osascript",
                              arguments: ["-e", "return \"" + TerminalLaunch.appleScriptEscape(cmd) + "\""])
            XCTAssertEqual(r.exitCode, 0, "\(name): \(r.stderr)")
            XCTAssertEqual(r.stdout, cmd + "\n", name)
        }
    }
    #endif
}
