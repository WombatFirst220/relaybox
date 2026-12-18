import Foundation
import XCTest
@testable import RelayboxCore

/// The picture in the clipboard under Windows (RF-42): PowerShell saves it to a temporary file of `rb`. Played on every
/// system with an injected runner; the real PowerShell runs only in the Windows CI (at the end).
final class WindowsClipboardTests: XCTestCase {
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-clip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func result(_ code: Int32, timedOut: Bool = false) -> GitSync.ShellResult {
        var r = GitSync.ShellResult(exitCode: code, stdout: "", stderr: "")
        r.timedOut = timedOut
        return r
    }

    func testTheScriptSavesAsPngToTheGivenPathAndQuotesItSafely() {
        let script = WindowsClipboard.script(savingTo: "C:\\Users\\Anna Maria\\AppData\\Local\\Temp\\relaybox-zwischenablage-1.png")
        XCTAssertTrue(script.contains("Get-Clipboard -Format Image"))
        XCTAssertTrue(script.contains(".Save('C:\\Users\\Anna Maria\\AppData\\Local\\Temp\\relaybox-zwischenablage-1.png', "
            + "[System.Drawing.Imaging.ImageFormat]::Png)"))
        XCTAssertTrue(script.contains("exit 3"))
        XCTAssertFalse(script.contains("\""))
        // a ' in the path is doubled – it can't end the string
        XCTAssertTrue(WindowsClipboard.script(savingTo: "C:\\O'Brien\\b.png").contains("'C:\\O''Brien\\b.png'"))
        XCTAssertEqual(Array(WindowsClipboard.arguments(savingTo: "C:\\t.png").prefix(3)), ["-NoProfile", "-NonInteractive", "-Command"])
        XCTAssertEqual(WindowsClipboard.arguments(savingTo: "C:\\t.png").count, 4)
        // the typographic single quotes PowerShell also accepts are doubled as well
        for quote in ["\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"] {
            XCTAssertTrue(WindowsClipboard.script(savingTo: "C:\\O\(quote)Brien\\b.png")
                .contains("'C:\\O\(quote)\(quote)Brien\\b.png'"), quote)
        }
    }

    func testUnderWindowsTheScriptGetsTheNativePath() {
        // Foundation may give `/C:/…` – .NET refuses that form
        XCTAssertEqual(WindowsClipboard.scriptPath("/C:/x/y.png", style: .windows), "C:\\x\\y.png")
        XCTAssertEqual(WindowsClipboard.scriptPath("C:\\x\\y.png", style: .windows), "C:\\x\\y.png")
        XCTAssertEqual(WindowsClipboard.scriptPath("/tmp/y.png", style: .posix), "/tmp/y.png")
        var script = ""
        _ = WindowsClipboard.readPNG(powershell: "C:\\ps.exe", temporaryFolder: URL(fileURLWithPath: "/C:/x"),
                                     style: .windows) { _, args, _ in
            script = args.last ?? ""
            return self.result(3)
        }
        XCTAssertTrue(script.contains(".Save('C:\\x\\relaybox-zwischenablage-"), script)
        XCTAssertFalse(script.contains("/"), script)
    }

    func testPowershellComesFromTheSystemFolderFirst() {
        let system = "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
        XCTAssertEqual(WindowsClipboard.powershellPath(environment: ["SystemRoot": "C:\\Windows"], exists: { $0 == system },
                                                       findBinary: { _ in "D:\\fremd\\powershell.exe" }), system)
        XCTAssertEqual(WindowsClipboard.powershellPath(environment: ["SYSTEMROOT": "C:\\Windows\\"], exists: { $0 == system },
                                                       findBinary: { _ in nil }), system)
        // not there, or no usable SystemRoot: what the search finds
        XCTAssertEqual(WindowsClipboard.powershellPath(environment: ["SystemRoot": "C:\\Windows"], exists: { _ in false },
                                                       findBinary: { _ in "C:\\PS\\powershell.exe" }), "C:\\PS\\powershell.exe")
        XCTAssertEqual(WindowsClipboard.powershellPath(environment: ["SystemRoot": "Windows"], exists: { _ in true },
                                                       findBinary: { _ in nil }), nil)
    }

    func testOutcomes() {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 0, timedOut: false, fileData: png), .image(png))
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 3, timedOut: false, fileData: nil), .noImage)
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 0, timedOut: false, fileData: nil), .noImage)
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 0, timedOut: false, fileData: Data()), .noImage)
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 1, timedOut: false, fileData: png), .unreadable)
        XCTAssertEqual(WindowsClipboard.outcome(exitCode: 0, timedOut: true, fileData: png), .unreadable)
        XCTAssertEqual(WindowsClipboard.unreadableMessage,
                       "Das Bild aus der Zwischenablage ließ sich nicht lesen (PowerShell fehlt oder ist gesperrt).")
    }

    func testReadingWritesToAFreshTemporaryFileAndRemovesIt() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
        var seenPath: String?
        var seenLimit: TimeInterval?
        let outcome = WindowsClipboard.readPNG(powershell: "C:\\ps.exe", temporaryFolder: tmp) { exe, args, limit in
            XCTAssertEqual(exe, "C:\\ps.exe")
            seenLimit = limit
            // the path stands in the script between single quotes
            let script = args.last ?? ""
            guard let start = script.range(of: ".Save('"), let end = script.range(of: "', [System", range: start.upperBound..<script.endIndex) else {
                XCTFail("kein Pfad im Skript")
                return self.result(1)
            }
            let path = String(script[start.upperBound..<end.lowerBound])
            seenPath = path
            try? png.write(to: URL(fileURLWithPath: path))
            return self.result(0)
        }
        XCTAssertEqual(outcome, .image(png))
        XCTAssertEqual(seenLimit, 15)
        let path = try XCTUnwrap(seenPath)
        XCTAssertTrue(path.hasPrefix(WindowsClipboard.scriptPath(tmp.path, style: .current)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "die Temp-Datei blieb liegen")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tmp.path), [])
    }

    func testWithoutPictureOrWithoutPowershell() {
        XCTAssertEqual(WindowsClipboard.readPNG(powershell: "C:\\ps.exe", temporaryFolder: tmp) { _, _, _ in self.result(3) }, .noImage)
        XCTAssertEqual(WindowsClipboard.readPNG(powershell: "C:\\ps.exe", temporaryFolder: tmp) { _, _, _ in self.result(1) }, .unreadable)
        XCTAssertEqual(WindowsClipboard.readPNG(powershell: "C:\\ps.exe", temporaryFolder: tmp) { _, _, _ in
            self.result(-1, timedOut: true)
        }, .unreadable)
        var ran = false
        XCTAssertEqual(WindowsClipboard.readPNG(powershell: nil, temporaryFolder: tmp) { _, _, _ in
            ran = true
            return self.result(0)
        }, .unreadable)
        XCTAssertFalse(ran)
    }

    #if os(Windows)
    /// The CI runner has nothing in its clipboard: the sentence „Kein Bild …“, not an error.
    func testWindowsAnEmptyClipboardHasNoPicture() {
        XCTAssertEqual(WindowsClipboard.readPNG(), .noImage)
    }
    #endif
}
