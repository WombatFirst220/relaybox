import Foundation

/// `rb kategorie …`: show the categories of the sidebar, create and remove them, put a project into one or take it out.
/// The same file and rules as the Mac app (`organize.json › categories`, written with `TaskPool.updateOrganization`).
/// Pure – parsing and the change itself – so it can be tested without a pool.
public enum CategoryEdit {
    public enum Call: Equatable, Sendable {
        /// `rb kategorie` – all categories with their projects, and the projects without one
        case list
        /// `rb kategorie neu <Name>`
        case create(String)
        /// `rb kategorie entfernen <Name>` – its projects stay, without a category
        case remove(String)
        /// `rb kategorie <Projekt> <Name>` – into this category; `rb kategorie <Projekt>` – out of its category
        case assign(project: String, category: String?)
    }

    public static let usage = ["rb kategorie", "rb kategorie neu <Name>", "rb kategorie <Projekt> <Name>",
                               "rb kategorie <Projekt>  (aus der Kategorie nehmen)", "rb kategorie entfernen <Name>"]

    /// `args` are the words after `kategorie` (without options).
    public static func parse(_ args: [String]) -> Result<Call, UsageError> {
        guard let first = args.first else { return .success(.list) }
        let rest = args.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        switch first.lowercased() {
        case "neu", "new", "anlegen":
            guard !rest.isEmpty else { return .failure(UsageError("Welcher Name? rb kategorie neu <Name>")) }
            return .success(.create(rest))
        case "entfernen", "remove", "löschen", "loeschen":
            guard !rest.isEmpty else { return .failure(UsageError("Welche Kategorie? rb kategorie entfernen <Name>")) }
            return .success(.remove(rest))
        case "liste", "list", "zeigen", "show":
            guard rest.isEmpty else { return .failure(UsageError("rb kategorie \(first) nimmt nichts weiter – nur: rb kategorie \(first)")) }
            return .success(.list)
        default:
            return .success(.assign(project: first, category: rest.isEmpty ? nil : rest))
        }
    }

    public struct Failure: Error, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// The category of this name, case ignored.
    public static func index(of name: String, in org: Organization) -> Int? {
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return org.categories.firstIndex { $0.name.lowercased() == wanted }
    }

    /// Applies a changing call (not `.list`) to `org` and returns the sentence for the terminal. `project` is the full
    /// name of the project for `.assign` (already found by the caller). Throws without changing `org` when the call
    /// can't be done; returns a note without changing anything when it was done already.
    @discardableResult
    public static func apply(_ call: Call, project: String? = nil, to org: inout Organization) throws(Failure) -> String {
        switch call {
        case .list:
            return ""
        case .create(let raw):
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw Failure("Eine Kategorie braucht einen Namen.") }
            guard !name.contains(where: \.isNewline) else { throw Failure("Der Name einer Kategorie passt in eine Zeile.") }
            if let i = index(of: name, in: org) { return "Kategorie „\(org.categories[i].name)“ gibt es schon." }
            org.categories.append(ProjectCategory(name: name))
            return "Kategorie „\(name)“ angelegt. Projekte hinein: rb kategorie <Projekt> \(quoted(name))"
        case .remove(let raw):
            guard let i = index(of: raw, in: org) else { throw unknown(raw, in: org) }
            let removed = org.categories.remove(at: i)
            let count = removed.projects.count
            return "Kategorie „\(removed.name)“ entfernt"
                + (count == 0 ? "." : " – \(count == 1 ? "ihr Projekt steht" : "ihre \(count) Projekte stehen") jetzt ohne Kategorie.")
        case .assign(_, let category):
            guard let project else { throw Failure("Welches Projekt?") }
            let before = org.category(of: project)
            guard let category else {
                guard let before else { return "„\(project)“ steht schon in keiner Kategorie." }
                for i in org.categories.indices { org.categories[i].projects.removeAll { $0 == project } }
                return "„\(project)“ aus der Kategorie „\(before)“ genommen."
            }
            guard let target = index(of: category, in: org) else { throw unknown(category, in: org, hintCreate: true) }
            let name = org.categories[target].name
            if before == name { return "„\(project)“ steht schon in „\(name)“." }
            for i in org.categories.indices { org.categories[i].projects.removeAll { $0 == project } }
            org.categories[target].projects.append(project)
            return before.map { "„\(project)“ von „\($0)“ nach „\(name)“ gelegt." } ?? "„\(project)“ in „\(name)“ gelegt."
        }
    }

    /// The lines of `rb kategorie`: each category with its projects, then the projects of `projects` without one.
    public static func overview(_ org: Organization, projects: [String]) -> [(title: String, projects: [String])] {
        var rows = org.categories.map { cat in (title: cat.name, projects: cat.projects.filter(projects.contains)) }
        let without = projects.filter { org.category(of: $0) == nil }
        if !without.isEmpty { rows.append((title: "Ohne Kategorie", projects: without)) }
        return rows
    }

    private static func unknown(_ name: String, in org: Organization, hintCreate: Bool = false) -> Failure {
        let known = org.categories.map(\.name)
        var text = "Kategorie „\(name.trimmingCharacters(in: .whitespacesAndNewlines))“ gibt es nicht"
        text += known.isEmpty ? "." : " (vorhanden: \(known.joined(separator: ", ")))."
        if hintCreate { text += " Anlegen: rb kategorie neu \(quoted(name))" }
        return Failure(text)
    }

    private static func quoted(_ name: String) -> String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.contains(" ") ? "\"\(n)\"" : n
    }
}
