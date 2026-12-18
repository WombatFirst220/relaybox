#if DEBUG
import AppKit
import ApplicationServices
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
/// - `RELAYBOX_DEBUG_BLATT` = `archivieren:<Projekt>` | `reaktivieren:<Name oder owner/repo>` (in the Archiv) |
///   `entfernen:<Projekt>` | `neue-idee` (in the „Eingang“) |
///   `neues-feature:<Projekt>` | `bild:<Projekt>` („Bild erzeugen“) | `neue-kategorie` |
///   `einstellungen-ki` | `einstellungen-pool` | `stand-holen`
///   (`stand-holen`: „Stand holen“ for all projects, as if clicked – shows its toast or notice) |
///   `backlog-gemeinsam:<Projekt>` („Backlog gemeinsam führen?“, no branch on the server) |
///   `backlog-dazulegen:<Projekt>` („… hat schon ein gemeinsames Backlog“ with 37 items on the server) |
///   `backlog-privat:<Projekt>` („wieder privat führen?“; greyed out with `RELAYBOX_DEBUG_BACKLOG=wartet:<n>`) |
///   `backlog-neu-verbinden:<Projekt>` – the sheets of the shared backlog without asking a server (the numbers of
///   the server are made up; clicking in them acts on the test pool for real) |
///   `doku:<Projekt>` – the sheet „Doku …“ of the project (a change in it acts on the test pool for real)
/// - `RELAYBOX_DEBUG_BACKLOG` = `gemeinsam` | `wartet:<n>` | `offline` | `angeboten`, optionally `…@<Projekt>` – the
///   selected project (else the first) shows as a shared backlog, with its first n items waiting (`wartet`), as a
///   server that didn't answer (`offline`: one item waits and the toast says so), or as a private project whose
///   repository offers a shared backlog (`angeboten`: the hint above the board). Only the marks: nothing is written
/// - `RELAYBOX_DEBUG_DIENST` = `bereit` | `baut` | `fehler` | `still`, optionally `…@<Projekt>` – a made-up Relaybox-Dienst
///   „bauserver“ in the pool, allowed in the selected project (else the first; unless its `dienst.json` says something
///   about „bauserver“): `bereit` – alive, the first open item released; `baut` – it builds the first item in „Bauen“
///   (else the first open one); `fehler` – the first open item failed; `still` – its last sign of life is two hours
///   old (the hint at the project). Only the marks: nothing is written; clicking acts on the test pool for real
/// - `RELAYBOX_DEBUG_DOKU` = `geschrieben` | `veraltet` | `fehlt` – the line „Doku“ in the inspector shows every item's
///   documentation in this state (written two days ago, outdated, missing), whatever lies in the project folder. Only
///   what is shown: nothing is written; „Öffnen“ then finds no file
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
///   - `rechner:<Name>` – opens the settings (tab „pool“), types the name under „Dieser Rechner“ and clicks „Ändern“
///   - `projekte-ordner:<Ordner>` – opens the settings (tab „pool“) and picks this folder with „Ändern …“ next to
///     „Projekte-Ordner“ (greyed out with `RELAYBOX_PROJECTS` set: then only the result line says so)
///     (both write the configuration: only with `RELAYBOX_CONFIG` set – otherwise nothing is clicked)
///   - `update-suchen` – opens the settings (tab „pool“) and clicks „Nach neuer Fassung suchen“ (only with
///     `RELAYBOX_DEBUG_UPDATE` set, so GitHub isn't asked – otherwise nothing is clicked)
/// - `RELAYBOX_DEBUG_TASTEN` = comma list of key presses, sent inside the app (no Accessibility permission needed),
///   the first 3 s after the start, then 1 s apart: `text:<Zeichen>` types them; otherwise a key with optional
///   `cmd-`/`shift-`/`opt-`/`ctrl-` in front, e.g. `return`, `esc`, `tab`, `space`, `hoch`/`runter`/`links`/`rechts`
///   (arrow keys), `cmd-return`, `cmd-n`, `shift-cmd-n`,
///   `opt-cmd-r`, `cmd-1`; `pause` waits one more second; `klick:<x>x<y>` clicks into the main window at that point
///   (points from its top left, as in its window picture); `rechtsklick:<x>x<y>` right-clicks there (opens a context
///   menu, which then takes `runter`/`rechts`/`return`; the window picture shows it);
///   `menue:<Titel>` chooses that menu item as if clicked
///   (greyed out: nothing happens); `leiste:<Titel>` chooses that item in the menu of the app's menu bar icon;
///   `nach-hinten` puts the main window behind the windows of other apps (the app is no longer in front);
///   `fenster` writes which main windows are on screen and whether the app is in front. Each step is logged on
///   stderr. Shortcuts with Shift don't arrive as made here (the menu matches against the real Shift key) – use
///   `menue:` for them.
/// - `RELAYBOX_DEBUG_MODELLE` = `1` | `projekt` – the settings on the tab „KI & Terminal“ (AIs and models per role),
///   or with `projekt` the sheet „KI und Modelle für dieses Projekt …“ of the first project
/// - `RELAYBOX_DEBUG_ERSCHEINUNG` = `hell` | `dunkel` – the app in light or dark mode, whatever the system uses (for
///   window pictures in both modes without switching the Mac)
/// - `RELAYBOX_DEBUG_MELDUNG` = text – shown as a toast 1.5 s after the start (as any message of the app would be:
///   its time on screen by length, said by VoiceOver)
/// - `RELAYBOX_DEBUG_MENUE` = `1` – writes the app's menu bar (titles, shortcuts, greyed out or not) to stderr,
///   2 s after the start and once more after the last key press of `RELAYBOX_DEBUG_TASTEN`
/// - `RELAYBOX_DEBUG_BEDIENHILFEN` = `1` – writes what VoiceOver gets from the main window (role, name, value,
///   tooltip; one line per element) to stderr, 3 s after the start and once more after the last key press of
///   `RELAYBOX_DEBUG_TASTEN` – read in the app itself, no Accessibility permission needed. Controls without a name
///   are marked `OHNE NAMEN`. From the start on, every announcement the app asks VoiceOver to say is written as
///   `Ansage: <Text>`.
/// - `RELAYBOX_DEBUG_TERMINAL` = `protokoll` – nothing is started in the Terminal: the command line the app would
///   run there (`rb …`, `gh auth login …`) is written to stderr as `Terminal: <Befehl>` instead
/// - `RELAYBOX_DEBUG_UPDATE` = `aktuell` | `neu:<Fassung>` | `fehler` | `suche` – answers the update search instead of
///   GitHub (after 1.5 s; `suche` never answers, so „Suche …“ stays): „ist aktuell“, „Neue Fassung … verfügbar“,
///   „GitHub war nicht erreichbar“. Without it a search in the Debug build asks GitHub; at the start it never asks.
/// - `RELAYBOX_DEBUG_LESEPAUSE` = seconds – every read of the whole pool waits that long first (as a sync folder
///   that downloads files on demand would): shows „Lade Pool …“ at the start and „Lese Pool …“ in the toolbar
///   when reading again. It works in `PoolFile` too (the first job of every reader thread waits): from 5 seconds on
///   the read runs into the time limit – the notice „Der Pool antwortet nicht“ at the top
/// - `RELAYBOX_DEBUG_NUR_ONLINE` = `<Teil des Namens>[:<dienst>]` – every pool file and folder whose name contains the
///   part counts as kept only online by the sync service (`kdrive`, `icloud`, `onedrive`, `dropbox`, `googledrive`,
///   `box`, `nextcloud`, `owncloud`, `unbekannt`): the notice „… Dateien im Pool liegen nur online“ at the top, with
///   „So geht’s“ for that service. Read by `PoolFile` itself – nothing here needs to pass it on
/// - `RELAYBOX_DEBUG_SELBSTBILD` = `<bild.png>` – the app draws its main window into this file itself (an open sheet
///   as `<bild>-blatt.png` next to it), `RELAYBOX_DEBUG_SELBSTBILD_NACH` seconds after the start (default 5): for
///   window pictures where `screencapture` may not record. Only the app's own windows; menus and the sidebar's list
///   aren't in it (drawn by the system behind the window), translucent backgrounds without what lies behind them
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

        if let models = value("RELAYBOX_DEBUG_MODELLE") {
            switch models.lowercased() {
            case "1": store.debugSettingsTab = "ki"
            case "projekt":
                if let first = store.projects.first { store.debugProjectDrives = first.name }
                else { report("RELAYBOX_DEBUG_MODELLE=projekt: kein Projekt im Pool") }
            default: report("RELAYBOX_DEBUG_MODELLE: „\(models)“ – erwartet 1 oder projekt")
            }
        }

        if let doc = value("RELAYBOX_DEBUG_DOKU") {
            switch doc.lowercased() {
            case "geschrieben", "veraltet", "fehlt": debugDoc = doc.lowercased()
            default: report("RELAYBOX_DEBUG_DOKU: „\(doc)“ – erwartet geschrieben, veraltet oder fehlt")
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
                    steps.append { Task { await store.createItem(project: nil, title: title, details: "", isBug: false) } }
                } else if lower.hasPrefix("uebernehmen:") {
                    let folder = String(click.dropFirst("uebernehmen:".count))
                    guard env["RELAYBOX_CONFIG"] != nil, env["RELAYBOX_POOL"] == nil else {
                        report("RELAYBOX_DEBUG_KLICK=uebernehmen nur mit RELAYBOX_CONFIG und ohne RELAYBOX_POOL – nichts geklickt")
                        continue
                    }
                    steps.append { Task { await store.importLegacyPool(into: folder) } }
                } else if lower.hasPrefix("rechner:") || lower.hasPrefix("projekte-ordner:") {
                    // „Ändern“ in Einstellungen › Pool & Rechner › Dieser Rechner – writes the configuration
                    guard env["RELAYBOX_CONFIG"] != nil else {
                        report("RELAYBOX_DEBUG_KLICK=\(click) nur mit RELAYBOX_CONFIG – nichts geklickt")
                        continue
                    }
                    store.debugSettingsClick = click
                    if store.debugSettingsTab == nil { store.debugSettingsTab = "pool" }
                } else if lower == "update-suchen" {
                    guard value("RELAYBOX_DEBUG_UPDATE") != nil else {
                        report("RELAYBOX_DEBUG_KLICK=update-suchen nur mit RELAYBOX_DEBUG_UPDATE (sonst fragte die App GitHub) – nichts geklickt")
                        continue
                    }
                    store.debugSettingsClick = click
                    if store.debugSettingsTab == nil { store.debugSettingsTab = "pool" }
                } else if lower == "widerrufen" {
                    steps.append { store.undoDiscard() }
                } else {
                    report("RELAYBOX_DEBUG_KLICK: „\(click)“ – erwartet rb-installieren, loeschen:<V-Nr>[+<V-Nr>], widerrufen, idee-anlegen:<Titel>, entfernen:<Projekt>, uebernehmen:<Ordner>, rechner:<Name>, projekte-ordner:<Ordner> oder update-suchen")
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

        if let keys = value("RELAYBOX_DEBUG_TASTEN") {
            var steps: [@MainActor () -> Void] = []
            for token in keys.split(separator: ",").map({ String($0).trimmingCharacters(in: .whitespaces) }) {
                if token.lowercased() == "pause" {
                    steps.append {}
                } else if token.lowercased().hasPrefix("menue:") {
                    let title = String(token.dropFirst("menue:".count))
                    steps.append { chooseMenuItem(title) }
                } else if token.lowercased().hasPrefix("leiste:") {
                    let title = String(token.dropFirst("leiste:".count))
                    steps.append { chooseMenuBarExtraItem(title) }
                } else if token.lowercased() == "fenster" {
                    steps.append { reportWindows() }
                } else if token.lowercased() == "nach-hinten" {
                    steps.append {
                        report("Fenster nach hinten, App nicht mehr vorn")
                        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.orderBack(nil)
                        NSApp.deactivate()
                    }
                } else if token.lowercased().hasPrefix("rechtsklick:") {
                    // a right click (opens the context menu there); the menu then takes the arrow keys and return
                    let xy = token.dropFirst("rechtsklick:".count).lowercased().split(separator: "x").compactMap { Double($0) }
                    guard xy.count == 2 else {
                        report("RELAYBOX_DEBUG_TASTEN: „\(token)“ – erwartet rechtsklick:<x>x<y>, z. B. rechtsklick:90x120")
                        continue
                    }
                    steps.append {
                        report("Rechtsklick: \(Int(xy[0]))×\(Int(xy[1]))")
                        click(atX: xy[0], y: xy[1], right: true)
                    }
                } else if token.lowercased().hasPrefix("klick:") {
                    // a mouse click at x×y points from the top left of the main window (as in its window picture)
                    let xy = token.dropFirst("klick:".count).lowercased().split(separator: "x").compactMap { Double($0) }
                    guard xy.count == 2 else {
                        report("RELAYBOX_DEBUG_TASTEN: „\(token)“ – erwartet klick:<x>x<y>, z. B. klick:390x288")
                        continue
                    }
                    steps.append {
                        report("Klick: \(Int(xy[0]))×\(Int(xy[1]))")
                        click(atX: xy[0], y: xy[1])
                    }
                } else if token.lowercased().hasPrefix("text:") {
                    let text = String(token.dropFirst("text:".count))
                    steps.append {
                        report("Taste: Text „\(text)“")
                        for ch in text { post(String(ch), keyCode: 0, modifiers: []) }
                    }
                } else if let (chars, code, mods) = keyPress(token) {
                    steps.append {
                        report("Taste: \(token)")
                        post(chars, keyCode: code, modifiers: mods)
                    }
                } else {
                    report("RELAYBOX_DEBUG_TASTEN: „\(token)“ – unbekannte Taste")
                }
            }
            let dumpAfter = value("RELAYBOX_DEBUG_MENUE") != nil
            let accessibilityAfter = value("RELAYBOX_DEBUG_BEDIENHILFEN") != nil
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                for step in steps {
                    step()
                    try? await Task.sleep(for: .seconds(1))
                }
                if dumpAfter { dumpMenu() }
                if accessibilityAfter { dumpAccessibility() }
            }
        }

        if let look = value("RELAYBOX_DEBUG_ERSCHEINUNG") {
            switch look.lowercased() {
            case "hell": NSApp.appearance = NSAppearance(named: .aqua)
            case "dunkel": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: report("RELAYBOX_DEBUG_ERSCHEINUNG: „\(look)“ – erwartet hell oder dunkel")
            }
        }

        if let message = value("RELAYBOX_DEBUG_MELDUNG") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                report("Meldung für \(RelayboxStore.toastDuration(for: message)) s: \(message)")
                store.showToast(message)
            }
        }

        if value("RELAYBOX_DEBUG_MENUE") != nil {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                dumpMenu()
            }
        }

        if value("RELAYBOX_DEBUG_BEDIENHILFEN") != nil {
            listenForAnnouncements()
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                dumpAccessibility()
            }
        }

        if let path = value("RELAYBOX_DEBUG_SELBSTBILD") {
            let after = value("RELAYBOX_DEBUG_SELBSTBILD_NACH").flatMap(Double.init) ?? 5
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(after))
                writeWindowPicture(to: path)
            }
        }

        if let raw = value("RELAYBOX_DEBUG_BACKLOG") {
            let parts = raw.split(separator: "@", maxSplits: 1).map(String.init)
            let named = parts.count > 1 ? parts[1] : nil
            let project = named.flatMap { n in store.projects.first { $0.name.lowercased() == n.lowercased() } }
                ?? store.selectedProject ?? store.projects.first
            if let project, named == nil || project.name.lowercased() == named?.lowercased() {
                debugBacklog = (project.name, parts[0].lowercased())
                store.refreshBacklogStatuses()
                if debugBacklog?.mode == "offline" {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        let status = store.backlogStatuses[project.name] ?? BacklogStatus(isShared: true, pending: 1)
                        if let offline = SharedBacklog.unreachableResult(project: project.name, status: status) {
                            store.showBacklogToast([RelayboxStore.ProjectBacklogResult(project: project.name, result: offline)])
                        }
                    }
                }
            } else {
                report("RELAYBOX_DEBUG_BACKLOG: kein Projekt „\(named ?? "")“")
            }
        }

        if let raw = value("RELAYBOX_DEBUG_DIENST") {
            let parts = raw.split(separator: "@", maxSplits: 1).map(String.init)
            let named = parts.count > 1 ? parts[1] : nil
            let mode = parts[0].lowercased()
            let project = named.flatMap { n in store.projects.first { $0.name.lowercased() == n.lowercased() } }
                ?? store.selectedProject ?? store.projects.first
            if !["bereit", "baut", "fehler", "still"].contains(mode) {
                report("RELAYBOX_DEBUG_DIENST: „\(mode)“ – erwartet bereit, baut, fehler oder still")
            } else if let project, named == nil || project.name.lowercased() == named?.lowercased() {
                debugDienst = (project.name, mode)
            } else {
                report("RELAYBOX_DEBUG_DIENST: kein Projekt „\(named ?? "")“")
            }
        }

        if let sheet = value("RELAYBOX_DEBUG_BLATT"), sheet.lowercased().hasPrefix("backlog-") {
            let colon = sheet.firstIndex(of: ":")
            let kind = colon.map { String(sheet[..<$0]).lowercased() } ?? sheet.lowercased()
            let name = colon.map { String(sheet[sheet.index(after: $0)...]) } ?? ""
            guard let project = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }),
                  let config = store.config else {
                report("RELAYBOX_DEBUG_BLATT: kein Projekt „\(name)“")
                return
            }
            store.selectedProjectName = project.name
            let own = store.items(of: project.name).count
            let plan = AdoptPlan(project: project.name, remote: project.remote, items: own, features: 0, attachments: 0,
                                 branchExists: kind == "backlog-dazulegen", serverItems: kind == "backlog-dazulegen" ? 37 : 0,
                                 copy: SharedBacklog.copyDir(project: project.name, stateDir: TaskPool(config: config).stateDir))
            switch kind {
            case "backlog-gemeinsam": store.backlogSheet = .adopt(plan)
            case "backlog-dazulegen": store.backlogSheet = .addOwn(plan)
            case "backlog-privat":
                store.backlogSheet = .leave(project: project.name, items: own,
                                            pending: debugBacklog?.mode.hasPrefix("wartet:") == true
                                                ? Int(debugBacklog?.mode.dropFirst("wartet:".count) ?? "") ?? 0 : 0)
            case "backlog-neu-verbinden": store.backlogSheet = .reconnect(project: project.name)
            default: report("RELAYBOX_DEBUG_BLATT: „\(sheet)“ – erwartet backlog-gemeinsam, backlog-dazulegen, backlog-privat oder backlog-neu-verbinden mit :<Projekt>")
            }
        } else if let sheet = value("RELAYBOX_DEBUG_BLATT") {
            if sheet.lowercased().hasPrefix("bild:") {
                let name = String(sheet.dropFirst("bild:".count))
                if let hit = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    store.selectedProjectName = hit.name
                    store.debugOpenAssetSheet = true
                } else {
                    report("RELAYBOX_DEBUG_BLATT: kein Projekt „\(name)“")
                }
            } else if sheet.lowercased().hasPrefix("archivieren:") {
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
            } else if sheet.lowercased().hasPrefix("reaktivieren:") {
                // the question „… wieder aktivieren?“ of this archive entry (name or owner/repo), in the Archiv
                store.selectedProjectName = RelayboxStore.archiveSelection
                store.debugReactivate = String(sheet.dropFirst("reaktivieren:".count))
            } else if sheet.lowercased().hasPrefix("doku:") {
                let name = String(sheet.dropFirst("doku:".count))
                if let hit = store.projects.first(where: { $0.name.lowercased() == name.lowercased() }) {
                    store.selectedProjectName = hit.name
                    store.debugDocSheet = hit.name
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
                case "neue-kategorie": store.debugOpenNewCategory = true
                case "einstellungen-pool": store.debugSettingsTab = "pool"
                case "stand-holen": Task { await store.syncProjects() }
                default: report("RELAYBOX_DEBUG_BLATT: „\(sheet)“ – erwartet archivieren:<Projekt>, bild:<Projekt>, reaktivieren:<Name>, entfernen:<Projekt>, doku:<Projekt>, neue-idee, neues-feature:<Projekt>, neue-kategorie, einstellungen-ki, einstellungen-pool oder stand-holen")
                }
            }
        }
    }

    /// Presses for `RELAYBOX_DEBUG_TASTEN`: (characters, key code, modifiers) or nil for an unknown key name.
    /// `RELAYBOX_DEBUG_SELBSTBILD`: the main window (and its sheet) drawn by the app itself into PNG files.
    static func writeWindowPicture(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" && $0.isVisible })
            ?? NSApp.mainWindow else {
            report("Selbstbild: kein Hauptfenster")
            return
        }
        savePicture(of: window, to: path)
        if let sheet = window.attachedSheet {
            let url = URL(fileURLWithPath: path)
            let name = url.deletingPathExtension().lastPathComponent + "-blatt.png"
            savePicture(of: sheet, to: url.deletingLastPathComponent().appendingPathComponent(name).path)
        }
    }

    private static func savePicture(of window: NSWindow, to path: String) {
        // the frame view: the content with the title bar and the toolbar
        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            report("Selbstbild: Fenster ließ sich nicht zeichnen")
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            report("Selbstbild: \(path)")
        } catch {
            report("Selbstbild: \(error.localizedDescription)")
        }
    }

    /// `RELAYBOX_DEBUG_BACKLOG`: the project and how its backlog shows (nil: as it really is).
    static var debugBacklog: (project: String, mode: String)?

    /// Puts the marks of `RELAYBOX_DEBUG_BACKLOG` over what the store read (`refreshBacklogStatuses`).
    static func overrideBacklog(_ statuses: inout [String: BacklogStatus], store: RelayboxStore) {
        guard let (project, mode) = debugBacklog else { return }
        let ids = store.items(of: project).map(\.id)
        switch mode {
        case "gemeinsam":
            statuses[project] = BacklogStatus(isShared: true, lastSync: Date())
        case "offline":
            statuses[project] = BacklogStatus(isShared: true, lastSync: Date().addingTimeInterval(-600), pending: 1,
                                              pendingItemIDs: Array(ids.prefix(1)))
        case "angeboten":
            statuses[project] = nil
            store.offeredBacklogs.insert(project)
        case let m where m.hasPrefix("wartet:"):
            let n = max(0, Int(m.dropFirst("wartet:".count)) ?? 0)
            statuses[project] = BacklogStatus(isShared: true, lastSync: Date(), pending: n, pendingItemIDs: Array(ids.prefix(n)))
        default:
            report("RELAYBOX_DEBUG_BACKLOG: „\(mode)“ – erwartet gemeinsam, wartet:<Anzahl>, offline oder angeboten")
            debugBacklog = nil
        }
    }

    /// `RELAYBOX_DEBUG_DOKU`: the state every item's documentation shows (nil: as it really is).
    static var debugDoc: String?

    /// Puts the state of `RELAYBOX_DEBUG_DOKU` over what the store read (`docLook`): written or outdated two days ago
    /// under the path Relaybox would choose, or missing. Nothing is written.
    static func overrideDoc(_ look: inout DocLook, item: WorkItem, projectDir: URL?) {
        guard let mode = debugDoc else { return }
        let path = DocPaths.itemDoc(item, settings: DocSettings(folder: look.folder))
        let day = Date().addingTimeInterval(-2 * 86_400)
        switch mode {
        case "geschrieben": look.state = .written(path: path, date: day)
        case "veraltet": look.state = .outdated(path: path, date: day)
        default: look.state = .missing
        }
        look.file = look.state.canShow ? projectDir?.appendingPathComponent(path) : nil
    }

    /// `RELAYBOX_DEBUG_DIENST`: the project and the state of the made-up dienst „bauserver“ (nil: as it really is).
    static var debugDienst: (project: String, mode: String)?
    static let debugDienstName = "bauserver"

    /// Puts the made-up dienst of `RELAYBOX_DEBUG_DIENST` over what the store read (`refreshDienst`): its sign of life
    /// (`still`: two hours old) and – unless the project says something about it itself – its permission there.
    static func overrideDienst(_ statuses: inout [DienstStatus], _ permissions: inout [String: DienstPermission],
                               store: RelayboxStore) {
        guard let (project, mode) = debugDienst else { return }
        let name = debugDienstName
        let now = Date()
        if !statuses.contains(where: { $0.name == name }) {
            let building = mode == "baut" ? debugDienstItem(project: project, mode: mode, store: store) : nil
            statuses.append(DienstStatus(
                name: name, version: RelayboxVersion.current,
                heartbeat: mode == "still" ? now.addingTimeInterval(-2 * 3600) : now.addingTimeInterval(-20),
                running: building.map { DienstStatus.Running(project: project, item: $0.id, phase: "bauen") },
                runsToday: 3, runsPerDay: 10))
        }
        var permission = permissions[project] ?? DienstPermission()
        if permission.services[name] == nil {
            _ = permission.allow(name, by: "werkstatt-mac", at: now)
            permissions[project] = permission
        }
    }

    /// The item the made-up dienst works on: the first open one in „Bauen“ (`baut`), else the first open one.
    private static func debugDienstItem(project: String, mode: String, store: RelayboxStore) -> WorkItem? {
        let open = store.items(of: project).filter { $0.stage != .done }
        if mode == "baut", let building = open.first(where: { $0.stage == .build }) { return building }
        return open.first
    }

    /// The notes the made-up dienst adds to `item` (nil: none) – only while the item has no dienst note of its own.
    static func dienstNotes(for item: WorkItem, store: RelayboxStore) -> [ItemNote]? {
        guard let (project, mode) = debugDienst, item.project == project, mode != "still",
              debugDienstItem(project: project, mode: mode, store: store)?.id == item.id,
              !item.notes.contains(where: { if case .dienst = $0.kind { true } else { false } }) else { return nil }
        let name = debugDienstName
        let at = Date().addingTimeInterval(-12 * 60)
        switch mode {
        case "bereit":
            return [ItemNote(date: at, machine: "werkstatt-mac", text: DienstMarker.release(dienst: name))]
        case "baut":
            return [ItemNote(date: at, machine: "werkstatt-mac", text: DienstMarker.release(dienst: name)),
                    ItemNote(date: at.addingTimeInterval(30), machine: name, text: DienstMarker.start(dienst: name, drive: .claude))]
        default:
            return [ItemNote(date: at, machine: "werkstatt-mac", text: DienstMarker.release(dienst: name)),
                    ItemNote(date: at.addingTimeInterval(60), machine: name,
                             text: DienstMarker.failed(dienst: name, sentence: "Claude Code ist auf „\(name)“ nicht mehr angemeldet."))]
        }
    }

    static func keyPress(_ token: String) -> (String, UInt16, NSEvent.ModifierFlags)? {
        var rest = token.lowercased()
        var mods: NSEvent.ModifierFlags = []
        let prefixes: [(String, NSEvent.ModifierFlags)] = [("cmd-", .command), ("shift-", .shift), ("opt-", .option), ("ctrl-", .control)]
        var found = true
        while found {
            found = false
            for (prefix, flag) in prefixes where rest.hasPrefix(prefix) && rest.count > prefix.count {
                mods.insert(flag)
                rest.removeFirst(prefix.count)
                found = true
            }
        }
        let named: [String: (String, UInt16)] = ["return": ("\r", 36), "esc": ("\u{1b}", 53), "tab": ("\t", 48), "space": (" ", 49)]
        if let hit = named[rest] { return (hit.0, hit.1, mods) }
        // arrow keys carry the function and number-pad flags, like the real keys
        let arrows: [String: (String, UInt16)] = [
            "hoch": ("\u{F700}", 126), "runter": ("\u{F701}", 125), "links": ("\u{F702}", 123), "rechts": ("\u{F703}", 124),
        ]
        if let hit = arrows[rest] { return (hit.0, hit.1, mods.union([.function, .numericPad])) }
        let codes: [Character: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
            "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26,
            "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        ]
        guard rest.count == 1, let ch = rest.first else { return nil }
        return (rest, codes[ch] ?? 0, mods)
    }

    /// Sends one key press to the key window (a sheet, if one is open) through the app's normal event queue – menus,
    /// default buttons and text fields see it like a real press.
    static func post(_ chars: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        NSApp.activate()
        let main = NSApp.windows.first { $0.identifier?.rawValue == "main" }
        guard let window = NSApp.keyWindow ?? main?.attachedSheet ?? main else {
            report("RELAYBOX_DEBUG_TASTEN: kein Fenster für den Tastendruck")
            return
        }
        // like a real keyboard: Shift changes the letter in both (`charactersIgnoringModifiers` keeps Shift)
        var shown = chars
        if modifiers.contains(.shift), chars.count == 1, chars.first?.isLetter == true { shown = chars.uppercased() }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: shown, charactersIgnoringModifiers: shown,
                isARepeat: false, keyCode: keyCode
            ) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Sends one left click to the main window through the app's event queue; `x`/`y` in points from its top left.
    static func click(atX x: Double, y: Double, right: Bool = false) {
        NSApp.activate()
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) else {
            report("RELAYBOX_DEBUG_TASTEN: kein Hauptfenster für den Klick")
            return
        }
        let point = NSPoint(x: x, y: window.frame.height - y)
        let types: [NSEvent.EventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
        for type in types {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown || type == .rightMouseDown ? 1 : 0
            ) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Chooses the menu item titled `title` (any menu of the menu bar) – only when it is enabled, like a click.
    static func chooseMenuItem(_ title: String) {
        guard let bar = NSApp.mainMenu else { return }
        for top in bar.items {
            guard let menu = top.submenu else { continue }
            // as when the user opens it
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            if let index = menu.items.firstIndex(where: { $0.title == title }) {
                let item = menu.items[index]
                report("Menü gewählt: \(title)" + (item.isEnabled ? "" : " (grau – nichts passiert)"))
                if item.isEnabled { menu.performActionForItem(at: index) }
                return
            }
        }
        report("RELAYBOX_DEBUG_TASTEN: kein Menüpunkt „\(title)“")
    }

    /// Chooses the item titled `title` in the menu of the app's own menu bar icon (the `MenuBarExtra`), like a click:
    /// clicks the icon (its menu opens, the main thread tracks it), then chooses the item once the menu is open.
    static func chooseMenuBarExtraItem(_ title: String) {
        func statusButton(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, String(describing: type(of: button)).contains("StatusBarButton") { return button }
            for sub in view.subviews { if let hit = statusButton(in: sub) { return hit } }
            return nil
        }
        guard let button = NSApp.windows.lazy.compactMap({ $0.contentView.flatMap(statusButton(in:)) }).first else {
            return report("RELAYBOX_DEBUG_TASTEN: kein Menüleisten-Symbol der App gefunden")
        }
        barMenuTitle = title
        barMenuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu  // posted on the main thread
            MainActor.assumeIsolated {
                guard barMenuTitle != nil else { return }
                if let observer = barMenuObserver { NotificationCenter.default.removeObserver(observer) }
                barMenuObserver = nil
                barMenu = menu
                // choose after the menu is on screen (as a click would), from the tracking run loop
                RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                    MainActor.assumeIsolated { chooseInOpenBarMenu() }
                }
            }
        }
        button.performClick(nil)
    }

    private static var barMenuTitle: String?
    private static var barMenuObserver: NSObjectProtocol?
    private static weak var barMenu: NSMenu?

    private static func chooseInOpenBarMenu() {
        guard let title = barMenuTitle, let menu = barMenu else { return }
        barMenuTitle = nil
        menu.update()
        guard let index = menu.items.firstIndex(where: { $0.title == title }) else {
            menu.cancelTracking()
            return report("RELAYBOX_DEBUG_TASTEN: kein Eintrag „\(title)“ im Menüleisten-Symbol "
                + "(da: \(menu.items.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")))")
        }
        let item = menu.items[index]
        report("Menüleiste gewählt: \(title)" + (item.isEnabled ? "" : " (grau – nichts passiert)"))
        menu.cancelTracking()
        if item.isEnabled { menu.performActionForItem(at: index) }
    }

    /// The app's windows as text: which are on screen, which is in front, whether the app is active.
    static func reportWindows() {
        let shown = NSApp.windows.filter { $0.isVisible && $0.identifier?.rawValue == "main" }
        let front = NSApp.orderedWindows.first { $0.isVisible }
        report("Fenster: \(shown.count) Hauptfenster sichtbar, vorn: „\(front?.title ?? "–")“, App aktiv: \(NSApp.isActive ? "ja" : "nein")")
    }

    /// The menu bar as text (like an Accessibility excerpt): one line per item with its shortcut, `(grau)` when off.
    static func dumpMenu() {
        guard let menu = NSApp.mainMenu else { return report("Menü: keine Menüleiste") }
        // validate first, so greyed-out items show as they would when the user opens the menu
        func walk(_ menu: NSMenu, depth: Int) {
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            for item in menu.items {
                if item.isSeparatorItem {
                    report(String(repeating: "  ", count: depth) + "—")
                    continue
                }
                var key = ""
                if !item.keyEquivalent.isEmpty {
                    let m = item.keyEquivalentModifierMask
                    key = (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "")
                        + (m.contains(.command) ? "⌘" : "")
                    switch item.keyEquivalent {
                    case "\r": key += "↩"
                    case "\u{1b}": key += "Esc"
                    default: key += item.keyEquivalent.uppercased()
                    }
                }
                report(String(repeating: "  ", count: depth) + "Menü: \(item.title)" + (key.isEmpty ? "" : "  \(key)") + (item.isEnabled ? "" : "  (grau)"))
                if depth == 0, let sub = item.submenu { walk(sub, depth: 1) }
            }
        }
        walk(menu, depth: 0)
    }

    /// What VoiceOver gets from the main window, as text: one line per element with role, name, value and tooltip,
    /// indented by depth. Groups without a name of their own are left out (their children move up). A control (button,
    /// menu, check box, segment, link …) without a name gets `OHNE NAMEN`. Read through the accessibility interface
    /// from the app itself, like VoiceOver or Accessibility Inspector would (its own process needs no permission). On
    /// the main thread: a question to its own process is answered right in the asking thread, and AppKit builds the
    /// rows of lists and outlines only on the main thread (from another thread it warns about the autolayout engine).
    static func dumpAccessibility() {
        let lines = accessibilityLines(pid: getpid())
        report("Bedienhilfen: — Hauptfenster —")
        for line in lines { report("Bedienhilfen: " + line) }
        report("Bedienhilfen: — Ende —")
    }

    /// Writes every announcement for VoiceOver (`AccessibilityNotification.Announcement`) as `Ansage: <Text>` –
    /// observed like VoiceOver would, on a thread of its own (the main thread sends them).
    private static func listenForAnnouncements() {
        let pid = getpid()
        Thread.detachNewThread {
            var observer: AXObserver?
            let made = AXObserverCreateWithInfoCallback(pid, { _, _, _, info, _ in
                let raw = (info as NSDictionary)[kAXAnnouncementKey as String]
                let text = (raw as? String) ?? (raw as? NSAttributedString)?.string ?? "\(info)"
                FileHandle.standardError.write(Data("Relaybox (Debug): Ansage: \(text)\n".utf8))
            }, &observer)
            guard made == .success, let observer,
                  AXObserverAddNotification(observer, AXUIElementCreateApplication(pid),
                                            kAXAnnouncementRequestedNotification as CFString, nil) == .success else {
                FileHandle.standardError.write(Data("Relaybox (Debug): Ansagen lassen sich nicht mitlesen\n".utf8))
                return
            }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
            CFRunLoopRun()
        }
    }

    private static func accessibilityLines(pid: pid_t) -> [String] {
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func text(_ element: AXUIElement, _ name: String) -> String {
            switch attribute(element, name) {
            case let s as String: s
            case let n as NSNumber: n.stringValue
            default: ""
            }
        }
        let controls: Set<String> = [
            "AXButton", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXDisclosureTriangle",
            "AXIncrementor",
        ]
        let plain: Set<String> = ["AXGroup", "AXUnknown", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", ""]
        var lines: [String] = []
        func walk(_ element: AXUIElement, depth: Int) {
            guard lines.count < 3000 else { return }
            let role = text(element, kAXRoleAttribute)
            // the title bar's close/minimise/zoom buttons: named by the system from their kind
            let subrole = text(element, kAXSubroleAttribute)
            if ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"].contains(subrole) {
                lines.append(String(repeating: "  ", count: depth) + "[\(subrole.replacingOccurrences(of: "AX", with: ""))]")
                return
            }
            let label = text(element, kAXDescriptionAttribute)
            let title = text(element, kAXTitleAttribute)
            let value = text(element, kAXValueAttribute)
            let help = text(element, kAXHelpAttribute)
            let name = label.isEmpty ? title : label
            var next = depth
            if !(plain.contains(role) && name.isEmpty) {
                var line = String(repeating: "  ", count: depth) + "[\(role.replacingOccurrences(of: "AX", with: ""))]"
                if !name.isEmpty { line += " „\(name)“" }
                if !value.isEmpty, value != name { line += " Wert „\(value)“" }
                if !help.isEmpty, help != name { line += " Tooltip „\(help)“" }
                if controls.contains(role), name.isEmpty { line += "  OHNE NAMEN" }
                if controls.contains(role), (attribute(element, kAXEnabledAttribute) as? Bool) == false { line += "  (gesperrt)" }
                lines.append(line)
                next = depth + 1
            }
            for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                walk(child, depth: next)
            }
        }
        let app = AXUIElementCreateApplication(pid)
        let windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        // the main window: the one with the most children is good enough (the settings have their own window)
        guard let main = windows.max(by: { ((attribute($0, kAXChildrenAttribute) as? [AXUIElement])?.count ?? 0)
            < ((attribute($1, kAXChildrenAttribute) as? [AXUIElement])?.count ?? 0) }) else {
            return ["kein Fenster gefunden"]
        }
        walk(main, depth: 0)
        return lines
    }

    /// A start value that doesn't fit: said on stderr of the Debug build (the script shows it), nothing else happens.
    /// `RELAYBOX_DEBUG_LESEPAUSE`: called at the start of every read of the whole pool (off the main thread).
    nonisolated static func slowPoolRead() {
        guard let raw = ProcessInfo.processInfo.environment["RELAYBOX_DEBUG_LESEPAUSE"], let seconds = Double(raw), seconds > 0 else { return }
        Thread.sleep(forTimeInterval: seconds)
    }

    /// `RELAYBOX_DEBUG_TERMINAL=protokoll`: the Terminal launcher only logs its command line.
    static var logsTerminalCommands: Bool {
        ProcessInfo.processInfo.environment["RELAYBOX_DEBUG_TERMINAL"]?.lowercased() == "protokoll"
    }

    /// Writes the program chosen under „Sitzungen öffnen in“, when it isn't Terminal (before the command line).
    /// With `choices`: every program offered there, once they are found.
    static func logTerminalProgram(_ name: String, choices: Bool = false) {
        report((choices ? "Terminal-Programme zur Wahl: " : "Terminal-Programm: ") + name)
    }

    /// Writes the command line the Terminal would have run (instead of starting it).
    static func logTerminalCommand(_ command: String) {
        report("Terminal: \(command)")
    }

    /// The answer of `RELAYBOX_DEBUG_UPDATE` to an update search (nil: not set – then GitHub is asked).
    static func updateAnswer() async -> GitHubUpdater.CheckResult? {
        guard let raw = ProcessInfo.processInfo.environment["RELAYBOX_DEBUG_UPDATE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let lower = raw.lowercased()
        if lower == "suche" {
            try? await Task.sleep(for: .seconds(3600))
            return .failed
        }
        try? await Task.sleep(for: .seconds(1.5))
        switch lower {
        case "aktuell": return .upToDate
        case "fehler": return .failed
        default:
            guard lower.hasPrefix("neu:") else {
                report("RELAYBOX_DEBUG_UPDATE: „\(raw)“ – erwartet aktuell, neu:<Fassung>, fehler oder suche")
                return .failed
            }
            let version = String(raw.dropFirst("neu:".count))
            let page = URL(string: "https://github.com/\(GitHubUpdater.defaultRepo)/releases/tag/v\(version)")
                ?? URL(fileURLWithPath: "/")
            return .available(GitHubUpdater.ReleaseInfo(version: version, title: "Relaybox \(version)", notes: "",
                                                        pageURL: page, downloadURL: nil))
        }
    }

    private static func report(_ text: String) {
        FileHandle.standardError.write(Data("Relaybox (Debug): \(text)\n".utf8))
    }
}
#endif
