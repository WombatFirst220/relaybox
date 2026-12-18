import Foundation

/// One-time, read-only import of an older roam/Signalbox pool into a Relaybox pool.
///
/// The old layout keeps one folder per Vorhaben:
///
///     projects/<Projekt>/tasks/<id>/task.md            front matter (title, created, nr, kind) + description
///     projects/<Projekt>/tasks/<id>/events/*.json      append-only events (created, moved, discarded, note, …)
///     projects/<Projekt>/features/<id>/feature.md      + events/
///     inbox/<id>/                                      ideas without a project
///
/// The old pool is never written to. Ids are kept, so running the import again updates instead of duplicating.
public enum LegacyPoolImport {
    public struct Report: Equatable, Sendable {
        public var projects = 0
        public var items = 0
        public var features = 0
        public var categories = 0
        /// Already imported and changed in Relaybox since (or unchanged in the old pool): left alone.
        public var unchanged = 0
        public var skipped: [String] = []
    }

    public enum ImportError: LocalizedError, Sendable {
        case notALegacyPool(String)
        case sameLocation
        /// Files of the old pool lie only online (how many, the most frequent service) – nothing was taken over.
        case notAllLocal(count: Int, service: OnDemandService)

        public var errorDescription: String? {
            switch self {
            case .notAllLocal(let count, let service): PoolPresenceNotice.importRefused(count: count, service: service)
            case .notALegacyPool(let p): "In \(p) liegt kein älterer Pool (keine Vorhaben-Ordner mit task.md gefunden)."
            case .sameLocation: "Quelle und Ziel sind derselbe Ordner. Bitte zuerst einen neuen Pool setzen (rb pool setzen <Pfad>)."
            }
        }
    }

    private struct Event: Decodable {
        let kind: String
        let at: Double?
        let mac: String?
        let to: String?
        let text: String?
        let criteria: [LegacyCriterion]?
    }

    private struct LegacyCriterion: Decodable {
        let id: String?
        let text: String
        let done: Bool?
    }

    public static func isLegacyPool(_ path: String) -> Bool {
        let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(path))
        let projects = root.appendingPathComponent("projects")
        // folders the sync service keeps only online are not listed (that would block)
        let memo = PoolFile.FolderMemo()
        for p in ((try? PoolFile.list(projects, root: root, memo: memo)) ?? []).map(\.lastPathComponent) {
            let tasks = projects.appendingPathComponent(p).appendingPathComponent("tasks")
            for t in ((try? PoolFile.list(tasks, root: root, memo: memo)) ?? []).map(\.lastPathComponent)
            where !t.hasPrefix(".") && !isNewFormatItemFile(t) {
                let task = tasks.appendingPathComponent(t).appendingPathComponent("task.md")
                do {
                    // a file there (`<id>.json`, also one that lies only online) has no `task.md` below it: false
                    if try PoolFile.exists(task, root: root, memo: memo) { return true }
                } catch TaskPool.PoolError.notLocal {
                    return true  // a task folder or its `task.md` is there – only not loaded yet
                } catch {
                    continue
                }
            }
        }
        return false
    }

    /// An item file of the current format (`<id>.json`, also its Nextcloud/ownCloud placeholder) – never a task
    /// folder of the older format; not looked into.
    static func isNewFormatItemFile(_ name: String) -> Bool {
        let target = TaskPool.placeholderTarget(name) ?? name
        return (target as NSString).pathExtension.lowercased() == "json"
    }

    public static func run(from sourcePath: String, into pool: TaskPool) throws -> Report {
        let src = PathRules.standardizedFileURL(URL(fileURLWithPath: RelayboxConfig.expandTilde(sourcePath)))
        guard src.path != PathRules.standardizedPath(pool.rootURL) else { throw ImportError.sameLocation }
        guard isLegacyPool(src.path) else { throw ImportError.notALegacyPool(src.path) }
        // a file the sync service keeps only online would be missing from the import (or block it): refuse before
        // anything is written into the new pool
        if let notLocal = try PoolFile.notLocalSummary(below: src) {
            throw ImportError.notAllLocal(count: notLocal.count, service: notLocal.service)
        }
        var report = Report()

        // Projects
        let legacyProjects = ((try? PoolFile.readIfPresent(src.appendingPathComponent("projects.conf"), root: src)) ?? nil)
            .map { String(decoding: $0, as: UTF8.self) }
            .map(TaskPool.parseProjectsConfLines) ?? []
        var known = Set(pool.loadProjects().map(\.name))
        for p in legacyProjects where !known.contains(p.name) {
            // a name that can't be a folder in the pool (`..`, slashes, control characters) is never taken over
            guard PoolPath.isSafeComponent(p.name) else {
                report.skipped.append(p.name)
                continue
            }
            try pool.addProject(p, keepingName: true)
            known.insert(p.name)
            report.projects += 1
        }

        // Categories (organize.json → categories)
        if let data = (try? PoolFile.readIfPresent(src.appendingPathComponent("organize.json"), root: src)) ?? nil,
           let legacyOrg = try? JSONDecoder().decode(Organization.self, from: data), !legacyOrg.categories.isEmpty {
            var added = 0
            try pool.updateOrganization { org in
                for cat in legacyOrg.categories {
                    if let i = org.categories.firstIndex(where: { $0.name == cat.name }) {
                        for p in cat.projects where !org.categories[i].projects.contains(p) { org.categories[i].projects.append(p) }
                    } else {
                        org.categories.append(cat)
                        added += 1
                    }
                }
            }
            report.categories += added
        }

        // Features and Vorhaben per project folder found in the old pool
        let projectsDir = src.appendingPathComponent("projects")
        for project in ((try? PoolFile.list(projectsDir)) ?? []).map(\.lastPathComponent).sorted() where !project.hasPrefix(".") {
            guard PoolPath.isSafeComponent(project) else {
                report.skipped.append(project)
                continue
            }
            let base = projectsDir.appendingPathComponent(project)
            let haveFeatures = Set(pool.loadFeatures(project: project).map(\.id))
            for folder in subfolders(base.appendingPathComponent("features")) {
                guard PoolPath.isSafeComponent(folder.lastPathComponent) else {
                    report.skipped.append("\(project)/features/\(folder.lastPathComponent)")
                    continue
                }
                guard let feature = readFeature(folder, project: project) else { continue }
                if haveFeatures.contains(feature.id) { report.unchanged += 1; continue }
                try pool.saveFeature(feature)
                report.features += 1
            }
            var legacy: [WorkItem] = []
            for folder in subfolders(base.appendingPathComponent("tasks")) {
                guard PoolPath.isSafeComponent(folder.lastPathComponent), let item = readItem(folder, project: project) else {
                    report.skipped.append("\(project)/\(folder.lastPathComponent)")
                    continue
                }
                legacy.append(item)
            }
            try importItems(legacy, project: project, into: pool, report: &report)
        }
        var inbox: [WorkItem] = []
        for folder in subfolders(src.appendingPathComponent("inbox")) {
            guard PoolPath.isSafeComponent(folder.lastPathComponent) else {
                report.skipped.append("inbox/\(folder.lastPathComponent)")
                continue
            }
            if let item = readItem(folder, project: nil) { inbox.append(item) }
        }
        try importItems(inbox, project: nil, into: pool, report: &report)
        return report
    }

    /// Imports one project's items. Old numbers are kept unless the pool already uses them for another item
    /// (importing into a pool that has items of its own): those get the next free number and a note.
    private static func importItems(_ legacy: [WorkItem], project: String?, into pool: TaskPool, report: inout Report) throws {
        let existing = pool.loadItems(project: project)
        let byID = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // ids that live in another place of this pool by now (e.g. an inbox idea assigned to a project):
        // never write them back to where they came from
        let elsewhere = Set(pool.loadAllItems().filter { $0.project != project }.map(\.id))
        // every number in use blocks a new item – also those of items imported earlier
        var taken = Set(existing.compactMap(\.number))
        var next = max(taken.max() ?? 0, legacy.compactMap(\.number).max() ?? 0) + 1
        for var item in legacy {
            if elsewhere.contains(item.id) {
                report.unchanged += 1
                continue
            }
            if let have = byID[item.id] {
                item.number = have.number  // imported before: keep the number it has here
            } else if let n = item.number, taken.contains(n) {
                let old = item.tag
                item.number = next
                next += 1
                item.notes.append(ItemNote(machine: pool.machineName, text: "Nummer \(old) aus dem alten Pool war hier schon vergeben – jetzt \(item.tag)"))
            }
            if let n = item.number { taken.insert(n) }
            try importItem(item, existingUpdated: byID[item.id]?.updated, into: pool, report: &report)
        }
    }

    /// Writes an item unless this pool already has it in a state at least as new: a second import picks up what
    /// changed in the old pool, but never undoes what was done in Relaybox since.
    private static func importItem(_ item: WorkItem, existingUpdated: Date?, into pool: TaskPool, report: inout Report) throws {
        if let existingUpdated, existingUpdated >= item.updated {
            report.unchanged += 1
            return
        }
        try pool.saveItem(item, keepUpdated: true)
        report.items += 1
    }

    // MARK: - Reading the old layout

    private static func subfolders(_ dir: URL) -> [URL] {
        ((try? PoolFile.list(dir)) ?? []).map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }
            .sorted()
            .map { dir.appendingPathComponent($0) }
    }

    static func parseFrontMatter(_ text: String) -> ([String: String], String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return ([:], text) }
        var meta: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            meta[key] = value
        }
        let body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (meta, body)
    }

    private static func readEvents(_ folder: URL) -> [Event] {
        let dir = folder.appendingPathComponent("events")
        let decoder = JSONDecoder()
        return ((try? PoolFile.list(dir)) ?? []).map(\.lastPathComponent)
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .sorted()
            .compactMap { try? decoder.decode(Event.self, from: PoolFile.read(dir.appendingPathComponent($0))) }
            .sorted { ($0.at ?? 0) < ($1.at ?? 0) }
    }

    private static func date(_ ms: Double?) -> Date? {
        ms.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    private static func isDiscarded(_ events: [Event]) -> Bool {
        events.last { $0.kind == "discarded" || $0.kind == "restored" }?.kind == "discarded"
    }

    /// A text file of the old pool as UTF-8, nil when it can't be read.
    private static func readText(_ url: URL) -> String? {
        guard let data = try? PoolFile.read(url) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func readItem(_ folder: URL, project: String?) -> WorkItem? {
        guard let text = readText(folder.appendingPathComponent("task.md")) else { return nil }
        let (meta, body) = parseFrontMatter(text)
        let events = readEvents(folder)

        var stage = Stage.normalized(events.last { $0.kind == "moved" }?.to ?? "ideas")
        if events.contains(where: { $0.kind == "shipped" }) { stage = .done }

        let criteria: [Criterion] = (events.last { $0.kind == "criteria" }?.criteria ?? []).map {
            Criterion(id: $0.id ?? UUID().uuidString, text: $0.text, checked: $0.done ?? false)
        }
        let notes: [ItemNote] = events.filter { $0.kind == "note" }.compactMap { e in
            guard let t = e.text, !t.isEmpty else { return nil }
            return ItemNote(date: date(e.at) ?? Date(), machine: e.mac ?? "", text: t)
        }
        let featureTo = events.last { $0.kind == "feature" }?.to
        let created = meta["created"].flatMap { ISO8601DateFormatter().date(from: $0) } ?? date(events.first?.at) ?? Date()
        let updated = date(events.last?.at) ?? created
        return WorkItem(
            id: folder.lastPathComponent,
            number: meta["nr"].flatMap { Int($0) },
            project: project,
            title: meta["title"] ?? folder.lastPathComponent,
            details: body,
            stage: stage,
            isBug: meta["kind"] == "bug" || events.contains { $0.kind == "urgency" },
            featureID: (featureTo?.isEmpty ?? true) ? nil : featureTo,
            criteria: criteria,
            notes: notes,
            created: created,
            updated: updated,
            isDiscarded: isDiscarded(events)
        )
    }

    private static func readFeature(_ folder: URL, project: String) -> Feature? {
        guard let text = readText(folder.appendingPathComponent("feature.md")) else { return nil }
        let (meta, body) = parseFrontMatter(text)
        let events = readEvents(folder)
        return Feature(
            id: folder.lastPathComponent,
            number: meta["nr"].flatMap { Int($0) },
            project: project,
            title: meta["title"] ?? folder.lastPathComponent,
            details: body,
            created: meta["created"].flatMap { ISO8601DateFormatter().date(from: $0) } ?? date(events.first?.at) ?? Date(),
            isDiscarded: isDiscarded(events)
        )
    }
}
