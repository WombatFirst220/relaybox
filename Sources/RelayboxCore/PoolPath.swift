import Foundation

/// Values from the shared pool (project names, item and feature ids, attachment names) become parts of file paths.
/// The pool is written by other machines and tools, so such a value is only used as a path part when it can't lead
/// out of its folder.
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

    /// The sentence shown when a name can't be used.
    public static func invalidNameMessage(_ s: String) -> String {
        "„\(s)“ ist kein gültiger Name (keine Schrägstriche, kein „..“)."
    }
}
