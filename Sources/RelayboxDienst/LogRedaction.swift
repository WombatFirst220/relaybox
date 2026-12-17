import Foundation
import RelayboxCore

/// Blackens secrets in excerpts of the logs before they are shown or stored anywhere else (notes in the pool, the body
/// of a proposal, the run's journal, the web page): known key patterns (`sk-…`, `sk-ant-…`, `ghp_…` and the other
/// GitHub tokens, `github_pat_…`, `AIza…`), the values of the dienst's own environment variables that hold secrets –
/// those of its environment file too, which the service manager (`EnvironmentFile=`, `env_file:`) hands to it as
/// environment –, and the access code of the web page. Control characters go (escape sequences as a whole); line breaks
/// and tabs stay. The logs themselves stay on the server, never in the pool (`DATEN/protokolle`, folder 0700).
public enum LogRedaction {
    /// What stands where a secret was.
    public static let mask = "[geschwärzt]"
    /// Shorter values are never treated as secrets (they would blacken ordinary words).
    public static let minimumSecretLength = 8

    /// Key patterns of the vendors – each only where it starts a word.
    static let patterns: [NSRegularExpression] = [
        "sk-ant-[A-Za-z0-9_\\-]{8,}",
        "sk-[A-Za-z0-9_\\-]{16,}",
        "gh[pousr]_[A-Za-z0-9]{16,}",
        "github_pat_[A-Za-z0-9_]{16,}",
        "AIza[A-Za-z0-9_\\-]{20,}",
    ].compactMap { try? NSRegularExpression(pattern: "(?<![A-Za-z0-9_\\-])" + $0) }

    /// Escape sequences of terminals (CSI, OSC, single-character ones) – they go as a whole.
    static let escapeSequences = try? NSRegularExpression(
        pattern: "\u{1B}(\\[[0-9;?<>=!]*[ -/]*[@-~]|\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)?|[@-Z\\\\-_])")

    /// `text` with every secret blackened and without control characters (but `\n` and `\t`).
    public static func clean(_ text: String, secrets: [String] = []) -> String {
        var out = text
        if let escapes = escapeSequences {
            out = escapes.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        out = withoutControlCharacters(out)
        // the longest first, so a secret that contains another one goes as a whole
        for value in longestFirst(secrets) { out = out.replacingOccurrences(of: value, with: mask) }
        for pattern in patterns {
            out = pattern.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out),
                                                   withTemplate: NSRegularExpression.escapedTemplate(for: mask))
        }
        return out
    }

    /// The secrets worth blackening (at least `minimumSecretLength` characters, no blanks around), longest first.
    static func longestFirst(_ secrets: [String]) -> [String] {
        var unique: Set<String> = []
        for secret in secrets {
            let trimmed: String = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= minimumSecretLength { unique.insert(trimmed) }
        }
        return unique.sorted { (a: String, b: String) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a < b
        }
    }

    /// `text` without control characters (C0, DEL, C1) – line breaks and tabs stay.
    static func withoutControlCharacters(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value: UInt32 = scalar.value
            let isBreak = value == 0x0A || value == 0x09
            let isControl = value < 0x20 || (value >= 0x7F && value <= 0x9F)
            if isBreak || !isControl { kept.append(scalar) }
        }
        return String(kept)
    }

    /// Parts of a variable's name that say it holds a secret.
    static let secretNameParts = ["KEY", "TOKEN", "SECRET", "PASSWORD", "PASSWD", "CREDENTIAL", "AUTH", "COOKIE"]
    /// Names that end like this hold a place, not a secret (`SSH_AUTH_SOCK`, `…_FILE`).
    static let placeNameEndings = ["_SOCK", "_FILE", "_PATH", "_DIR", "_HOME"]

    /// True when the variable `name` holds a secret by its name (`ANTHROPIC_API_KEY`, `GH_TOKEN`, `CLAUDE_CODE_OAUTH_TOKEN`).
    static func isSecretName(_ name: String) -> Bool {
        let upper = name.uppercased()
        guard !placeNameEndings.contains(where: upper.hasSuffix) else { return false }
        return secretNameParts.contains(where: upper.contains)
    }

    /// The values to blacken: those of the variables in `environment` whose names say they hold a secret (never a path),
    /// and the access code.
    public static func secretValues(environment: [String: String], accessCode: String? = nil) -> [String] {
        var values: [String] = []
        for (name, value) in environment where isSecretName(name) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count >= minimumSecretLength, !PathRules.isAbsolute(trimmed) else { continue }
            values.append(trimmed)
        }
        if let accessCode, !accessCode.isEmpty { values.append(accessCode) }
        return values.sorted()
    }
}
