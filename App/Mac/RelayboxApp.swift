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
            CommandGroup(after: .newItem) {
                Button("Stand holen") { Task { await store.syncProjects() } }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(store.config == nil || store.busyMessage != nil)
                Button("Stand sichern") { Task { await store.parkProjects() } }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(store.config == nil || store.busyMessage != nil)
            }
            // next to Undo/Redo, which stay for text (⌘Z in a text field is not touched)
            CommandGroup(after: .undoRedo) {
                Button("Löschen widerrufen") { store.undoDiscard() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(store.lastDiscarded.isEmpty)
            }
        }

        Settings {
            SettingsView()
                .environment(store)
        }

        MenuBarExtra("Relaybox", systemImage: "arrow.triangle.2.circlepath.circle.fill") {
            Button("Fenster öffnen / ausblenden") {
                if let win = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "Relaybox" }), win.isVisible {
                    win.orderOut(nil)
                } else {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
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
