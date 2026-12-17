import SwiftUI

/// The sheet for a new idea, bug or feature – in a project's board and in the „Eingang“ (`projectName` nil).
/// `onCreate` gets title, description and – with `allowsFeature` – whether the AI should split it afterwards; it
/// returns false when nothing was saved: then the sheet (and the typed text) stays open, the store says why. It
/// saves in the background: the sheet stays usable (and „Anlegen“ off) until it answers.
///
/// Keys: Return creates (the highlighted default button; nothing while the title is empty), Esc cancels. In the
/// description Return adds a line; ⌘Return creates from there.
struct NewItemSheet: View {
    let kindTitle: String
    let projectName: String?
    var allowsFeature = false
    let onCreate: (_ title: String, _ details: String, _ splitWithAI: Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var splitWithAI = true
    /// Set once „Anlegen“ was pressed: a second Return before the sheet is gone (or while saving) must not create
    /// the item twice. Back to false when nothing was saved.
    @State private var created = false
    @FocusState private var titleFocused: Bool

    private var canCreate: Bool {
        !created && !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(kindTitle) · \(projectName ?? "Eingang")").font(.headline)
            // no onSubmit here: Return reaches the default button – with both it would create twice
            TextField("Titel", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
            Text("Beschreibung (optional)").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $details)
                .frame(height: 100)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            if allowsFeature {
                Toggle("Danach von der KI in einzelne Vorhaben aufteilen lassen (öffnet das Terminal)", isOn: $splitWithAI)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Anlegen", action: create)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)
            }
        }
        .padding(20)
        .frame(width: 420)
        // ⌘Return creates from the description too (there Return adds a line). Invisible, but in the hierarchy
        // and enabled – a `.hidden()` button may lose its shortcut.
        .background {
            Button("Anlegen", action: create)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!canCreate)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .onAppear { titleFocused = true }
    }

    private func create() {
        guard canCreate else { return }
        created = true
        let (title, details, split) = (title, details, allowsFeature && splitWithAI)
        Task {
            if await onCreate(title, details, split) {
                dismiss()
            } else {
                created = false
            }
        }
    }
}
