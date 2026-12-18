import Foundation

/// Values from the shared pool (project names, item and feature ids, attachment names) become parts of file paths.
/// The pool is written by other machines and tools, so such a value is only used as a path part when it can't lead
/// out of its folder. Reading takes every safe name (`isSafeComponent`); a name Relaybox creates must also work on
/// every system (`isValidNewName`).
public enum PoolPath {
    /// True when `s` is usable as exactly one path part: not empty, not `.` or `..`, no `/`, `\`, NUL or other
    /// control characters (below U+0020, U+007F).
    public static func isSafeComponent(_ s: String) -> Bool {
        guard !s.isEmpty, s != ".", s != ".." else { return false }
        for scalar in s.unicodeScalars {
            if scalar == "/" || scalar == "\\" { return false }
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
        }
        return true
    }

    /// True for a name Relaybox may create in the pool (a new project, an attachment): safe (`isSafeComponent`) and
    /// usable on every system (`PathRules.isPortableName` – no `< > : " | ? *`, no dot or space at the end, not `CON`,
    /// `NUL` …), so machines with another system can create its folder too.
    public static func isValidNewName(_ s: String) -> Bool {
        isSafeComponent(s) && PathRules.isPortableName(s)
    }

    /// The sentence shown when a name can't be used.
    public static func invalidNameMessage(_ s: String) -> String {
        "„\(s)“ ist kein gültiger Name (keine Schrägstriche, kein „..“, keines der Zeichen < > : \" | ? *, kein Punkt "
            + "oder Leerzeichen am Ende)."
    }
}
