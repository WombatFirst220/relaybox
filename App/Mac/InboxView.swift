import RelayboxCore
import SwiftUI

/// The „Eingang“: ideas without a project (e.g. `rb neu "…"` outside a project folder) – mirrors
/// `rb ideen` (group „Eingang“) and `rb zuordnen <V-Nr> <Projekt>`.
struct InboxView: View {
    @Environment(RelayboxStore.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "tray").foregroundStyle(.secondary)
                Text("Eingang").font(.title3.weight(.bold))
                Text("Ideen ohne Projekt").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.bar)
            Divider()

            if store.inboxItems.isEmpty {
                ContentUnavailableView {
                    Label("Eingang ist leer", systemImage: "tray")
                } description: {
                    Text("Hier landen Ideen, die mit `rb neu` außerhalb eines Projektordners angelegt wurden.")
                }
            } else {
                List(store.inboxItems) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: WorkItem) -> some View {
        HStack(spacing: 10) {
            Text(item.tag)
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(item.isBug ? .red : .accentColor)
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
            .help("Idee löschen")
        }
        .contentShape(Rectangle())
        .onTapGesture { store.inspectedItemID = item.id }
    }
}
