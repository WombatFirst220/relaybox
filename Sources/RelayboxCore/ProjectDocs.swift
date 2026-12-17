import Foundation

// The documentation per item and feature (Stapel F). It lies in the project's repository next to the code – never in
// the pool:
//
//   <Projektordner>/<ordner>/vorhaben/V-12-<kurztitel>.md   one file per item (B-7 for a bug)
//   <Projektordner>/<ordner>/features/F-3-<kurztitel>.md    one file per feature
//
// `<ordner>` is `docs` unless the project names another (`<Projektwurzel>/doku.json`, the same for everyone working on
// the project); whether a passed review writes the documentation is each person's own choice (`organize.json ›
// dokuWann`). This file is the one place that builds those paths – none of them can lead out of the project folder.

/// The documentation settings of one project, put together from its two places (`TaskPool.loadDocSettings`).
public struct DocSettings: Equatable, Sendable {
    /// When `rb` writes the documentation after a passed review – each person's own choice, never the team's.
    public enum When: String, CaseIterable, Sendable {
        /// Ask after the review (the default when nothing is entered).
        case fragen
        /// Write it without asking.
        case immer
        /// Only on `rb doku`.
        case nie
    }

    /// The folder in the project (relative, `/` as separator) – from `doku.json` beside the project (for everyone).
    public var folder: String = DocPaths.defaultFolder
    /// From `organize.json › dokuWann` (per person).
    public var when: When = .fragen

    public init(folder: String = DocPaths.defaultFolder, when: When = .fragen) {
        self.folder = folder
        self.when = when
    }
}

/// What a documentation file describes.
public enum DocKind: String, CaseIterable, Sendable {
    case vorhaben
    case feature

    /// The folder below the documentation folder.
    public var subfolder: String {
        switch self {
        case .vorhaben: return "vorhaben"
        case .feature: return "features"
        }
    }
}

/// The first line of a documentation file (`<!-- relaybox-doku: vorhaben=<ID> stand=<Zeit> pruefsumme=<16 Hex> -->`):
/// by it – the ID, not the file name – Relaybox finds the documentation of an item again, and the checksum tells
/// whether someone changed the file by hand.
public struct DocHeader: Equatable, Sendable {
    public var kind: DocKind
    public var id: String
    /// When Relaybox wrote it (nil: missing or unreadable).
    public var stand: Date?
    /// FNV-1a (64 bit) of the text below the first line, 16 hex digits (`DocPaths.checksum`).
    public var checksum: String

    public init(kind: DocKind, id: String, stand: Date?, checksum: String) {
        self.kind = kind
        self.id = id
        self.stand = stand
        self.checksum = checksum
    }

    /// The line as Relaybox writes it.
    public var line: String {
        let time = stand.map(DocPaths.formatStand) ?? ""
        return "\(DocPaths.headerStart) \(kind.rawValue)=\(id) stand=\(time) pruefsumme=\(checksum) \(DocPaths.headerEnd)"
    }
}

/// Why a documentation file is not written.
public enum DocError: LocalizedError, Equatable, Sendable {
    /// The finished path does not lie below the project folder and the documentation folder (after resolving links).
    case outsideProject(String)

    public var errorDescription: String? {
        switch self {
        case .outsideProject(let path):
            return "Die Doku würde außerhalb des Projekts landen (\(TerminalText.line(path))) – es wurde nichts geschrieben. "
                + "Liegt im Doku-Ordner eine Verknüpfung?"
        }
    }
}

/// All paths of the documentation, as pure functions where possible. Paths relative to the project folder always use
/// `/` (as in git); a path is never built by the AI.
public enum DocPaths {
    /// The folder when the project names none.
    public static let defaultFolder = "docs"
    /// How much of a file is read to find its first line.
    static let headerReadLimit = 512
    /// Files larger than this are never read whole to check them (a documentation file is far smaller).
    static let fileReadLimit = 20 * 1024 * 1024
    static let headerStart = "<!-- relaybox-doku:"
    static let headerEnd = "-->"
    /// The longest short title in a file name.
    static let slugLimit = 40

    // MARK: The folder

    /// `folder` as it is stored: without separators at the end (`doku/` → `doku`), `\` as `/`.
    public static func normalizedFolder(_ folder: String) -> String {
        var parts = folder.replacingOccurrences(of: "\\", with: "/")
        while parts.count > 1, parts.hasSuffix("/") { parts.removeLast() }
        return parts
    }

    /// The parts of a (normalized) folder.
    static func folderParts(_ folder: String) -> [String] {
        normalizedFolder(folder).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    }

    /// Why `folder` can't be the documentation folder – a sentence for the user; nil when it can. It must be relative,
    /// without `..`, not start with `/`, `\` or `~`, carry no drive letter, not be or contain `.git` or `.relaybox`,
    /// and every part must be a safe name (`PoolPath.isSafeComponent`, no `:`).
    public static func folderProblem(_ folder: String) -> String? {
        let outside = "Der Doku-Ordner muss im Projekt liegen – bitte einen Ordnernamen ohne „..“ und ohne „/“ am Anfang angeben."
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || folder.hasPrefix("/") || folder.hasPrefix("\\") || folder.hasPrefix("~")
            || PathRules.isAbsolute(folder, style: .posix) || PathRules.isAbsolute(folder, style: .windows)
            || PathRules.hasDrivePrefix(folder, separatorRequired: false) {
            return outside
        }
        let parts = folderParts(folder)
        if parts.contains("..") { return outside }
        for part in parts {
            let lower = part.lowercased()
            if lower == ".git" || lower == ".relaybox" { return "„\(part)“ geht nicht als Doku-Ordner." }
        }
        for part in parts where !PoolPath.isSafeComponent(part) || part.contains(":")
            || part != part.trimmingCharacters(in: .whitespaces) {
            return "„\(TerminalText.line(folder))“ geht nicht als Doku-Ordner."
        }
        return nil
    }

    // MARK: Names

    /// A short title for a file name: only `a–z 0–9 -`, umlauts as `ae oe ue ss`, other accents dropped (`é` → `e`),
    /// everything else a `-`, at most 40 characters, never a `-` at either end – empty when nothing is left.
    public static func slug(_ title: String) -> String {
        var text = title.lowercased()
        for (from, to) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss"), ("æ", "ae"), ("œ", "oe")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        text = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var out = ""
        var pendingDash = false
        for scalar in text.unicodeScalars {
            let isWordCharacter = ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            if isWordCharacter {
                if pendingDash, !out.isEmpty { out.append("-") }
                pendingDash = false
                out.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        if out.count > slugLimit {
            out = String(out.prefix(slugLimit))
            while out.hasSuffix("-") { out.removeLast() }
        }
        return out
    }

    /// The tag in a file name: `V-12`, `B-7`, `F-3` as they are; anything else (an item without number shows a part of
    /// its ID) only with `A–Z a–z 0–9 -`, never empty.
    static func safeTag(_ tag: String) -> String {
        let kept = String(tag.unicodeScalars.filter {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }.map(Character.init))
        return kept.isEmpty ? "doku" : kept
    }

    /// `V-12-messwerte-als-diagramm.md` – only the tag when the title gives no short title.
    public static func fileName(tag: String, title: String) -> String {
        let short = slug(title)
        return short.isEmpty ? "\(safeTag(tag)).md" : "\(safeTag(tag))-\(short).md"
    }

    /// The path of `kind`'s folder, relative to the project folder (`docs/vorhaben`).
    public static func folder(_ kind: DocKind, settings: DocSettings) -> String {
        (folderParts(settings.folder) + [kind.subfolder]).joined(separator: "/")
    }

    /// The documentation of `item`, relative to the project folder: `docs/vorhaben/V-12-messwerte-als-diagramm.md`.
    public static func itemDoc(_ item: WorkItem, settings: DocSettings) -> String {
        folder(.vorhaben, settings: settings) + "/" + fileName(tag: item.tag, title: item.title)
    }

    /// The documentation of `feature`, relative to the project folder: `docs/features/F-3-auswertung.md`.
    public static func featureDoc(_ feature: Feature, settings: DocSettings) -> String {
        folder(.feature, settings: settings) + "/" + fileName(tag: feature.tag, title: feature.title)
    }

    // MARK: The first line and the checksum

    /// The text with `\r\n` (and a lone `\r`) as `\n` – the checksum must not change in a Windows checkout.
    static func unixLineEnds(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// FNV-1a (64 bit) of `body` after `\r\n` → `\n`, 16 hex digits (`TaskPool.fnv1a64`). It recognizes changes by
    /// hand, it proves nothing.
    public static func checksum(_ body: String) -> String {
        TaskPool.fnv1a64(unixLineEnds(body))
    }

    static func formatStand(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func parseStand(_ text: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: text)
    }

    /// The whole file: the first line (with the checksum of `body`), then `body` – always with `\n`.
    public static func compose(kind: DocKind, id: String, stand: Date, body: String) -> String {
        let clean = unixLineEnds(body)
        return DocHeader(kind: kind, id: id, stand: stand, checksum: checksum(clean)).line + "\n" + clean
    }

    /// The first line read as a header; nil when it is none (another first line, an ID with spaces, no checksum).
    public static func header(line raw: String) -> DocHeader? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix(headerStart), line.hasSuffix(headerEnd) else { return nil }
        let inner = line.dropFirst(headerStart.count).dropLast(headerEnd.count)
        var values: [String: String] = [:]
        for pair in inner.split(separator: " ", omittingEmptySubsequences: true) {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let key = String(pair[..<eq])
            guard values[key] == nil else { continue }
            values[key] = String(pair[pair.index(after: eq)...])
        }
        let kinds = DocKind.allCases.filter { values[$0.rawValue] != nil }
        guard kinds.count == 1, let kind = kinds.first, let id = values[kind.rawValue], isValidID(id),
              let sum = values["pruefsumme"], sum.count == 16, sum.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return DocHeader(kind: kind, id: id, stand: values["stand"].flatMap(parseStand), checksum: sum.lowercased())
    }

    /// An ID as it may stand in the first line: 1–100 characters, no spaces, no control characters, no `-->`.
    static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= 100, !id.contains("-->") else { return false }
        return id.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7F }
    }

    /// The header of `file` – only its first line is read (at most 512 bytes); a link is never read.
    public static func header(of file: URL) -> DocHeader? {
        guard isPlainFile(file), let head = readPrefix(file, limit: headerReadLimit) else { return nil }
        let text = String(decoding: head, as: UTF8.self)
        let first = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        return header(line: first)
    }

    /// True when the checksum in the first line fits the text below it (line ends don't matter). False for a file
    /// without header, one that can't be read, a link, and one larger than 20 MB.
    public static func isUntouched(_ file: URL) -> Bool {
        guard isPlainFile(file), let size = fileSize(file), size <= fileReadLimit,
              let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { return false }
        let unix = unixLineEnds(text)
        let split = unix.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = split.first, let header = header(line: String(first)) else { return false }
        let body = split.count > 1 ? String(split[1]) : ""
        return checksum(body) == header.checksum
    }

    // MARK: Finding and checking on the disk

    /// The documentation file of `id` among the `*.md` in `<ordner>/vorhaben` (or `features`) – found by its first
    /// line, so a renamed file is found too. Links are passed over (never read, never written over); a folder that
    /// resolves outside the project gives nil. Several files for one ID: the first by name.
    public static func existing(id: String, kind: DocKind, projectDir: URL, settings: DocSettings) -> URL? {
        guard folderProblem(settings.folder) == nil else { return nil }
        let relative = folder(kind, settings: settings)
        let dir = projectDir.appendingPathComponent(relative, isDirectory: true)
        guard isInsideAfterResolving(dir.path, projectDir: projectDir.path),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        for name in names.sorted() where name.lowercased().hasSuffix(".md") {
            let file = dir.appendingPathComponent(name)
            guard let header = header(of: file), header.kind == kind, header.id == id else { continue }
            return file
        }
        return nil
    }

    /// The place `relative` (a path from `itemDoc`/`featureDoc`) names – after checking once more that, with every link
    /// resolved, it lies below the project folder and below the documentation folder, and that the file itself is no
    /// link. Otherwise `DocError.outsideProject`. Every way of writing a documentation file goes through this.
    public static func checkedTarget(_ relative: String, projectDir: URL, settings: DocSettings) throws -> URL {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard folderProblem(settings.folder) == nil, !parts.isEmpty,
              parts.allSatisfy({ PoolPath.isSafeComponent($0) && $0 != ".." }) else {
            throw DocError.outsideProject(relative)
        }
        let target = parts.reduce(projectDir) { $0.appendingPathComponent($1) }
        let docFolder = folderParts(settings.folder).reduce(projectDir) { $0.appendingPathComponent($1) }
        let root = resolved(projectDir.path)
        let resolvedFolder = resolved(docFolder.path)
        let resolvedTarget = resolved(target.path)
        guard PathRules.isInside(resolvedFolder, folder: root),
              PathRules.isInside(resolvedTarget, folder: resolvedFolder),
              !isLink(target) else {
            throw DocError.outsideProject(relative)
        }
        return target
    }

    /// `path` with every link resolved, part by part – also a link whose target doesn't exist (yet); parts that don't
    /// exist are taken as they are. More than 40 links in a row (a loop): `""`, which lies inside nothing. Built by hand
    /// (not `resolvingSymlinksInPath`/`standardizedFileURL`, which drop `/private` on macOS and leave a link to
    /// nowhere as it is).
    static func resolved(_ path: String, depth: Int = 0, style: PathStyle = .current) -> String {
        guard depth <= 40 else { return "" }
        let absolute = PathRules.isAbsolute(path, style: style) ? path : URL(fileURLWithPath: path).path
        var parts = PathRules.components(absolute, style: style)
        var current: String
        switch style {
        case .posix:
            current = "/"
        case .windows:
            if PathRules.isNetworkPath(absolute) {
                guard parts.count >= 2 else { return absolute }
                current = "\\\\\(parts[0])\\\(parts[1])"
                parts.removeFirst(2)
            } else {
                guard let drive = parts.first else { return absolute }
                current = drive + "\\"
                parts.removeFirst()
            }
        }
        for part in parts {
            let next = PathRules.join(current, part, style: style)
            if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: next) {
                let target = PathRules.isAbsolute(destination, style: style)
                    ? destination : PathRules.join(current, destination, style: style)
                let resolvedTarget = resolved(target, depth: depth + 1, style: style)
                guard !resolvedTarget.isEmpty else { return "" }
                current = resolvedTarget
            } else {
                current = next
            }
        }
        return current
    }

    static func isInsideAfterResolving(_ path: String, projectDir: String) -> Bool {
        PathRules.isInside(resolved(path), folder: resolved(projectDir))
    }

    static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// A regular file, not a link (the type of the entry itself, links are not followed).
    static func isPlainFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }

    static func fileSize(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }

    static func readPrefix(_ url: URL, limit: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: limit) ?? Data()
    }
}

// MARK: - Settings in the pool

public extension TaskPool {
    /// The file beside the project that names its documentation folder (for everyone working on it).
    static let docSettingsFileName = "doku.json"

    /// The documentation settings of `project`: the folder from `doku.json` beside the project (in the pool, or in the
    /// copy of a shared backlog; missing → `docs`), when to write from this person's `organize.json › dokuWann`
    /// (missing, unknown or unreadable → `fragen`). A key `wann` in `doku.json` is never read. Throws when `doku.json`
    /// can't be read (only online, no answer in time, no JSON) – for showing, the defaults then (`try?`), but nothing
    /// is written as if they applied – and `PoolError.invalidDocFolder` for a stored folder that fails
    /// `DocPaths.folderProblem` (never `docs` in its place).
    func loadDocSettings(project: String) throws -> DocSettings {
        try Self.checkName(project)
        let place = place(project)
        if let problem = place.readProblem { throw problem }
        let raw = try readDocSettingsRaw(at: place.root.appendingPathComponent(Self.docSettingsFileName), root: place.fileRoot)
        var settings = DocSettings(when: loadOrganization().docWhen[project] ?? .fragen)
        if let value = raw?["ordner"] {
            guard let folder = value as? String else {
                throw PoolError.invalidDocFolder(Self.storedDocFolderProblem(project: project, sentence: nil))
            }
            if let sentence = DocPaths.folderProblem(folder) {
                throw PoolError.invalidDocFolder(Self.storedDocFolderProblem(project: project, sentence: sentence))
            }
            settings.folder = DocPaths.normalizedFolder(folder)
        }
        return settings
    }

    /// Enters `folder` as the documentation folder of `project` (`doku.json › ordner`, read fresh right before, keys
    /// this version doesn't know stay). A folder that fails `DocPaths.folderProblem` → `PoolError.invalidDocFolder`
    /// with its sentence; a file that can't be read is never written over. Nothing is written when nothing changes.
    func saveDocFolder(_ folder: String, project: String) throws {
        try refuseIfMoved(writing: Self.docSettingsFileName)
        try Self.checkName(project)
        if let sentence = DocPaths.folderProblem(folder) { throw PoolError.invalidDocFolder(sentence) }
        let value = DocPaths.normalizedFolder(folder)
        try writing([project]) {
            let place = place(project)
            if let problem = place.writeProblem ?? place.readProblem { throw problem }
            let url = place.root.appendingPathComponent(Self.docSettingsFileName)
            let before = try readDocSettingsRaw(at: url, root: place.fileRoot)
            var raw = before ?? [:]
            if raw["version"] == nil { raw["version"] = 1 }
            raw["ordner"] = value
            if let before, (before["ordner"] as? String) == value, before["version"] != nil { return }
            try PoolFile.makeFolder(place.root, root: place.fileRoot)
            let data = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
            try PoolFile.write(data, to: url, root: place.fileRoot)
        }
    }

    /// The raw content of `doku.json`: nil when there is none; throws when it can't be read or is no JSON object.
    private func readDocSettingsRaw(at url: URL, root: URL) throws -> [String: Any]? {
        let data: Data?
        do {
            data = try PoolFile.readIfPresent(url, root: root)
        } catch let error as PoolError {
            throw error
        } catch {
            throw PoolError.unreadable(Self.docSettingsFileName, error.localizedDescription)
        }
        guard let data else { return nil }
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PoolError.unreadable(Self.docSettingsFileName, "kein gültiges JSON")
        }
        return raw
    }

    /// The sentence for a stored folder that can't be used.
    static func storedDocFolderProblem(project: String, sentence: String?) -> String {
        "Der eingetragene Doku-Ordner von \(TerminalText.line(project)) geht nicht"
            + (sentence.map { " (\($0.hasSuffix(".") ? String($0.dropLast()) : $0))" } ?? "")
            + " – neu setzen mit: rb doku ordner <Ordner>"
    }
}
