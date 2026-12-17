import Foundation
import RelayboxCore

/// The pages of the web page behind the session (RF-62): overview, new item, item, log, dienst – one column, big
/// buttons, light and dark, no script. Every text from the pool, the repository, a log or a request is masked
/// (`HTML.escape`); project and item in the address are checked against `PoolPath.isSafeComponent` and the allowed
/// projects (otherwise 404). Exactly one setting can be changed here: the daily limit (`POST /dienst/laeufe`). Taking
/// a result over isn't possible on the page.
extension DienstWeb {
    /// The actions on an item (`POST /vorhaben/<Projekt>/<ID>/<Aktion>`).
    enum ItemAction: String {
        case freigeben, zuruecknehmen, abbrechen
    }

    func route(_ request: HTTPRequest, session: Session, now: Date) -> HTTPResponse {
        guard let parts = Self.pathSegments(request.path) else { return notFound(session) }
        let get = request.method == "GET"
        switch parts.count {
        case 0:
            return get ? overview(session, now: now) : Self.methodNotAllowed
        case 1 where parts[0] == "abmelden":
            guard !get else { return Self.methodNotAllowed }
            endSession(session)
            return HTTPResponse(status: 303, headers: [("Location", "/anmelden"), ("Set-Cookie", expiredCookie)])
        case 1 where parts[0] == "neu":
            return get ? newItemPage(session, values: NewItemValues(), error: nil) : createItem(request, session: session, now: now)
        case 1 where parts[0] == "dienst":
            return get ? dienstPage(session, now: now) : Self.methodNotAllowed
        case 2 where parts == ["dienst", "laeufe"]:
            return get ? Self.methodNotAllowed : setRunsPerDay(request, session: session)
        case 3 where parts[0] == "vorhaben":
            guard let item = site.item(project: parts[1], id: parts[2]) else { return notFound(session) }
            return get ? itemPage(item, project: parts[1], session: session) : Self.methodNotAllowed
        case 4 where parts[0] == "vorhaben":
            guard let action = ItemAction(rawValue: parts[3]), let item = site.item(project: parts[1], id: parts[2]) else {
                return notFound(session)
            }
            if get {
                return action == .abbrechen ? confirmStop(item, project: parts[1], session: session) : Self.methodNotAllowed
            }
            return change(item, project: parts[1], action: action, session: session, now: now)
        case 3 where parts[0] == "protokoll":
            guard let run = site.run(project: parts[1], run: parts[2]) else { return notFound(session) }
            return get ? logPage(run, query: request.query, session: session) : Self.methodNotAllowed
        default:
            return notFound(session)
        }
    }

    // MARK: Frame

    /// A page behind the session: the line kept from the last form at the top, the navigation and „Abmelden“.
    func framed(_ session: Session, title: String, body: String, refresh: Int? = nil) -> String {
        let flash = takeFlash(for: session).map {
            "<p class=\"\($0.isError ? "fehler" : "ok")\" role=\"status\">\(HTML.escape($0.text))</p>\n"
        } ?? ""
        return page(title: title, body: """
            <nav><a href="/">Übersicht</a> · <a href="/neu">Neues Vorhaben</a> · <a href="/dienst">Dienst</a></nav>
            \(flash)\(body)
            \(logoutForm(session))
            """, refresh: refresh)
    }

    func notFound(_ session: Session) -> HTTPResponse {
        .html(404, framed(session, title: "Nicht gefunden", body: "<h1>Nicht gefunden</h1><p><a href=\"/\">Zur Übersicht</a></p>"))
    }

    func csrfField(_ session: Session) -> String {
        "<input type=\"hidden\" name=\"csrf\" value=\"\(HTML.escape(session.csrf))\">"
    }

    /// A line about the pool when it can't be used right now.
    func poolLine() -> String {
        guard site.poolProblem() != nil else { return "" }
        return "<p class=\"fehler\">Der Pool-Ordner ist gerade nicht erreichbar.</p>\n"
    }

    // MARK: Overview

    func overview(_ session: Session, now: Date) -> HTTPResponse {
        let name = HTML.escape(site.name)
        var body = "<h1>Relaybox-Dienst „\(name)“</h1>\n" + poolLine()
        let running = site.running()
        let waiting = site.waiting()
        if !running.isEmpty {
            body += "<h2>Läuft gerade</h2>\n<ul>\n"
            for run in running {
                let tag = run.item?.tag ?? run.itemID
                let title = run.item?.title ?? ""
                var line = "<a href=\"\(Self.href(["vorhaben", run.project, run.itemID]))\">"
                    + HTML.escape([run.project, tag, title].filter { !$0.isEmpty }.joined(separator: " · ")) + "</a>"
                line += " – " + HTML.escape(DienstSite.phaseText(run.record, now: now))
                if let lauf = run.record.run, site.run(project: run.project, run: lauf) != nil {
                    line += " · <a href=\"\(Self.href(["protokoll", run.project, lauf]))\">Protokoll</a>"
                }
                body += "<li>\(line)</li>\n"
            }
            body += "</ul>\n"
        }
        if !waiting.isEmpty {
            body += "<h2>Wartet aufs Bauen</h2>\n<ul>\n"
            for candidate in waiting {
                var line = "<a href=\"\(Self.href(["vorhaben", candidate.project, candidate.item.id]))\">"
                    + HTML.escape("\(candidate.project) · \(candidate.item.tag) · \(candidate.item.title)") + "</a>"
                if DienstState.of(candidate.item).pausedNote != nil { line += " – heute nicht mehr (Tagesgrenze)" }
                body += "<li>\(line)</li>\n"
            }
            body += "</ul>\n"
        }
        if running.isEmpty && waiting.isEmpty { body += "<p>Gerade ist nichts zu tun.</p>\n" }
        let finished = site.finished()
        if !finished.isEmpty {
            body += "<h2>Zuletzt fertig</h2>\n<ul>\n"
            for run in finished {
                let entry = run.entry
                let title = site.pool.loadItem(id: entry.vorhaben, project: entry.projekt)?.title ?? ""
                var line = "<a href=\"\(Self.href(["vorhaben", entry.projekt, entry.vorhaben]))\">"
                    + HTML.escape([entry.projekt, entry.kennung, title].filter { !$0.isEmpty }.joined(separator: " · ")) + "</a>"
                line += " – " + HTML.escape(DienstSite.resultText(entry))
                line += " · <a href=\"\(Self.href(["protokoll", entry.projekt, entry.lauf]))\">Protokoll</a>"
                body += "<li>\(line)</li>\n"
            }
            body += "</ul>\n"
        }
        body += "<p><a class=\"knopf\" href=\"/neu\">Neues Vorhaben</a></p>\n"
        return .html(framed(session, title: "Relaybox-Dienst", body: body, refresh: 20))
    }

    // MARK: New item

    struct NewItemValues {
        var project = ""
        var title = ""
        var details = ""
        var isBug = false
        var release = false
    }

    /// The sentence when no project allows building on this dienst.
    var noProjectSentence: String {
        "Noch kein Projekt erlaubt das Bauen auf „\(site.name)“. Das stellst du in Relaybox am Rechner ein."
    }

    func newItemPage(_ session: Session, values: NewItemValues, error: String?) -> HTTPResponse {
        let projects = site.allowedProjects()
        var body = "<h1>Neues Vorhaben</h1>\n" + poolLine()
        if let error { body += "<p class=\"fehler\" role=\"alert\">\(HTML.escape(error))</p>\n" }
        guard !projects.isEmpty else {
            body += "<p>\(HTML.escape(noProjectSentence))</p>\n"
            return .html(framed(session, title: "Neues Vorhaben", body: body))
        }
        let options = projects.map { project in
            "<option value=\"\(HTML.escape(project))\"\(project == values.project ? " selected" : "")>\(HTML.escape(project))</option>"
        }.joined(separator: "\n")
        body += """
            <form method="post" action="/neu">
            \(csrfField(session))
            <label for="projekt">Projekt</label>
            <select id="projekt" name="projekt">
            \(options)
            </select>
            <label for="titel">Titel</label>
            <input id="titel" name="titel" type="text" maxlength="200" value="\(HTML.escape(values.title))">
            <label for="beschreibung">Beschreibung</label>
            <textarea id="beschreibung" name="beschreibung" rows="6">\(HTML.escape(values.details))</textarea>
            <label for="art">Art</label>
            <select id="art" name="art">
            <option value="vorhaben"\(values.isBug ? "" : " selected")>Vorhaben</option>
            <option value="fehler"\(values.isBug ? " selected" : "")>Fehler</option>
            </select>
            <label class="haken" for="freigeben"><input id="freigeben" name="freigeben" type="checkbox" value="ja"\(values.release ? " checked" : "")>Gleich zum Bauen freigeben</label>
            <button type="submit">Anlegen</button>
            </form>

            """
        return .html(framed(session, title: "Neues Vorhaben", body: body))
    }

    func createItem(_ request: HTTPRequest, session: Session, now: Date) -> HTTPResponse {
        let form = request.form
        var values = NewItemValues()
        values.project = form["projekt"] ?? ""
        values.title = TerminalText.line(form["titel"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        values.details = (form["beschreibung"] ?? "").replacingOccurrences(of: "\r\n", with: "\n")
        values.isBug = form["art"] == "fehler"
        values.release = form["freigeben"] != nil
        guard site.allowedProjects().contains(values.project) else {
            return newItemPage(session, values: values, error: "Bitte ein Projekt wählen, in dem „\(site.name)“ bauen darf.")
        }
        guard !values.title.isEmpty else { return newItemPage(session, values: values, error: "Bitte einen Titel eingeben.") }
        let item: WorkItem
        do {
            item = try site.pool.createItem(project: values.project, title: String(values.title.prefix(200)), details: values.details,
                                            stage: .ideas, isBug: values.isBug)
        } catch {
            return newItemPage(session, values: values, error: "Das Vorhaben ließ sich nicht anlegen: \(error.localizedDescription)")
        }
        var sentence = "\(item.tag) angelegt."
        if values.release {
            let note = ItemNote(date: now, machine: site.name, text: DienstMarker.release(dienst: site.name))
            if (try? site.pool.update(id: item.id, project: values.project) { $0.notes.append(note) }) != nil {
                sentence = "\(item.tag) angelegt und zum Bauen freigegeben."
            } else {
                sentence = "\(item.tag) angelegt – die Freigabe ließ sich nicht speichern."
            }
        }
        site.carry(values.project)
        setFlash(Flash(text: sentence, isError: false), for: session)
        return .redirect(Self.href(["vorhaben", values.project, item.id]))
    }

    // MARK: Item

    /// Where the dienst stands with an item, in a sentence for its page; nil when nothing is to be said.
    func stateSentence(_ state: DienstState) -> String? {
        let me = site.name
        func who(_ dienst: String) -> String { dienst == me ? "" : " („\(dienst)“)" }
        var sentence: String?
        switch state.phase {
        case .keine: sentence = nil
        case .freigegeben(let dienst):
            sentence = dienst == me ? "Zum Bauen freigegeben." : "Zum Bauen freigegeben für „\(dienst)“."
            if state.pausedNote != nil { sentence! += " Heute ist die Tagesgrenze erreicht – weiter geht es morgen." }
        case .baut(let dienst): sentence = dienst == me ? "Wird gerade gebaut." : "Wird gerade von „\(dienst)“ gebaut."
        case .fertig(let dienst, _): sentence = "Fertig gebaut\(who(dienst))."
        case .fehler(let dienst, let text): sentence = "Fehler beim Bauen\(who(dienst)): \(text)"
        case .abgebrochen(let dienst): sentence = "Bauen abgebrochen\(who(dienst))."
        }
        if state.stopRequested { sentence = (sentence.map { $0 + " " } ?? "") + "Abbruch ist angefordert." }
        return sentence
    }

    /// True when the item may be released for this dienst now: not discarded, not „Fertig“, and nothing (of any dienst)
    /// released or building.
    static func canRelease(_ item: WorkItem) -> Bool {
        guard !item.isDiscarded, item.stage != .done else { return false }
        switch DienstState.of(item).phase {
        case .keine, .fertig, .fehler, .abgebrochen: return true
        case .freigegeben, .baut: return false
        }
    }

    func itemPage(_ item: WorkItem, project: String, session: Session) -> HTTPResponse {
        let state = DienstState.of(item)
        let base = ["vorhaben", project, item.id]
        var body = "<h1>\(HTML.escape("\(item.tag) · \(item.title)"))</h1>\n"
        var facts = [project, item.isBug ? "Fehler" : "Vorhaben", "Stufe: \(item.stage.label)"]
        if item.isDiscarded { facts.append("verworfen") }
        body += "<p class=\"klein\">\(HTML.escape(facts.joined(separator: " · ")))</p>\n" + poolLine()
        if let sentence = stateSentence(state) { body += "<p><strong>\(HTML.escape(sentence))</strong></p>\n" }

        // buttons for this dienst only
        if Self.canRelease(item) {
            body += actionForm(base + ["freigeben"], label: "Zum Bauen freigeben", session: session)
        }
        if state.phase == .freigegeben(site.name) {
            body += actionForm(base + ["zuruecknehmen"], label: "Freigabe zurücknehmen", session: session)
        }
        if state.phase == .baut(site.name), !state.stopRequested {
            body += "<p><a class=\"knopf\" href=\"\(Self.href(base + ["abbrechen"]))\">Bauen abbrechen</a></p>\n"
        }
        var links: [String] = []
        if case .fertig(_, let address?) = state.phase, let safe = Self.webAddress(address) {
            links.append("<a href=\"\(HTML.escape(safe))\" rel=\"noreferrer\">Vorschlag zum Übernehmen ansehen</a>")
        }
        if let run = site.newestRun(project: project, itemID: item.id) {
            links.append("<a href=\"\(Self.href(["protokoll", project, run.entry.lauf]))\">Protokoll</a>")
        }
        if !links.isEmpty { body += "<p>\(links.joined(separator: " · "))</p>\n" }

        let details = item.details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !details.isEmpty { body += "<h2>Beschreibung</h2>\n<p class=\"text\">\(HTML.escape(details))</p>\n" }
        if !item.criteria.isEmpty {
            body += "<h2>Abnahmekriterien</h2>\n<ul>\n"
            for criterion in item.criteria {
                body += "<li>\(criterion.checked ? "☑" : "☐") \(HTML.escape(criterion.text))</li>\n"
            }
            body += "</ul>\n"
        }
        if !item.notes.isEmpty {
            body += "<h2>Verlauf</h2>\n<ul>\n"
            for note in item.notes.reversed() { body += "<li>\(HTML.escape(note.historyLine))</li>\n" }
            body += "</ul>\n"
        }
        return .html(framed(session, title: "\(item.tag) – Relaybox-Dienst", body: body))
    }

    func actionForm(_ parts: [String], label: String, session: Session) -> String {
        """
        <form method="post" action="\(Self.href(parts))">
        \(csrfField(session))
        <button type="submit">\(HTML.escape(label))</button>
        </form>

        """
    }

    func confirmStop(_ item: WorkItem, project: String, session: Session) -> HTTPResponse {
        let base = ["vorhaben", project, item.id]
        let body = """
            <h1>\(HTML.escape("\(item.tag) · \(item.title)"))</h1>
            <p><strong>Wirklich abbrechen? Der Zwischenstand wird gesichert.</strong></p>
            \(actionForm(base + ["abbrechen"], label: "Bauen abbrechen", session: session))<p><a class="knopf" href="\(Self.href(base))">Weiterbauen lassen</a></p>

            """
        return .html(framed(session, title: "Bauen abbrechen?", body: body))
    }

    /// Why an action doesn't fit the item as it is now.
    private struct NotNow: Error {
        var sentence: String
    }

    func change(_ item: WorkItem, project: String, action: ItemAction, session: Session, now: Date) -> HTTPResponse {
        let me = site.name
        let marker: String
        let done: String
        switch action {
        case .freigeben:
            marker = DienstMarker.release(dienst: me)
            done = "\(item.tag) ist zum Bauen freigegeben."
        case .zuruecknehmen:
            marker = DienstMarker.withdraw(dienst: me)
            done = "Die Freigabe von \(item.tag) ist zurückgenommen."
        case .abbrechen:
            marker = DienstMarker.stop(dienst: me)
            done = "Abbruch von \(item.tag) ist angefordert – „\(me)“ sichert den Zwischenstand."
        }
        let note = ItemNote(date: now, machine: me, text: marker)
        let flash: Flash
        do {
            // checked again on the item as it is read for the change – a page may be old
            let updated = try site.pool.update(id: item.id, project: project) { current in
                let state = DienstState.of(current)
                switch action {
                case .freigeben:
                    guard Self.canRelease(current) else { throw NotNow(sentence: "\(current.tag) lässt sich gerade nicht freigeben.") }
                case .zuruecknehmen:
                    guard state.phase == .freigegeben(me) else { throw NotNow(sentence: "\(current.tag) ist nicht zum Bauen freigegeben.") }
                case .abbrechen:
                    guard state.phase == .baut(me) else { throw NotNow(sentence: "\(current.tag) wird gerade nicht gebaut.") }
                    guard !state.stopRequested else { throw NotNow(sentence: "Der Abbruch von \(current.tag) ist schon angefordert.") }
                }
                current.notes.append(note)
            }
            if updated == nil {
                flash = Flash(text: "Das Vorhaben gibt es nicht mehr.", isError: true)
            } else {
                flash = Flash(text: done, isError: false)
                site.carry(project)
            }
        } catch let notNow as NotNow {
            flash = Flash(text: notNow.sentence, isError: true)
        } catch {
            flash = Flash(text: "Das ließ sich nicht speichern: \(error.localizedDescription)", isError: true)
        }
        setFlash(flash, for: session)
        return .redirect(Self.href(["vorhaben", project, item.id]))
    }

    // MARK: Log

    func logPage(_ run: DienstRunJournal, query: String?, session: Session) -> HTTPResponse {
        let entry = run.entry
        let wanted = query.map { HTTPForm.parse(Data($0.utf8))["teil"] ?? "" } ?? ""
        let step = DienstSite.logSteps.first { $0.step == wanted } ?? DienstSite.logSteps[0]
        let title = site.pool.loadItem(id: entry.vorhaben, project: entry.projekt)?.title ?? ""
        let base = Self.href(["protokoll", entry.projekt, entry.lauf])
        var body = "<h1>\(HTML.escape("Protokoll \(entry.kennung)" + (title.isEmpty ? "" : " · \(title)")))</h1>\n"
        body += "<p class=\"klein\">\(HTML.escape("\(entry.projekt) · Lauf \(entry.lauf)"))</p>\n"
        let switches = DienstSite.logSteps.map { other in
            other.step == step.step
                ? "<strong aria-current=\"page\">\(HTML.escape(other.label))</strong>"
                : "<a href=\"\(base)?teil=\(other.step)\">\(HTML.escape(other.label))</a>"
        }
        body += "<p>\(switches.joined(separator: " / "))</p>\n"
        var secrets = site.secrets
        if let code = currentCode { secrets.append(code) }
        if let log = DienstSite.newestLog(in: run.folder, step: step.step),
           let text = DienstSite.tail(of: log.url, secrets: secrets), !text.isEmpty {
            if log.round > 1 { body += "<p class=\"klein\">Runde \(log.round)</p>\n" }
            body += "<pre>\(HTML.escape(text))</pre>\n"
        } else {
            body += "<p>Noch kein Protokoll.</p>\n"
        }
        body += "<p><a href=\"\(Self.href(["vorhaben", entry.projekt, entry.vorhaben]))\">Zum Vorhaben</a></p>\n"
        return .html(framed(session, title: "Protokoll \(entry.kennung) – Relaybox-Dienst", body: body))
    }

    // MARK: Dienst

    func dienstPage(_ session: Session, now: Date) -> HTTPResponse {
        var body = "<h1>Dienst „\(HTML.escape(site.name))“</h1>\n"
        body += "<h2>Anmeldungen</h2>\n"
        let logins = site.logins()
        if logins.isEmpty {
            body += "<p>Noch keine KI-CLI gefunden – bitte auf dem Server einrichten und anmelden.</p>\n"
        } else {
            body += "<ul>\n"
            for key in logins.keys.sorted() {
                body += "<li>\(HTML.escape("\(DienstSite.loginLabel(key)): \(DienstSite.loginText(logins[key] ?? ""))"))</li>\n"
            }
            body += "</ul>\n"
        }
        body += site.poolProblem() == nil
            ? "<p>Pool-Ordner: erreichbar</p>\n"
            : "<p class=\"fehler\">Der Pool-Ordner ist gerade nicht erreichbar.</p>\n"
        body += "<p>Fassung: \(HTML.escape(RelayboxVersion.current))</p>\n"

        let projects = site.allowedProjects()
        if projects.isEmpty {
            body += "<p>\(HTML.escape(noProjectSentence))</p>\n"
        } else {
            body += "<h2>Hier darf gebaut werden</h2>\n<ul>\n"
            for project in projects {
                let lines = site.driveLines(project: project).map(HTML.escape).joined(separator: "<br>")
                body += "<li><strong>\(HTML.escape(project))</strong><br><span class=\"klein\">\(lines)</span></li>\n"
            }
            body += "</ul>\n"
        }

        let current = site.limit.current()
        body += "<h2>Tagesgrenze</h2>\n"
        body += "<p>\(HTML.escape(DienstSite.runsTodayText(today: site.journal.runsToday(now: now), limit: current.limit)))</p>\n"
        if current.problem != nil {
            body += "<p class=\"fehler\">In dienst.conf steht für LAEUFE_PRO_TAG keine ganze Zahl ab 0 – es gilt \(DienstConfig.defaultRunsPerDay).</p>\n"
        }
        body += """
            <form method="post" action="/dienst/laeufe">
            \(csrfField(session))
            <label for="laeufe">Höchstens so viele Läufe je Tag (0 = keine Grenze)</label>
            <input id="laeufe" name="laeufe" type="number" min="0" max="\(DienstConfig.maxRunsPerDay)" step="1" inputmode="numeric" value="\(current.limit)" required>
            <button type="submit">Speichern</button>
            </form>
            <p class="klein">Standard ist \(DienstConfig.defaultRunsPerDay). Gilt ab dem nächsten Vorhaben.</p>

            """
        if let rejected = lastRejected() {
            body += "<p class=\"klein\">Zuletzt abgewiesene Adresse: \(HTML.escape(rejected))</p>\n"
        }
        return .html(framed(session, title: "Dienst – Relaybox-Dienst", body: body))
    }

    /// The last address turned away (`DATEN/abgewiesen`); nil when there is none.
    func lastRejected() -> String? {
        guard let url = currentSettings.rejectedURL, let data = try? Data(contentsOf: url) else { return nil }
        let text = TerminalText.line(String(decoding: data.prefix(200), as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// `POST /dienst/laeufe`: checked on the server (`DienstConfig.parseRunsPerDay`), only that one line of
    /// `dienst.conf` written; back to `/dienst` with the sentence at the top.
    func setRunsPerDay(_ request: HTTPRequest, session: Session) -> HTTPResponse {
        let flash: Flash
        if let limit = DienstConfig.parseRunsPerDay(request.form["laeufe"] ?? "") {
            do {
                try DienstConfig.setRunsPerDay(limit, in: site.configURL)
                flash = Flash(text: limit == 0
                    ? "Gespeichert: keine Tagesgrenze – der Dienst baut jedes freigegebene Vorhaben."
                    : "Gespeichert: höchstens \(limit) \(limit == 1 ? "Lauf" : "Läufe") je Tag.", isError: false)
            } catch {
                flash = Flash(text: "Die Tagesgrenze ließ sich nicht speichern: \(error.localizedDescription)", isError: true)
            }
        } else {
            flash = Flash(text: "Bitte eine ganze Zahl ab 0 eingeben (0 = keine Grenze).", isError: true)
        }
        setFlash(flash, for: session)
        return .redirect("/dienst")
    }

    // MARK: Addresses

    /// The parts of a path (`/vorhaben/wetter%20station/V1` → `["vorhaben", "wetter station", "V1"]`), each
    /// percent-decoded; nil when one can't be decoded or holds a slash or a control character.
    static func pathSegments(_ path: String) -> [String]? {
        var out: [String] = []
        for raw in path.split(separator: "/", omittingEmptySubsequences: true) {
            guard let decoded = String(raw).removingPercentEncoding, !decoded.contains("/"),
                  !decoded.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
            out.append(decoded)
        }
        return out
    }

    /// Characters a path part keeps as they are; everything else is percent-encoded.
    private static let pathAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    /// `/` and the parts, each percent-encoded – safe inside an attribute as it is.
    static func href(_ parts: [String]) -> String {
        "/" + parts.map { $0.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? "" }.joined(separator: "/")
    }

    /// The address of a proposal when it is a plain `https://` or `http://` address; nil otherwise (no other scheme is
    /// ever turned into a link).
    static func webAddress(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://"),
              !trimmed.unicodeScalars.contains(where: { $0.value <= 32 || $0.value == 127 }) else { return nil }
        return trimmed
    }
}
