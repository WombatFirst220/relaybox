import Foundation

/// Bildet den Aufruf, mit dem die Mac-App `rb` in einem Terminal-Fenster startet: die Befehlszeile für die Shell,
/// den AppleScript-Text für Terminal.app und – als Ausweichweg ohne Apple Events – den Inhalt einer `.command`-Datei.
///
/// Projektname und Ordner kommen aus dem Pool und fließen in eine Befehlszeile. Jeder Teil wird deshalb einzeln in
/// `'…'` gesetzt (nichts darin wird von der Shell ausgewertet) und für AppleScript werden `\` und `"` maskiert.
/// Reine Funktionen ohne Seiteneffekte, damit Tests genau das festhalten können.
public enum TerminalLaunch {
    /// Setzt `s` für eine POSIX-Shell in einfache Anführungszeichen; ein `'` darin wird zu `'\''`.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// `cd '<Ordner>' && '<rb>' '-p' '<Projekt>' '<Argument>' …`
    public static func commandLine(rbPath: String, folder: String, project: String, args: [String]) -> String {
        let parts = [rbPath, "-p", project] + args
        return "cd \(shellQuote(folder)) && " + parts.map(shellQuote).joined(separator: " ")
    }

    /// Maskiert `\` und `"`, damit `s` unverändert in einem AppleScript-Text in `"…"` steht.
    public static func appleScriptEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Das AppleScript, das Terminal.app nach vorn holt und `command` in einem neuen Fenster ausführt.
    public static func appleScript(running command: String) -> String {
        """
        tell application "Terminal"
            activate
            do script "\(appleScriptEscape(command))"
        end tell
        """
    }

    /// Ob ein Programm `.command`-Dateien ausführt (ein Terminal-Programm) und sie nicht nur anzeigt oder bearbeitet.
    /// `documentTypes` ist `CFBundleDocumentTypes` aus seiner `Info.plist`. Gefragt nach Programmen, die eine
    /// `.command`-Datei öffnen können, nennt macOS auch Textprogramme (TextEdit, Word, Xcode …), die jede Textdatei
    /// nehmen: Zählt nur, wer die Endung `command` selbst nennt, den Typ `com.apple.terminal.shell-script` oder die
    /// Rolle „Shell“.
    public static func runsCommandFiles(documentTypes: [[String: Any]]) -> Bool {
        documentTypes.contains { type in
            let extensions = (type["CFBundleTypeExtensions"] as? [String]) ?? []
            let contentTypes = (type["LSItemContentTypes"] as? [String]) ?? []
            return extensions.contains { $0.lowercased() == "command" }
                || contentTypes.contains("com.apple.terminal.shell-script")
                || (type["CFBundleTypeRole"] as? String) == "Shell"
        }
    }

    /// Inhalt einer `.command`-Datei, die `command` in einer Login-Shell des Nutzers ausführt und sich beim Start
    /// selbst löscht.
    public static func commandFile(running command: String) -> String {
        "#!/bin/sh\nrm -f \"$0\"\nexec \"${SHELL:-/bin/zsh}\" -l -c \(shellQuote(command))\n"
    }
}
