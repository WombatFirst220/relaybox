import Foundation

/// A wrong call of `rb`: the message (without the leading „✗“) says what is missing or wrong. Shown on stderr,
/// exit code 2 – nothing is started or created.
public struct UsageError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Pure parsing helpers for the arguments of `rb` – no I/O, so they can be tested directly.
public enum CLIArguments {
    /// The AIs a `--mit`/`--entwickelt-mit` may name, as listed in error messages.
    public static let driveNames = DriveKind.allCases.map(\.cliSlug).joined(separator: ", ")

    /// The AI named after `flag` (e.g. `--mit codex`).
    /// - Flag not given: `nil`.
    /// - Flag last, or followed by another option (`-…`): „Nach --mit fehlt die KI.“
    /// - Unknown name: „Unbekannte KI „quatsch“ bei --mit.“
    /// Aliases (`gpt`, `gemini`, …) are accepted as in `DriveKind.fromCLI`.
    public static func driveFlag(_ flag: String, in args: [String]) -> Result<DriveKind?, UsageError> {
        guard let idx = args.firstIndex(of: flag) else { return .success(nil) }
        guard idx + 1 < args.count, !args[idx + 1].hasPrefix("-") else {
            return .failure(UsageError("Nach \(flag) fehlt die KI. Erlaubt: \(driveNames)."))
        }
        let raw = args[idx + 1]
        guard let kind = DriveKind.fromCLI(raw) else {
            return .failure(UsageError("Unbekannte KI „\(raw)“ bei \(flag). Erlaubt: \(driveNames)."))
        }
        return .success(kind)
    }

    /// Title and description of `rb neu "Titel" [-d "Text"]`: the words that aren't `-d`/`--details` and its value
    /// form the title. `-d`/`--details` as the last word (no text after it) is an error.
    public static func titleAndDetails(_ args: [String]) -> Result<(title: String, details: String), UsageError> {
        var details = ""
        var titleParts: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "-d" || args[i] == "--details" {
                guard i + 1 < args.count else {
                    return .failure(UsageError("Nach \(args[i]) fehlt der Beschreibungstext, z. B.: rb neu \"Titel\" -d \"Text\""))
                }
                details = args[i + 1]
                i += 2
            } else {
                titleParts.append(args[i])
                i += 1
            }
        }
        return .success((titleParts.joined(separator: " "), details))
    }

    /// `-p`/`--projekt` without a name after it (last argument).
    public static func missingProjectName(after flag: String) -> UsageError {
        UsageError("Nach \(flag) fehlt der Projektname, z. B.: rb -p <Projekt> ideen")
    }
}
