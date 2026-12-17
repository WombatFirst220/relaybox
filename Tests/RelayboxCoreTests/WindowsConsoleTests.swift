import Foundation
import XCTest
@testable import RelayboxCore

/// `rb` without the cockpit under Windows (RF-37), as far as it is pure and runs on every system: the line from the
/// console, the hint for a window that isn't a terminal, `rb install` (search path of the user account), the example
/// pool path and the help text.
final class WindowsConsoleTests: XCTestCase {
    // MARK: console line (ReadConsoleW)

    func testConsoleLineWithoutLineEndAndWithUmlauts() {
        XCTAssertEqual(ConsoleLine.decode(Array("Größe prüfen – äöü\r\n".utf16)), "Größe prüfen – äöü")
        XCTAssertEqual(ConsoleLine.decode(Array("j\n".utf16)), "j")
        XCTAssertEqual(ConsoleLine.decode(Array("ohne Ende".utf16)), "ohne Ende")
        XCTAssertEqual(ConsoleLine.decode(Array("\r\n".utf16)), "", "an empty answer is no end of input")
        // an emoji comes as a surrogate pair
        XCTAssertEqual(ConsoleLine.decode(Array("🚀\r\n".utf16)), "🚀")
    }

    func testConsoleLineEndOfInput() {
        XCTAssertNil(ConsoleLine.decode([]))
        XCTAssertNil(ConsoleLine.decode([0x1A, 0x0D, 0x0A]), "Ctrl-Z at the start ends the input")
        XCTAssertEqual(ConsoleLine.decode([0x61, 0x1A, 0x0D, 0x0A]), "a\u{1A}", "Ctrl-Z later is text")
    }

    // MARK: no terminal

    func testNotATerminalHintOnlyUnderWindowsAndOnlyWithoutAnyConsole() {
        let hint = "Hinweis: Dieses Fenster meldet sich nicht als Terminal – das Cockpit startet in Windows Terminal, "
            + "PowerShell oder der Eingabeaufforderung."
        XCTAssertEqual(ConsoleNotice.notATerminal(stdin: false, stdout: false, stderr: false, style: .windows), hint)
        // output into a file from a real console: no hint
        XCTAssertNil(ConsoleNotice.notATerminal(stdin: true, stdout: false, stderr: true, style: .windows))
        XCTAssertNil(ConsoleNotice.notATerminal(stdin: false, stdout: true, stderr: false, style: .windows))
        XCTAssertNil(ConsoleNotice.notATerminal(stdin: false, stdout: false, stderr: false, style: .posix))
    }

    func testConsoleStateCanBeTakenAndPutBack() {
        // POSIX: nothing changes; the call must not fail without a terminal (tests run without one)
        Console.restore(Console.saveState())
        #if !os(Windows)
        XCTAssertTrue(Console.virtualTerminalEnabled)
        #endif
    }

    // MARK: rb install under Windows

    private let folder = "C:\\Users\\anna\\AppData\\Local\\Programs\\Relaybox"

    func testInstallAddsTheFolderAtTheEnd() {
        XCTAssertEqual(UserSearchPath.step(folder: folder, userValue: "%USERPROFILE%\\bin;D:\\Werkzeuge", processPath: "C:\\Windows"),
                       .write("%USERPROFILE%\\bin;D:\\Werkzeuge;" + folder))
        XCTAssertEqual(UserSearchPath.step(folder: folder, userValue: "D:\\Werkzeuge;", processPath: ""),
                       .write("D:\\Werkzeuge;" + folder), "a ; at the end is reused")
        XCTAssertEqual(UserSearchPath.step(folder: folder, userValue: "", processPath: ""), .write(folder))
    }

    func testInstallFindsTheFolderAlreadyThere() {
        XCTAssertEqual(UserSearchPath.step(folder: folder, userValue: "D:\\Werkzeuge;" + folder.lowercased() + "\\", processPath: ""),
                       .already)
        // in the search path of this process (e.g. the machine's Path): nothing to write either
        XCTAssertEqual(UserSearchPath.step(folder: folder, userValue: "D:\\Werkzeuge", processPath: "C:\\Windows;" + folder),
                       .already)
    }

    func testInstallProgramFolderInWindowsForm() {
        XCTAssertEqual(UserSearchPath.programFolder(ofExecutable: folder + "\\rb.exe"), folder)
        XCTAssertEqual(UserSearchPath.programFolder(ofExecutable: "/C:/Users/anna/AppData/Local/Programs/Relaybox/rb.exe"), folder)
        XCTAssertEqual(UserSearchPath.programFolder(ofExecutable: "C:\\rb.exe"), "C:\\")
    }

    func testInstallSentences() {
        XCTAssertEqual(UserSearchPath.addedMessage(folder: folder),
                       "Befehl `rb` eingerichtet: \(folder) steht jetzt im Suchpfad (PATH). Bitte ein neues Terminal öffnen.")
        XCTAssertEqual(UserSearchPath.alreadyMessage(folder: folder), "Befehl `rb` ist schon eingerichtet: \(folder)")
        XCTAssertEqual(UserSearchPath.failedMessage(folder: folder, reason: "Fehler 5 beim Schreiben von Path"),
                       "Der Suchpfad (PATH) ließ sich nicht ändern (Fehler 5 beim Schreiben von Path). Bitte \(folder) von Hand "
                       + "unter „Umgebungsvariablen für dieses Konto bearbeiten“ eintragen.")
    }

    // MARK: texts

    func testExamplePoolPathInWindowsStyle() {
        let home = "C:\\Users\\anna"
        let kDrive = PoolMigration.DetectedFolder(service: "kDrive", path: "C:\\Users\\anna\\kDrive")
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [kDrive], home: home, style: .windows), "\"~\\kDrive\\Relaybox-Pool\"")
        let outside = PoolMigration.DetectedFolder(service: "Syncthing", path: "D:\\Sync")
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [outside], home: home, style: .windows), "\"D:\\Sync\\Relaybox-Pool\"")
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [], home: home, style: .windows), "<dein Sync-Ordner>\\Relaybox-Pool")
        // Foundation's forms of the same folders (`/C:/…`, `C:/…`) give the same line
        for written in ["/C:/Users/anna/kDrive", "C:/Users/anna/kDrive"] {
            let folder = PoolMigration.DetectedFolder(service: "kDrive", path: written)
            XCTAssertEqual(PoolMigration.examplePoolPath(detected: [folder], home: home, style: .windows),
                           "\"~\\kDrive\\Relaybox-Pool\"", written)
        }
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [PoolMigration.DetectedFolder(service: "Syncthing", path: "/D:/Sync")],
                                                     home: home, style: .windows), "\"D:\\Sync\\Relaybox-Pool\"")
        // POSIX as before
        let posix = PoolMigration.DetectedFolder(service: "Nextcloud", path: "/home/anna/Nextcloud")
        XCTAssertEqual(PoolMigration.examplePoolPath(detected: [posix], home: "/home/anna", style: .posix), "~/Nextcloud/Relaybox-Pool")
    }

    func testHelpNamesRbInstallForEverySystemAndNoUnixPath() {
        XCTAssertTrue(CLIHelp.body.contains("rb install                     rb in den Suchpfad bringen\n"
            + String(repeating: " ", count: 35) + "(macOS: Verknüpfung, Linux: Kopie, Windows: PATH-Eintrag)"))
        for unix in ["~/", "/usr/", "/bin", ".local", "/opt/", "$HOME"] {
            XCTAssertFalse(CLIHelp.body.contains(unix), unix)
        }
    }
}
