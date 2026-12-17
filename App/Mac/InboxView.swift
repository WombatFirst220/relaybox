import RelayboxCore
import SwiftUI

/// The „Eingang“: ideas without a project (here with „Neue Idee“, or `rb neu "…"` outside a project folder) – mirrors
/// `rb ideen` (group „Eingang“) and `rb zuordnen <V-Nr> <Projekt>`.
struct InboxView: View {
    @Environment(RelayboxStore.self) private var store
    @State private var creating = false

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tray").foregroundStyle(.secondary)
                Text("Eingang").font(.title3.weight(.bold))
                Text("Ideen ohne Projekt").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { creating = true } label: { Label("Neue Idee", systemImage: "plus") }
                    .help("Eine Idee festhalten, die noch zu keinem Projekt gehört")
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
            Divider()

            if store.inboxItems.isEmpty {
                ContentUnavailableView {
                    Label("Eingang ist leer", systemImage: "tray")
                } description: {
                    Text("Halte hier Ideen fest, die noch zu keinem Projekt gehören. Später ordnest du sie einem Projekt zu.")
                } actions: {
                    Button("Neue Idee") { creating = true }
                        .buttonStyle(.borderedProminent)
                }
                // fill the rest, or the header slides down to the middle of the window
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // the standard selection: click or arrow up/down picks the idea the details show
                List(store.inboxItems, selection: $store.inspectedItemID) { item in
                    row(item)
                }
            }
        }
        // „Neue Idee“ ⌘N from the menu („Neuer Bug“ is off here: the „Eingang“ only takes ideas)
        .onChange(of: store.createRequest) { _, request in
            guard let request else { return }
            store.createRequest = nil
            if request.kind == .idea { creating = true }
        }
        .sheet(isPresented: $creating) {
            NewItemSheet(kindTitle: "Neue Idee", projectName: nil) { title, details, _ in
                await store.createItem(project: nil, title: title, details: details, isBug: false) != nil
            }
        }
        #if DEBUG
        .onAppear {
            // a Debug start value (`DebugStart`) opens the sheet once, without a click
            if store.debugOpenNewIdea {
                store.debugOpenNewIdea = false
                creating = true
            }
        }
        #endif
    }

    private func row(_ item: WorkItem) -> some View {
        HStack(spacing: 10) {
            ItemTagText(item: item)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium)
                if !item.details.isEmpty {
                    Text(item.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Menu {
                ForEach(store.projects) { p in
                    Button(p.name) { store.assignInboxItem(item, to: p.name) }
                }
            } label: {
                Label("Projekt zuordnen", systemImage: "folder")
            }
            .disabled(store.projects.isEmpty)
            .fixedSize()
            Button(role: .destructive) {
                store.discardItems([item])
            } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .accessibilityLabel("Idee löschen")
            .help("Idee löschen")
        }
    }
}
