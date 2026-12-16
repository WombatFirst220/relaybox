import AppKit
import RelayboxCore
import SwiftUI

@main
struct RelayboxApp: App {
    @State private var store = RelayboxStore()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("Relaybox", id: "main") {
            ContentView()
                .environment(store)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Neue Idee") { store.createRequest = .init(kind: .idea) }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(!store.canCreate)
                Button("Neuer Bug") { store.createRequest = .init(kind: .bug) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!store.canCreateBug)
                Divider()
                Button("Stand holen") { Task { await store.syncProjects() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(store.config == nil || store.busyMessage != nil)
                Button("Stand sichern") { Task { await store.parkProjects() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(store.config == nil || store.busyMessage != nil)
                Button("Neu einlesen") { store.reload() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                    .disabled(store.config == nil)
            }
            // next to Undo/Redo, which stay for text (⌘Z in a text field is not touched)
            CommandGroup(after: .undoRedo) {
                Button("Löschen widerrufen") { store.undoDiscard() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(store.lastDiscarded.isEmpty)
            }
            CommandGroup(after: .textEditing) {
                Button("Filtern …") { store.focusFilterTick += 1 }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!store.showsBoard)
            }
            CommandGroup(after: .toolbar) {
                Button("Als Spalten") { store.setBoardLayout("columns") }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(!store.showsBoard)
                Button("Als Liste") { store.setBoardLayout("list") }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(!store.showsBoard)
                // no Esc shortcut here: in the main menu it would catch Esc in the whole window (fields, sheets);
                // Esc closes the details through `onExitCommand` instead
                Button("Details schließen") { store.inspectedItemID = nil }
                    .disabled(store.inspectedItemID == nil)
            }
        }

        Settings {
            SettingsView()
                .environment(store)
        }

        MenuBarExtra("Relaybox", systemImage: "arrow.triangle.2.circlepath.circle.fill") {
            // always shows the window: opens it when closed, brings it to the front when it lies behind other apps
            // (`openWindow` of a single `Window` never makes a second one); hiding stays with ⌘W / ⌘H
            Button("Relaybox-Fenster zeigen") {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Divider()
            Button("Stand holen (alle Projekte)") { Task { await store.syncProjects() } }
                .disabled(store.config == nil || store.busyMessage != nil)
            Button("Stand sichern (alle Projekte)") { Task { await store.parkProjects() } }
                .disabled(store.config == nil || store.busyMessage != nil)
            Divider()
            if let upd = store.availableUpdate {
                Link("Update verfügbar: \(upd.version)", destination: upd.pageURL)
                Divider()
            }
            SettingsLink { Text("Einstellungen …") }
            Button("Beenden") { NSApp.terminate(nil) }
        }
    }
}
