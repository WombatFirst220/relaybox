import Foundation

/// The picture in the clipboard under Windows (`rb` › Screenshot an ein Vorhaben): Windows PowerShell saves it as PNG to
/// a temporary file of its own (`Get-Clipboard -Format Image`, `.Save(…, Png)`), `rb` reads that file and removes it.
/// The steps are pure functions with an injected runner, so every case is tested on every system.
/// [Spike RF-35 (f): Windows PowerShell 5.1 (STA) kennt `Get-Clipboard -Format Image` und speichert ein Bild als PNG;
/// mit einem echten Bildschirmfoto von Hand in RF-47]
public enum WindowsClipboard {
    /// How long PowerShell may take (it starts slowly the first time).
    public static let limit: TimeInterval = 15
    /// The exit code the script ends with when there is no picture in the clipboard.
    static let noImageExitCode: Int32 = 3

    /// What reading the clipboard gave.
    public enum Outcome: Equatable, Sendable {
        case image(Data)
        /// No picture in the clipboard.
        case noImage
        /// PowerShell is missing, blocked, failed or didn't answer in time.
        case unreadable
    }

    /// The sentence for `.unreadable`.
    public static let unreadableMessage =
        "Das Bild aus der Zwischenablage ließ sich nicht lesen (PowerShell fehlt oder ist gesperrt)."

    /// The characters PowerShell takes for a single quote: `'` and the typographic ones (U+2018–U+201B).
    static let singleQuotes: Set<Character> = ["\u{27}", "\u{2018}", "\u{2019}", "\u{201A}", "\u{201B}"]

    /// `text` as a single-quoted PowerShell string: every character PowerShell takes for a single quote is doubled, so
    /// none can end the string (a user name such as `O’Brien` in the temporary folder).
    static func singleQuoted(_ text: String) -> String {
        var out = "'"
        for c in text {
            out.append(c)
            if singleQuotes.contains(c) { out.append(c) }
        }
        return out + "'"
    }

    /// The script for `-Command`: exit 3 without a picture, exit 0 after saving it to `path`. `path` is a temporary
    /// path of `rb`, never text from the pool; it stands in a single-quoted string (`singleQuoted`), and the script
    /// contains no `"`.
    public static func script(savingTo path: String) -> String {
        let quoted = singleQuoted(path)
        return "$ErrorActionPreference = 'Stop'; "
            + "Add-Type -AssemblyName System.Windows.Forms, System.Drawing; "
            + "$bild = Get-Clipboard -Format Image; "
            + "if ($null -eq $bild) { exit \(noImageExitCode) }; "
            + "$bild.Save(\(quoted), [System.Drawing.Imaging.ImageFormat]::Png); "
            + "exit 0"
    }

    /// The arguments for `powershell.exe` (Windows PowerShell – `Get-Clipboard -Format Image` exists only there).
    public static func arguments(savingTo path: String) -> [String] {
        ["-NoProfile", "-NonInteractive", "-Command", script(savingTo: path)]
    }

    /// Where Windows PowerShell lies: `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe` when it is there
    /// (never a `powershell.exe` from the current folder or a folder someone put first in `PATH`), else what
    /// `findBinary` finds. Nil: none.
    public static func powershellPath(environment: [String: String], exists: (String) -> Bool,
                                      findBinary: (String) -> String?) -> String? {
        let root = environment.first { $0.key.caseInsensitiveCompare("SystemRoot") == .orderedSame }?.value ?? ""
        if PathRules.isAbsolute(root, style: .windows) {
            let trimmed = root.hasSuffix("\\") ? String(root.dropLast()) : root
            let candidate = trimmed + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
            if exists(candidate) { return candidate }
        }
        return findBinary("powershell.exe")
    }

    /// What the run means: exit 0 with a PNG in the file → the picture; exit 3, or exit 0 without a picture → none;
    /// anything else (also a time limit) → unreadable.
    public static func outcome(exitCode: Int32, timedOut: Bool, fileData: Data?) -> Outcome {
        if timedOut { return .unreadable }
        if exitCode == noImageExitCode { return .noImage }
        guard exitCode == 0 else { return .unreadable }
        guard let fileData, !fileData.isEmpty else { return .noImage }
        return .image(fileData)
    }

    /// The path of the temporary file as the script gets it: under Windows as .NET wants it (`C:\\…`, never Foundation's
    /// `/C:/…`, which `Image.Save` refuses), elsewhere as it is (the tests play the run there).
    static func scriptPath(_ path: String, style: PathStyle) -> String {
        style == .windows ? PathRules.windowsNativePath(path) : path
    }

    /// Reads the picture: runs PowerShell (`run(executable, arguments, limit)`) with a fresh temporary path, reads the
    /// file and removes it again – also when something went wrong.
    public static func readPNG(powershell: String?, temporaryFolder: URL, style: PathStyle = .current,
                               run: (String, [String], TimeInterval) -> GitSync.ShellResult) -> Outcome {
        guard let powershell else { return .unreadable }
        let file = temporaryFolder.appendingPathComponent("relaybox-zwischenablage-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        let result = run(powershell, arguments(savingTo: scriptPath(file.path, style: style)), limit)
        return outcome(exitCode: result.exitCode, timedOut: result.timedOut, fileData: try? Data(contentsOf: file))
    }

    #if !os(iOS)
    /// `readPNG` with the real PowerShell and `Shell.run`.
    public static func readPNG() -> Outcome {
        let environment = ProcessInfo.processInfo.environment
        let powershell = powershellPath(environment: environment, exists: { FileManager.default.fileExists(atPath: $0) },
                                        findBinary: { AIRunner.findExecutable($0) })
        return readPNG(powershell: powershell, temporaryFolder: FileManager.default.temporaryDirectory) { exe, args, limit in
            Shell.run(executable: exe, arguments: args, timeout: limit)
        }
    }
    #endif
}
