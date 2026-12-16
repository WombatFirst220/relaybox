import SwiftUI

/// The sheet for a new idea, bug or feature – in a project's board and in the „Eingang“ (`projectName` nil).
/// `onCreate` gets title, description and – with `allowsFeature` – whether the AI should split it afterwards; it
/// returns false when nothing was saved: then the sheet (and the typed text) stays open, the store says why.
struct NewItemSheet: View {
    let kindTitle: String
    let projectName: String?
    var allowsFeature = false
    let onCreate: (_ title: String, _ details: String, _ splitWithAI: Bool) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var details = ""
    @State private var splitWithAI = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(kindTitle) · \(projectName ?? "Eingang")").font(.headline)
            TextField("Titel", text: $title).textFieldStyle(.roundedBorder)
            Text("Beschreibung (optional)").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $details)
                .frame(height: 100)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
            if allowsFeature {
                Toggle("Direkt danach durch KI in Einzelvorhaben splitten", isOn: $splitWithAI)
            }
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                Button("Anlegen") {
                    if onCreate(title, details, allowsFeature && splitWithAI) { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
