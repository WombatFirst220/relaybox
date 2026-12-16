#if DEBUG
import AppKit
import Foundation
import RelayboxCore

/// Start values for window pictures without a click – only in the Debug build (`scripts/fensterbild.sh`).
/// Read once at start from the environment:
/// - `RELAYBOX_DEBUG_AUSWAHL` = `eingang` | `archiv` | `<Projektname>` – what the sidebar selects
/// - `RELAYBOX_DEBUG_VORHABEN` = `V-3` / `B-2` – the inspector for this item of the selected project (or the inbox)
/// - `RELAYBOX_DEBUG_ANSICHT` = `spalten` | `liste` – the board's layout (not saved); `spalten,liste` switches to the
///   list 2 s after the start, as if clicked
/// - `RELAYBOX_DEBUG_MARKIERT` = `V-1,V-3` – these cards are marked on the first board shown
/// - `RELAYBOX_DEBUG_FILTER` = text in the filter field of the first board shown
/// - `RELAYBOX_DEBUG_WECHSEL` = `<Projekt>,<Projekt>` (or `eingang`) – every 2 s after the start the sidebar switches
///   to the next one (shows what stays and what is reset when the user picks another project)
/// - `RELAYBOX_DEBUG_GROESSE` = `880x560` – content size of the main window
/// - `RELAYBOX_DEBUG_BLATT` = `archivieren:<Projekt>` | `entfernen:<Projekt>` | `neue-idee` (in the „Eingang“) |
///   `neues-feature:<Projekt>` |
///   `einstellungen-ki` | `einstellungen-pool` | `stand-holen`
///   (`stand-holen`: „Stand holen“ for all projects, as if clicked – shows its toast or notice)
/// - `RELAYBOX_DEBUG_KLICK` = comma list of clicks:
///   - `rb-installieren` – opens the settings (tab „ki“) and clicks „rb … installieren“ there
///     (writes `$HOME/.local/bin/rb`: only with a scratch `HOME` – with the account's real home nothing is clicked)
///   - `loeschen:V-1+V-3` – deletes these items of the selection (as the trash button / „Löschen“ does), 2 s after start
///   - `widerrufen` – „Widerrufen“ in the toast, 2 s after the step before
///   - `idee-anlegen:<Titel>` – „Anlegen“ in „Neue Idee · Eingang“ with this title
///   - `entfernen:<Projekt>` – „Entfernen“ in the question „… aus Relaybox entfernen?“ (takes it off the test pool)
///   - `uebernehmen:<Ordner>` – „In neuen Pool übernehmen …“ with this folder picked, 2 s after the step before
///     (writes the configuration: only with `RELAYBOX_CONFIG` set and without `RELAYBOX_POOL`, which would hide the
///     new pool – otherwise nothing is clicked)
/// A Release build knows none of this: the whole file is Debug only.
@MainActor
enum DebugStart {
    static func apply(to store: RelayboxStore) {
        let env = ProcessInfo.processInfo.environment
        func value(_ key: String) -> String? {
            guard let raw = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
            return raw
        }

        if let selection = value("RELAYBOX_DEBUG_AUSWAHL") {
            switch selection.lowercased() {
            case "eingang": store.selectedProjectName = RelayboxStore.inboxSelection
            case "archiv": store.selectedProjectName = RelayboxStore.archiveSelection
            default:
                let hit = store.projects.first { $0.name.lowercased() == selection.lowercased() }
                if let hit { store.selectedProjectName = hit.name } else { report("RELAYBOX_DEBUG_AUSWAHL: kein Projekt „\(selection)“") }
            }
        }

        if let tag = value("RELAYBOX_DEBUG_VORHABEN") {
            let items = store.isInboxSelected ? store.inboxItems : store.selectedProject.map { store.items(of: $0.name) } ?? []
            if let item = items.first(where: { $0.tag.lowercased() == tag.lowercased() }) {
                store.inspectedItemID = item.id
            } else {
                report("RELAYBOX_DEBUG_VORHABEN: kein Vorhaben \(tag) in der Auswahl")
            }
        }

        if let layouts = value("RELAYBOX_DEBUG_ANSICHT") {
            var steps: [String] = []
            for layout in layouts.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) {
                switch layout {
                case "spalten": steps.append("columns")
                case "liste": steps.append("list")
                default: report("RELAYBOX_DEBUG_ANSICHT: „\(layout)“ – erwartet spalten oder liste")
                }
            }
            if let first = steps.first {
                store.debugLayout = first
                Task { @MainActor in
                    for next in steps.dropFirst() {
                        try? await Task.sleep(for: .seconds(2))
                        store.debugLayout = next
                    }
                }
            }
        }

        if let marks = value("RELAYBOX_DEBUG_MARKIERT") {
            store.debugMarks = marks.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }

        if let filter = value("RELAYBOX_DEBUG_FILTER") {
            store.debugFilter = filter
        }

        if let targets = value("RELAYBOX_DEBUG_WECHSEL") {
            var names: [String] = []
            for target in targets.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if target.lowercased() == "eingang" {
                    names.append(RelayboxStore.inboxSelection)
                } else if let hit = store.projects.first(where: { $0.name.lowercased() == target.lowercased() }) {
                    names.append(hit.name)
                } else {
                    report("RELAYBOX_DEBUG_WECHSEL: kein Projekt „\(target)“")
                }
            }
            Task { @MainActor in
                for name in names {
                    try? await Task.sleep(for: .seconds(2))
                    store.selectedProjectName = name
                }
            }
        }

        if let size = value("RELAYBOX_DEBUG_GROESSE") {
            let parts = size.lowercased().split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 {
                let target = NSSize(width: parts[0], height: parts[1])
                Task { @MainActor in
                    // the window exists only once the scene is on screen
                    try? await Task.sleep(for: .seconds(0.8))
                    NSApp.windows.first { $0.identifier?.rawValue == "main" }?.setContentSize(target)
                }
            } else {
                report("RELAYBOX_DEBUG_GROESSE: „\(size)“ – erwartet z. B. 880x560")
            }
        }

        if let clicks = value("RELAYBOX_DEBUG_KLICK") {
            // clicks in the window: one after another, 2 s apart (so each result can be seen)
            var steps: [@MainActor () -> Void] = []
            for click in clicks.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                let lower = click.lowercased()
                if lower == "rb-installieren" {
                    // never replace the real ~/.local/bin/rb with a link into a Debug build
                    guard let account = getpwuid(getuid()).flatMap({ String(validatingCString: $0.pointee.pw_dir) }),
                          URL(fileURLWithPath: RelayboxPaths.home).standardizedFileURL.path
                            != URL(fileURLWithPath: account).standardizedFileURL.path else {
                        report("RELAYBOX_DEBUG_KLICK=rb-installieren nur mit einem Wegwerf-HOME (HOME=<Temp-Ordner>) – nichts geklickt")
                        continue
                    }
                    store.debugSettingsClick = "rb-installieren"
                    if store.debugSettingsTab == nil { store.debugSettingsTab = "ki" }
                } else if lower.hasPrefix("loeschen:") {
                    let tags = Set(lower.dropFirst("loeschen:".count).split(separator: "+").map(String.init))
                    steps.append {
                        let items = store.isInboxSelected ? store.inboxItems : store.selectedProject.map { store.items(of: $0.name) } ?? []
                        let targets = items.filter { tags.contains($0.tag.lowercased()) }
                        if targets.isEmpty { report("RELAYBOX_DEBUG_KLICK: \(click) – kein solches Vorhaben in der Auswahl") }
                        store.discardItems(targets)
                    }
                } else if lower.hasPrefix("entfernen:") {
                    // „Entfernen“ in the question of RELAYBOX_DEBUG_BLATT=entfernen:<Projekt> (or without it)
                    let name = String(click.dropFirst("entfernen:".count))
                    steps.append {
                        guard let hit = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                            report("RELAYBOX_DEBUG_KLICK: kein Projekt „\(name)“")
                            return
                        }
                        store.debugRemoveProject = nil
                        store.removeProject(hit.name)
                    }
                } else if lower.hasPrefix("idee-anlegen:") {
                    // what „Anlegen“ in „Neue Idee · Eingang“ does
                    let title = String(click.dropFirst("idee-anlegen:".count))
                    steps.append { store.createItem(project: nil, title: title, details: "", isBug: false) }
                } else if lower.hasPrefix("uebernehmen:") {
                    let folder = String(click.dropFirst("uebernehmen:".count))
                    guard env["RELAYBOX_CONFIG"] != nil, env["RELAYBOX_POOL"] == nil else {
                        report("RELAYBOX_DEBUG_KLICK=uebernehmen nur mit RELAYBOX_CONFIG und ohne RELAYBOX_POOL – nichts geklickt")
                        continue
                    }
                    steps.append { Task { await store.importLegacyPool(into: folder) } }
                } else if lower == "widerrufen" {
                    steps.append { store.undoDiscard() }
                } else {
                    report("RELAYBOX_DEBUG_KLICK: „\(click)“ – erwartet rb-installieren, loeschen:<V-Nr>[+<V-Nr>], widerrufen, idee-anlegen:<Titel>, entfernen:<Projekt> oder uebernehmen:<Ordner>")
                }
            }
            if !steps.isEmpty {
                Task { @MainActor in
                    for step in steps {
                        try? await Task.sleep(for: .seconds(2))
                        step()
                    }
                }
            }
        }

        if let sheet = value("RELAYBOX_DEBUG_BLATT") {
            if sheet.lowercased().hasPrefix("archivieren:") {
                let name = String(sheet.dropFirst("archivieren:".count))
                Task { await store.prepareArchive(named: name) }
            } else if sheet.lowercased().hasPrefix("neues-feature:") {
                let name = String(sheet.dropFirst("neues-feature:".count))
                if let hit = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    store.selectedProjectName = hit.name
                    store.debugOpenNewFeature = true
                } else {
                    report("RELAYBOX_DEBUG_BLATT: kein Projekt „\(name)“")
                }
            } else if sheet.lowercased().hasPrefix("entfernen:") {
                let name = String(sheet.dropFirst("entfernen:".count))
                if let hit = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    store.debugRemoveProject = hit.name
                } else {
                    report("RELAYBOX_DEBUG_BLATT: kein Projekt „\(name)“")
                }
            } else {
                switch sheet.lowercased() {
                case "einstellungen-ki": store.debugSettingsTab = "ki"
                case "neue-idee":
                    store.selectedProjectName = RelayboxStore.inboxSelection
                    store.debugOpenNewIdea = true
                case "einstellungen-pool": store.debugSettingsTab = "pool"
                case "stand-holen": Task { await store.syncProjects() }
                default: report("RELAYBOX_DEBUG_BLATT: „\(sheet)“ – erwartet archivieren:<Projekt>, entfernen:<Projekt>, neue-idee, neues-feature:<Projekt>, einstellungen-ki, einstellungen-pool oder stand-holen")
                }
            }
        }
    }

    /// A start value that doesn't fit: said on stderr of the Debug build (the script shows it), nothing else happens.
    private static func report(_ text: String) {
        FileHandle.standardError.write(Data("Relaybox (Debug): \(text)\n".utf8))
    }
}
#endif
