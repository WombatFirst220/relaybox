import Foundation

/// What `rb` says when a V-Nr fits several items: one row per hit with the addition that makes it unique,
/// and a closing hint with two calls that can be copied as they are.
///
/// Projects come first (in the order of the hits), the inbox last. When the hits lie in different places
/// (projects or the inbox), a project hit is unique with `-p <Projekt>`, an inbox hit (no `-p` for it) with its id.
/// When they all lie in the same place, only the id helps. Ids are shown with 8 characters: `lookupItem` accepts
/// id prefixes from 8 characters on.
public struct ItemAmbiguity: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let tag: String
        /// Project name or „Eingang“.
        public let place: String
        public let title: String
        /// `-p <Projekt>` or `id <8 Zeichen>`.
        public let addition: String
    }

    public let rows: [Row]
    /// The closing line, e.g. „Eindeutig wird es mit dem Projekt (rb -p wetterstation show V-1) oder mit der id
    /// (rb show 1FE18929).“
    public let hint: String

    public static let inboxName = "Eingang"

    /// `command`: the words of the call before the V-Nr (`show`, `fertig`, `pruefen` …); `trailing`: words after it
    /// (`rb zuordnen <V-Nr> <Projekt>`).
    public init(ref: String, hits: [WorkItem], command: String, trailing: [String] = []) {
        let ordered = hits.filter { $0.project != nil } + hits.filter { $0.project == nil }
        // nil is the inbox – kept apart from a project that happens to be called „Eingang“
        let spread = Set(ordered.map(\.project)).count > 1
        rows = ordered.map { item in
            let addition = spread && item.project != nil
                ? "-p \(Self.word(item.project ?? ""))"
                : "id \(Self.shortID(item))"
            return Row(tag: item.tag, place: item.project ?? Self.inboxName, title: item.title, addition: addition)
        }
        func call(project: String?, ref: String) -> String {
            var words = ["rb"]
            if let project { words += ["-p", Self.word(project)] }
            words += command.split(separator: " ").map(String.init)
            words.append(Self.word(ref))
            words += trailing.map(Self.word)
            return words.joined(separator: " ")
        }
        let firstProject = ordered.first { $0.project != nil }
        let byID = ordered.first { $0.project == nil } ?? ordered.first
        if spread, let firstProject, let byID {
            hint = "Eindeutig wird es mit dem Projekt (\(call(project: firstProject.project, ref: ref))) "
                + "oder mit der id (\(call(project: nil, ref: Self.shortID(byID))))."
        } else if let byID {
            hint = "Mit der id angeben, z. B. \(call(project: nil, ref: Self.shortID(byID)))."
        } else {
            hint = ""
        }
    }

    static func shortID(_ item: WorkItem) -> String { String(item.id.prefix(8)) }

    /// A word for a shell line: plain names stay as they are, anything else goes into `'…'`.
    static func word(_ s: String) -> String {
        let plain = !s.isEmpty && s.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || "-_./+:@".unicodeScalars.contains($0)
        }
        return plain ? s : TerminalLaunch.shellQuote(s)
    }
}
