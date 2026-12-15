import RelayboxCore
import SwiftUI

/// Minimal iOS companion app: capture ideas & bugs on the go and browse project backlogs.
@main
struct RelayboxMobileApp: App {
    @AppStorage("poolBookmarkPath") private var poolPath = ""
    @State private var projects: [ProjectEntry] = []
    @State private var selectedProject: String?
    @State private var newTitle = ""
    @State private var newDetails = ""
    @State private var isBug = false
    @State private var showingNew = false

    private var pool: TaskPool? {
        poolPath.isEmpty ? nil : TaskPool(poolPath: poolPath, machineName: "iOS")
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                if let pool {
                    List {
                        Section("Projekte") {
                            ForEach(projects) { p in
                                NavigationLink(p.name) {
                                    ProjectIdeasList(pool: pool, project: p.name)
                                }
                            }
                        }
                    }
                    .navigationTitle("Relaybox")
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button { showingNew = true } label: { Image(systemName: "plus") }
                        }
                    }
                    .onAppear { projects = pool.loadProjects() }
                    .sheet(isPresented: $showingNew) {
                        NavigationStack {
                            Form {
                                Picker("Projekt", selection: $selectedProject) {
                                    Text("Eingang").tag(String?.none)
                                    ForEach(projects) { Text($0.name).tag(Optional($0.name)) }
                                }
                                Toggle("Bug", isOn: $isBug)
                                TextField("Idee oder Bug", text: $newTitle)
                                TextField("Beschreibung (optional)", text: $newDetails, axis: .vertical)
                                    .lineLimit(4...8)
                            }
                            .navigationTitle("Neue Idee")
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { showingNew = false } }
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Sichern") {
                                        _ = try? pool.createItem(project: selectedProject, title: newTitle, details: newDetails, isBug: isBug)
                                        newTitle = ""; newDetails = ""; isBug = false; showingNew = false
                                    }
                                    .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView(
                        "Relaybox-Ordner wählen",
                        systemImage: "folder",
                        description: Text("Wähle deinen gemeinsamen Sync-Ordner (z. B. kDrive, Nextcloud oder iCloud Drive).")
                    )
                }
            }
        }
    }
}

private struct ProjectIdeasList: View {
    let pool: TaskPool
    let project: String
    @State private var items: [WorkItem] = []

    var body: some View {
        List(items) { item in
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.tag).font(.caption.monospacedDigit().bold()).foregroundStyle(item.isBug ? .red : .accentColor)
                    Text(item.title).font(.headline)
                }
                if !item.details.isEmpty {
                    Text(item.details).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .navigationTitle(project)
        .onAppear { items = pool.loadItems(project: project).filter { !$0.isDiscarded } }
    }
}
