import Foundation

/// File-based backlog & organization store inside the shared sync folder (Pool).
/// Every WorkItem and Feature is its own small JSON file so sync services (kDrive, Nextcloud,
/// Syncthing, Dropbox, iCloud Drive) never conflict across machines.
public final class TaskPool: Sendable {
    public let rootURL: URL
    public let machineName: String

    public init(poolPath: String, machineName: String = RelayboxConfig.defaultMachineName()) {
        self.rootURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        self.machineName = machineName
    }

    private var projectsConfURL: URL { rootURL.appendingPathComponent("projects.conf") }
    private var organizeURL: URL { rootURL.appendingPathComponent("organize.json") }
    private var inboxDir: URL { rootURL.appendingPathComponent("inbox") }

    private func projectTasksDir(_ project: String) -> URL {
        rootURL.appendingPathComponent("projects/\(project)/tasks")
    }

    private func projectFeaturesDir(_ project: String) -> URL {
        rootURL.appendingPathComponent("projects/\(project)/features")
    }

    private func attachmentsDir(for item: WorkItem) -> URL {
        if let project = item.project, !project.isEmpty {
            return rootURL.appendingPathComponent("projects/\(project)/attachments/\(item.id)")
        }
        return rootURL.appendingPathComponent("inbox/attachments/\(item.id)")
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: - Projects (`projects.conf`)

    public func loadProjects() -> [ProjectEntry] {
        guard let raw = try? String(contentsOf: projectsConfURL, encoding: .utf8) else { return [] }
        var out: [ProjectEntry] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let cols = trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard let name = cols.first, !name.isEmpty else { continue }
            let remote = cols.count > 1 ? cols[1] : ""
            let rel = cols.count > 2 ? cols[2] : nil
            out.append(ProjectEntry(name: name, remote: remote, relativePath: rel))
        }
        return out
    }

    public func saveProjects(_ projects: [ProjectEntry]) throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var lines = ["# Relaybox projects: <Name> <Git-Remote> [Local-Path]"]
        for p in projects {
            var parts = [p.name, p.remote.isEmpty ? "-" : p.remote]
            if let rel = p.relativePath, !rel.isEmpty { parts.append(rel) }
            lines.append(parts.joined(separator: "\t"))
        }
        try (lines.joined(separator: "\n") + "\n").write(to: projectsConfURL, atomically: true, encoding: .utf8)
    }

    public func addProject(_ entry: ProjectEntry) throws {
        var list = loadProjects()
        if let idx = list.firstIndex(where: { $0.name == entry.name }) {
            list[idx] = entry
        } else {
            list.append(entry)
        }
        try saveProjects(list)
    }

    public func removeProject(named name: String) throws {
        var list = loadProjects()
        list.removeAll { $0.name == name }
        try saveProjects(list)
        var org = loadOrganization()
        for i in org.categories.indices {
            org.categories[i].projects.removeAll { $0 == name }
        }
        try saveOrganization(org)
    }

    // MARK: - Organization (`organize.json`)

    public func loadOrganization() -> Organization {
        guard let data = try? Data(contentsOf: organizeURL),
              let org = try? Self.decoder.decode(Organization.self, from: data) else {
            return Organization()
        }
        return org
    }

    public func saveOrganization(_ org: Organization) throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(org)
        try data.write(to: organizeURL, options: .atomic)
    }

    // MARK: - WorkItems

    public func loadItems(project: String?) -> [WorkItem] {
        let dir = project.map(projectTasksDir) ?? inboxDir
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        var items: [WorkItem] = []
        for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let item = try? Self.decoder.decode(WorkItem.self, from: data) {
                items.append(item)
            }
        }
        return items.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    public func loadAllItems() -> [WorkItem] {
        var all = loadItems(project: nil)
        for p in loadProjects() {
            all.append(contentsOf: loadItems(project: p.name))
        }
        return all
    }

    public func nextNumber(in project: String?) -> Int {
        let existing = loadItems(project: project).compactMap(\.number)
        return (existing.max() ?? 0) + 1
    }

    @discardableResult
    public func createItem(
        project: String?,
        title: String,
        details: String = "",
        stage: Stage = .ideas,
        isBug: Bool = false,
        featureID: String? = nil,
        criteria: [Criterion] = []
    ) throws -> WorkItem {
        let item = WorkItem(
            number: nextNumber(in: project),
            project: project,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            details: details.trimmingCharacters(in: .whitespacesAndNewlines),
            stage: stage,
            isBug: isBug,
            featureID: featureID,
            criteria: criteria
        )
        try saveItem(item)
        return item
    }

    public func saveItem(_ item: WorkItem) throws {
        var copy = item
        copy.updated = Date()
        let dir = copy.project.map(projectTasksDir) ?? inboxDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(copy.id).json")
        let data = try Self.encoder.encode(copy)
        try data.write(to: url, options: .atomic)
    }

    public func findItem(_ ref: String, in items: [WorkItem]) -> WorkItem? {
        let q = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        if let exact = items.first(where: { $0.tag.lowercased() == q || $0.id.lowercased() == q }) {
            return exact
        }
        if let n = Int(q.replacingOccurrences(of: "v-", with: "").replacingOccurrences(of: "b-", with: "")),
           let byNum = items.first(where: { $0.number == n }) {
            return byNum
        }
        return items.first(where: { $0.title.lowercased().contains(q) })
    }

    // MARK: - Features

    public func loadFeatures(project: String) -> [Feature] {
        let dir = projectFeaturesDir(project)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? Self.decoder.decode(Feature.self, from: data)
        }.sorted { $0.created < $1.created }
    }

    @discardableResult
    public func createFeature(project: String, title: String, details: String = "") throws -> Feature {
        let existing = loadFeatures(project: project).compactMap(\.number)
        let feat = Feature(number: (existing.max() ?? 0) + 1, project: project, title: title, details: details)
        let dir = projectFeaturesDir(project)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(feat)
        try data.write(to: dir.appendingPathComponent("\(feat.id).json"), options: .atomic)
        return feat
    }

    // MARK: - Attachments

    @discardableResult
    public func saveAttachment(data: Data, filename: String, to item: WorkItem) throws -> WorkItem {
        let dir = attachmentsDir(for: item)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        var updated = item
        if !updated.attachments.contains(filename) {
            updated.attachments.append(filename)
        }
        try saveItem(updated)
        return updated
    }

    public func attachmentURL(filename: String, of item: WorkItem) -> URL {
        attachmentsDir(for: item).appendingPathComponent(filename)
    }

    // MARK: - Backlog Mirror (`.relaybox/backlog.md`)

    /// Writes a read-only Markdown mirror into `<project>/.relaybox/backlog.md` and excludes it
    /// via `.git/info/exclude`, so every AI CLI inside the project folder sees all open items.
    public func syncBacklogFile(project: ProjectEntry, projectsDir: String) {
        let projectDir = project.localPath(projectsDir: projectsDir)
        let fm = FileManager.default
        guard fm.fileExists(atPath: projectDir) else { return }

        let rbDir = URL(fileURLWithPath: projectDir).appendingPathComponent(".relaybox")
        try? fm.createDirectory(at: rbDir, withIntermediateDirectories: true)

        let items = loadItems(project: project.name).filter { !$0.isDiscarded && $0.stage != .done }
        let features = loadFeatures(project: project.name).filter { !$0.isDiscarded }
        let building = items.filter { $0.stage == .build }.sorted { $0.updated > $1.updated }
        let ideas = items.filter { $0.stage == .ideas }.sorted { ($0.isBug ? 0 : 1, $0.created) < ($1.isBug ? 0 : 1, $1.created) }

        let df = ISO8601DateFormatter()
        var md = """
        <!-- Automatically generated by Relaybox – do not edit manually. -->
        # Backlog · \(project.name)

        Stand: \(df.string(from: Date())) · \(items.count) offen (\(building.count) in Arbeit, \(ideas.count) Ideen)
        *Hinweis für KI-Sitzungen: Alle offenen Vorhaben stehen hier. Details: `rb show <V-Nr>`.*

        """

        if !features.isEmpty {
            md += "\n## Features\n\n"
            for f in features {
                let parts = items.filter { $0.featureID == f.id }
                let tags = parts.map(\.tag).joined(separator: ", ")
                md += "- **\(f.tag) · \(f.title)** (\(parts.count) offen\(tags.isEmpty ? "" : ": \(tags)"))\n"
            }
        }

        if !building.isEmpty {
            md += "\n## Bauen\n\n"
            for item in building { md += formatItemLine(item) }
        }

        md += "\n## Ideen\n\n"
        if ideas.isEmpty {
            md += "_Keine offenen Ideen._\n"
        } else {
            for item in ideas { md += formatItemLine(item) }
        }

        try? md.write(to: rbDir.appendingPathComponent("backlog.md"), atomically: true, encoding: .utf8)

        let excludeURL = URL(fileURLWithPath: projectDir).appendingPathComponent(".git/info/exclude")
        if fm.fileExists(atPath: excludeURL.deletingLastPathComponent().path) {
            let entry = ".relaybox/backlog.md"
            let current = (try? String(contentsOf: excludeURL, encoding: .utf8)) ?? ""
            if !current.components(separatedBy: .newlines).contains(entry) {
                let sep = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
                try? (current + sep + entry + "\n").write(to: excludeURL, atomically: true, encoding: .utf8)
            }
        }
    }

    private func formatItemLine(_ item: WorkItem) -> String {
        let bugTag = item.isBug ? " [BUG]" : ""
        let rev: String = {
            switch item.reviewBadge {
            case .passed(let r, _): " [geprüft ✓ \(r)]"
            case .rejected(let r, _): " [zurückgegeben ✗ \(r)]"
            case .unreviewed: " [ungeprüft]"
            case .none: ""
            }
        }()
        var out = "- **\(item.tag)**\(bugTag)\(rev) \(item.title)\n"
        if !item.details.isEmpty {
            let one = item.details.replacingOccurrences(of: "\n", with: " ").prefix(220)
            out += "  \(one)\(item.details.count > 220 ? "…" : "")\n"
        }
        if !item.criteria.isEmpty {
            out += "  Kriterien: " + item.criteria.map { ($0.checked ? "[x] " : "[ ] ") + $0.text }.joined(separator: " · ") + "\n"
        }
        return out
    }
}
