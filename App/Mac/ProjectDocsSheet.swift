import RelayboxCore
import SwiftUI

/// „Doku …“ (context menu of a project): the folder of the project's documentation – for everyone working on it
/// (`doku.json`, like `rb doku ordner`) – and what `rb pruefen` does after a passed review – for this person only
/// (`organize.json › dokuWann`, like `rb doku wann`). The app itself never starts a documentation run, also not with
/// „Immer schreiben“: that only takes effect in `rb pruefen`.
struct ProjectDocsSheet: View {
    @Environment(RelayboxStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let project: String

    /// The folder in the field.
    @State private var folder = ""
    /// The folder as stored (nil: not read yet).
    @State private var storedFolder: String?
    /// `doku.json` can be read (otherwise nothing is saved over it).
    @State private var readable = false
    /// Why the stored setting can't be used or read (orange, under the field).
    @State private var loadProblem: String?
    /// The outcome of the last save of the folder (green or red, under the field).
    @State private var folderResult: ActionResult?
    /// Why „Nach bestandener Prüfung“ wasn't saved.
    @State private var whenError: String?
    @FocusState private var folderFocused: Bool

    var body: some View {
        let shared = store.isSharedBacklog(project)
        VStack(alignment: .leading, spacing: 12) {
            Text(DocAppText.sheetTitle(project: project)).font(.title3.bold())
            Form {
                Section {
                    TextField("Ordner", text: $folder, prompt: Text(DocPaths.defaultFolder))
                        .focused($folderFocused)
                        .onSubmit { Task { await saveFolder() } }
                        .onChange(of: folderFocused) { _, now in if !now { Task { await saveFolder() } } }
                        .onChange(of: folder) { _, new in if new != storedFolder { folderResult = nil } }
                        .disabled(storedFolder == nil || !readable)
                        .accessibilityLabel("Doku-Ordner von \(project)")
                        .help("Ordner im Projekt, darunter legt Relaybox „vorhaben/“ und „features/“ an")
                    if let problem = DocPaths.folderProblem(folder), !folder.trimmingCharacters(in: .whitespaces).isEmpty {
                        note(problem, color: .red)
                    } else if let folderResult {
                        note(folderResult.text, color: folderResult.ok ? .green : .red)
                    } else if let loadProblem {
                        note(loadProblem, color: .orange)
                    }
                    if shared { note(DocAppText.folderForEveryone, color: .secondary) }
                }
                Section {
                    Picker("Nach bestandener Prüfung", selection: Binding(
                        get: { store.organization.docWhen[project] ?? .fragen },
                        set: { when in Task { whenError = await store.setDocWhen(when, project: project) } }
                    )) {
                        ForEach(DocSettings.When.allCases, id: \.self) { when in
                            Text(DocAppText.whenChoice(when)).tag(when)
                        }
                    }
                    .accessibilityLabel("Doku nach bestandener Prüfung in \(project)")
                    note(DocAppText.whenOnlyForYou, color: .secondary)
                    if let whenError { note(whenError, color: .red) }
                }
            }
            .formStyle(.grouped)
            Text(DocAppText.sheetNote)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Fertig") {
                    Task {
                        // a valid folder still in the field is saved first; a wrong one keeps the sheet open
                        if await saveFolder() { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task {
            let setting = await store.docFolderSetting(project: project)
            // an unusable stored folder leaves the field empty: only what is typed there replaces it, never the
            // placeholder by itself (with a shared backlog the folder holds for everyone)
            folder = setting.problem == DocAppText.storedFolderInvalid ? "" : setting.folder
            storedFolder = setting.folder
            readable = setting.readable
            loadProblem = setting.problem
        }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Saves the folder when it changed and is valid. False: it can't be saved (the sentence is shown). Over an
    /// unusable stored folder only a folder typed into the field is saved – an empty field saves nothing then.
    @discardableResult
    private func saveFolder() async -> Bool {
        guard let stored = storedFolder, readable else { return true }
        let replacesInvalid = loadProblem == DocAppText.storedFolderInvalid
        var text = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            if replacesInvalid { return true }
            // an emptied field means what its placeholder says
            text = DocPaths.defaultFolder
        }
        if DocPaths.folderProblem(text) != nil { return false }
        let wanted = DocPaths.normalizedFolder(text)
        guard wanted != stored || replacesInvalid else { return true }
        guard let result = await store.saveDocFolder(text, project: project) else { return true }
        if result.ok {
            storedFolder = wanted
            if folder != wanted { folder = wanted }
            loadProblem = nil
        }
        folderResult = result
        return result.ok
    }
}
