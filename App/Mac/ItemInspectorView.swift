import AppKit
import RelayboxCore
import SwiftUI

struct ItemInspectorView: View {
    @Environment(RelayboxStore.self) private var store
    let item: WorkItem
    var close: () -> Void

    @State private var title = ""
    @State private var details = ""
    /// The values `title`/`details` were last loaded from: tells our own edits apart from changes made elsewhere.
    @State private var loadedTitle = ""
    @State private var loadedDetails = ""
    @State private var newCriterion = ""
    @State private var newNote = ""

    private var projectEntry: ProjectEntry? {
        store.projects.first { $0.name == item.project }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    TintedPill(text: item.tag, color: item.isBug ? .red : .accentColor,
                               font: .caption.monospacedDigit().weight(.bold))
                    TextField("Titel", text: $title, axis: .vertical)
                        .font(.headline)
                        .textFieldStyle(.plain)
                        .onSubmit(saveText)
                    Button(action: close) {
                        Image(systemName: "xmark").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Schließen")
                    .help("Schließen")
                }

                HStack {
                    Picker("Stufe", selection: Binding(
                        get: { item.stage },
                        set: { newStage in
                            store.mutateItem(item) { $0.stage = newStage }
                        }
                    )) {
                        Text("Ideen").tag(Stage.ideas)
                        Text("Bauen").tag(Stage.build)
                        Text("Fertig").tag(Stage.done)
                    }
                    .pickerStyle(.segmented).labelsHidden()

                    Spacer()

                    Button(role: .destructive) {
                        // drop pending edits first, or closing would save them and bring the item back
                        title = loadedTitle
                        details = loadedDetails
                        store.discardItems([item])
                        close()
                    } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Vorhaben löschen")
                    .help("Vorhaben löschen")
                }
            }
            .padding(14)
            .background(.bar)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    reviewBanner
                    dienstSection

                    if let proj = projectEntry {
                        let local = store.isLocal(proj)
                        let drives = store.drives(for: proj.name)
                        let drive = store.preferredDrive(for: proj.name)

                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                SplitMenuButton(menuName: "Andere KI wählen", prominent: true) {
                                    store.startAI(project: proj, args: store.startArgs(for: proj.name, item: item.tag), item: item)
                                } label: {
                                    Label("Mit KI bearbeiten", systemImage: "terminal")
                                        .help(local ? (drives.problem(.bauen) ?? "Mit \(drive.label) bearbeiten (\(item.tag))")
                                                    : RelayboxStore.notLocalHelp)
                                } menu: {
                                    ForEach(store.offeredDrives) { k in
                                        Button(RelayboxStore.driveMenuTitle(k, builder: drives)) {
                                            store.startAI(project: proj, args: [k.cliSlug, item.tag], item: item)
                                        }
                                    }
                                    if store.drivesChecked && store.installedDrives.isEmpty {
                                        Divider()
                                        Text(RelayboxStore.noDriveFoundNote)
                                    }
                                }
                                .controlSize(.small)

                                Button {
                                    store.runRB(project: proj, args: ["pruefen", item.tag])
                                } label: { Label("Zweit-KI prüfen", systemImage: "checkmark.shield") }
                                .controlSize(.small)
                                .help(local ? "" : RelayboxStore.notLocalHelp)
                            }
                            HStack(spacing: 8) {
                                Button {
                                    store.runRB(project: proj, args: ["ausarbeiten", item.tag])
                                } label: { Label("Ausarbeiten", systemImage: "list.bullet.indent") }
                                .controlSize(.small)
                                .help(local ? "Von der KI ausarbeiten und in einzelne Vorhaben aufteilen lassen"
                                            : RelayboxStore.notLocalHelp)
                                Button {
                                    store.runRB(project: proj, args: ["design", item.tag])
                                } label: { Label("Design", systemImage: "paintbrush") }
                                .controlSize(.small)
                                .help(local ? "Entwurf mit \(drives.config.effectiveDesign.label)"
                                            : RelayboxStore.notLocalHelp)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
                        // the AI works in the project's folder: not before it is on this Mac
                        .disabled(!local)
                    }

                    // Description
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("BESCHREIBUNG").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            if title != loadedTitle || details != loadedDetails {
                                Button("Sichern", action: saveText).controlSize(.small)
                            }
                        }
                        TextEditor(text: $details)
                            .font(.body)
                            .frame(minHeight: 90)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                    }

                    // Criteria
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ABNAHMEKRITERIEN").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(item.criteria) { c in
                            HStack(spacing: 6) {
                                Button {
                                    store.mutateItem(item) { u in
                                        if let idx = u.criteria.firstIndex(where: { $0.id == c.id }) { u.criteria[idx].checked.toggle() }
                                    }
                                } label: {
                                    Image(systemName: c.checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(c.checked ? .green : .secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(c.text)
                                .accessibilityValue(c.checked ? "erfüllt" : "offen")
                                .help(c.checked ? "Als offen markieren" : "Als erfüllt abhaken")
                                Text(c.text).font(.callout)
                                    .strikethrough(c.checked)
                                    // the button before it already says it
                                    .accessibilityHidden(true)
                                Spacer()
                                Button {
                                    store.mutateItem(item) { $0.criteria.removeAll { $0.id == c.id } }
                                } label: { Image(systemName: "xmark").font(.caption2).foregroundStyle(.secondary) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Kriterium entfernen")
                                .help("Kriterium entfernen")
                            }
                        }
                        HStack(spacing: 6) {
                            TextField("Kriterium hinzufügen …", text: $newCriterion)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(addCriterion)
                            Button(action: addCriterion) { Image(systemName: "plus") }
                                .disabled(newCriterion.trimmingCharacters(in: .whitespaces).isEmpty)
                                .accessibilityLabel("Kriterium hinzufügen")
                                .help("Kriterium hinzufügen")
                        }
                    }

                    // Attachments (Clipboard Screenshot)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("ANHÄNGE").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                store.attachClipboardScreenshot(to: item)
                            } label: {
                                Label("Screenshot aus Zwischenablage", systemImage: "camera.viewfinder")
                            }
                            .controlSize(.small)
                        }
                        if item.attachments.isEmpty {
                            Text("Noch keine Anhänge.").font(.caption).foregroundStyle(.tertiary)
                        } else {
                            ForEach(item.attachments, id: \.self) { file in
                                HStack {
                                    Image(systemName: Self.isImage(file) ? "photo" : "doc")
                                        .foregroundStyle(.secondary)
                                    Text(file).font(.caption).lineLimit(1)
                                    Spacer()
                                    if let url = store.pool?.attachmentURL(filename: file, of: item) {
                                        AttachmentButton(url: url)
                                    }
                                }
                            }
                        }
                    }

                    // Notes
                    VStack(alignment: .leading, spacing: 8) {
                        Text("VERLAUF & NOTIZEN").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            TextField("Notiz …", text: $newNote).textFieldStyle(.roundedBorder).onSubmit(addNote)
                            Button(action: addNote) { Image(systemName: "plus") }
                                .disabled(newNote.trimmingCharacters(in: .whitespaces).isEmpty)
                                .accessibilityLabel("Notiz hinzufügen")
                                .help("Notiz hinzufügen")
                        }
                        ForEach(item.notes.reversed()) { n in
                            noteRow(n)
                        }
                    }
                }
                .padding(14)
            }
        }
        .onAppear(perform: load)
        // renamed or re-described elsewhere (rb, another machine): take it over unless the field is being edited
        .onChange(of: item.title) { _, new in
            if title == loadedTitle { title = new }
            loadedTitle = new
        }
        .onChange(of: item.details) { _, new in
            if details == loadedDetails { details = new }
            loadedDetails = new
        }
        .onDisappear(perform: saveText)
    }

    @ViewBuilder private var reviewBanner: some View {
        if let working = store.workingLine(item) {
            // someone else last started building on it (shared backlog)
            banner(working, systemImage: "person.fill", color: .purple, weight: .medium)
        }
        switch item.reviewBadge {
        case .passed(let rev, let sum, let model):
            banner("Geprüft von \(ReviewBadge.reviewerWords(rev, model: model))\(sum.isEmpty ? "" : ": \(sum)")", systemImage: "checkmark.seal.fill", color: .green)
        case .rejected(let rev, let sum, let model):
            banner("Zurückgegeben von \(ReviewBadge.reviewerWords(rev, model: model))\(sum.isEmpty ? "" : ": \(sum)")", systemImage: "xmark.octagon.fill", color: .red)
        case .unreviewed:
            banner("Fertig gebaut – wartet auf Zweit-KI-Prüfung", systemImage: "questionmark.circle.fill", color: .orange,
                   weight: .medium)
        case .none:
            EmptyView()
        }
    }

    /// What the Relaybox-Dienst does with the item, and – while the project allows a dienst – „Zum Bauen freigeben“,
    /// „Freigabe zurücknehmen“ or „Bauen abbrechen“ (asks first). The state comes from the notes at the item alone (also
    /// for a dienst without a pool, RF-66); the buttons only while the project allows a dienst.
    @ViewBuilder private var dienstSection: some View {
        let marked = store.dienstItem(item)
        let state = DienstState.of(marked)
        let allowed = item.project.map { store.allowedDienste(in: $0) } ?? []
        if let summary = state.summary {
            switch state.phase {
            case .freigegeben: banner(summary, systemImage: "paperplane", color: .teal, weight: .medium)
            case .baut: banner(summary, systemImage: "hammer.fill", color: .yellow, weight: .medium)
            case .fertig: banner(summary, systemImage: "checkmark.circle.fill", color: .green, weight: .medium)
            case .fehler: banner(summary, systemImage: "exclamationmark.triangle.fill", color: .red, weight: .medium)
            case .abgebrochen, .keine: banner(summary, systemImage: "stop.circle", color: .secondary, weight: .medium)
            }
        }
        if !allowed.isEmpty, item.stage != .done {
            let releasable = allowed.filter { DienstActions.problem(.release(dienst: $0), item: marked) == nil }
            let canWithdraw = DienstActions.problem(.withdraw, item: marked) == nil
            let canStop = DienstActions.problem(.stop, item: marked) == nil
            if !releasable.isEmpty || canWithdraw || canStop {
                HStack(spacing: 8) {
                    if releasable.count == 1, let dienst = releasable.first {
                        Button { store.applyDienstAction(.release(dienst: dienst), to: item) } label: {
                            Label("Zum Bauen freigeben", systemImage: "paperplane")
                        }
                        .help("„\(dienst)“ baut \(item.tag) selbstständig auf seinem Server")
                    } else if !releasable.isEmpty {
                        Menu {
                            ForEach(releasable, id: \.self) { dienst in
                                Button("Für „\(dienst)“") { store.applyDienstAction(.release(dienst: dienst), to: item) }
                            }
                        } label: { Label("Zum Bauen freigeben", systemImage: "paperplane") }
                        .fixedSize()
                        .help("Einer der erlaubten Relaybox-Dienste baut \(item.tag) selbstständig auf seinem Server")
                    }
                    if canWithdraw {
                        Button { store.applyDienstAction(.withdraw, to: item) } label: {
                            Label("Freigabe zurücknehmen", systemImage: "arrow.uturn.backward")
                        }
                        .help("\(item.tag) wird nicht vom Relaybox-Dienst gebaut")
                    }
                    if canStop, case .baut(let dienst) = state.phase {
                        Button { store.dienstQuestion = .stop(item: item, dienst: dienst) } label: {
                            Label("Bauen abbrechen", systemImage: "stop.circle")
                        }
                        .help("„\(dienst)“ beendet die KI-Sitzung und sichert den Zwischenstand – fragt vorher nach")
                    }
                }
                .controlSize(.small)
            }
        }
    }

    /// The review state above the details: the text in the text colour (readable in both modes), the meaning's colour
    /// in the symbol and the background.
    private func banner(_ text: String, systemImage: String, color: Color, weight: Font.Weight = .semibold) -> some View {
        Label {
            Text(text).foregroundStyle(.primary)
        } icon: {
            // decoration: the text says it (VoiceOver would read the symbol's English name)
            Image(systemName: systemImage).foregroundStyle(color).accessibilityHidden(true)
        }
        .font(.caption.weight(weight))
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.15)))
    }

    /// Images get the photo symbol; PDFs and everything else the document symbol.
    private static func isImage(_ file: String) -> Bool {
        TaskPool.isViewableAttachment(filename: file) && (file as NSString).pathExtension.lowercased() != "pdf"
    }


    private func load() {
        title = item.title
        details = item.details
        loadedTitle = item.title
        loadedDetails = item.details
    }

    /// Writes only the fields edited here onto the item as it is on disk now.
    private func saveText() {
        let newTitle = title != loadedTitle ? title : nil
        let newDetails = details != loadedDetails ? details : nil
        guard newTitle != nil || newDetails != nil else { return }
        // deleted (here or elsewhere) or gone meanwhile: never written back (looked at in the background)
        store.saveItemText(item, title: newTitle, details: newDetails)
        loadedTitle = title
        loadedDetails = details
    }

    private func addCriterion() {
        let t = newCriterion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        store.mutateItem(item) { $0.criteria.append(Criterion(text: t)) }
        newCriterion = ""
    }

    /// One entry of „Verlauf & Notizen“: the markers `rb` writes in everyday words with a symbol, free notes as
    /// written; below date, time and the machine it came from.
    private func noteRow(_ n: ItemNote) -> some View {
        let symbol: (name: String, color: Color)? = switch n.kind {
        case .plain: nil
        case .sessionStarted: ("terminal", .secondary)
        case .unreviewed: ("questionmark.circle", .orange)
        case .reviewPassed: ("checkmark.seal.fill", .green)
        case .reviewRejected: ("xmark.octagon.fill", .red)
        case .dienst: ("server.rack", .secondary)
        case .documented: ("doc.text", .secondary)
        case .documentationFailed: ("doc.text", .orange)
        }
        let when = DisplayDate.dayAndTime(n.date)
        return VStack(alignment: .leading, spacing: 2) {
            if let symbol {
                Label {
                    Text(n.displayText)
                } icon: {
                    Image(systemName: symbol.name).foregroundStyle(symbol.color)
                }
                .font(.caption)
            } else {
                Text(n.displayText).font(.caption)
            }
            Text(n.byline.isEmpty ? when : "\(when) · \(n.byline)")
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    private func addNote() {
        let t = newNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let note = ItemNote(machine: store.config?.machineName ?? "Mac", text: t)
        store.mutateItem(item) { $0.notes.append(note) }
        newNote = ""
    }
}

/// „Öffnen“ only for images and PDFs; any other file (it could be a program from the shared pool) is just shown in the
/// Finder. Disabled while the file hasn't arrived on this Mac yet and while the sync service keeps it only online (it is
/// never opened then – „Der Anhang liegt nur online.“). Looked at in the background through `PoolFile.presence`, the
/// way the pool is looked at everywhere – never while drawing on the main thread.
private struct AttachmentButton: View {
    let url: URL
    /// nil: not known yet.
    @State private var presence: FilePresence?
    /// Why the file couldn't be looked at (the pool didn't answer, no rights) – never „not arrived“.
    @State private var problem: String?
    @State private var viewable = false

    private var present: Bool { presence == .local }

    var body: some View {
        Button(viewable ? "Öffnen" : "Im Finder zeigen") {
            if viewable {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        .controlSize(.mini)
        .disabled(!present)
        .help(help)
        .task(id: url) {
            let url = url
            let answer = await Task.detached { () -> (FilePresence?, String?, Bool) in
                do {
                    let presence = try PoolFile.presence(of: url)
                    return (presence, nil, presence == .local && RelayboxStore.attachmentIsViewable(url))
                } catch {
                    return (nil, PoolPresenceNotice.attachmentProblem(error, file: url.lastPathComponent), false)
                }
            }.value
            presence = answer.0
            problem = answer.1
            viewable = answer.2
        }
    }

    private var help: String {
        if let problem { return problem }
        switch presence {
        case .onlineOnly?, .loading?: return PoolPresenceNotice.attachmentNotLocal
        case .missing?: return PoolPresenceNotice.attachmentMissing
        case .local?, nil: return ""
        }
    }
}
