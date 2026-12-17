import RelayboxCore
import SwiftUI

/// „Bild erzeugen · <Projekt>“ from the menu „Aktionen“ – the app's way to `rb bild "<Beschreibung>"`.
/// `designDrive`: the AI that makes images (`effectiveDesign` from the core – GPT, Gemini or Claude Design, never plain
/// Claude Code); `onCreate` gets the trimmed description and starts `rb` in the Terminal.
///
/// Keys: Return creates (the highlighted default button), Esc cancels. „Erzeugen“ stays greyed out while the text is
/// empty. A text starting with „-“ is fine: the caller passes it after `--`, so `rb` never reads it as an option.
struct AssetSheet: View {
    let projectName: String
    let designDrive: DesignDrive
    let onCreate: (_ description: String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    static func canCreate(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Bild erzeugen · \(projectName)").font(.headline)
            TextField("Was soll das Bild zeigen?", text: $text, axis: .vertical)
                .lineLimit(3...6)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .accessibilityLabel("Was soll das Bild zeigen?")
            VStack(alignment: .leading, spacing: 4) {
                Text("Bilder erzeugt \(designDrive.label). Öffnet das Terminal.")
                if designDrive == .claudeDesign {
                    Text("Claude Design legt keine Bilddatei im Projekt ab – der Entwurf erscheint bei claude.ai und lässt sich dort als PNG exportieren.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Erzeugen", action: create)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!Self.canCreate(text))
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private func create() {
        guard Self.canCreate(text) else { return }
        onCreate(text.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}
