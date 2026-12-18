import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// The pages of the web page (RF-62): overview, new item, item with release/take back/stop, log, dienst with the daily
/// limit – routes without a socket on a scratch pool; no AI runs.
final class DienstWebPagesTests: XCTestCase {
    private var scratch: DienstScratch!
    private var codeURL: URL!
    private let code = "abcdefghjk0123456789"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let site = "https://bauserver.example.ts.net"
    private var carried: LineBox!
    private let configText = """
        # Kommentar bleibt
        NAME="bauserver"
        LAEUFE_PRO_TAG="10"   # Grenze
        PROJEKTE="wetterstation,garten"

        """

    override func setUpWithError() throws {
        scratch = try DienstScratch()
        codeURL = DienstConfig.accessCodeURL(next: scratch.configURL)
        try PrivateFiles.create(codeURL, with: Data((code + "\n").utf8))
        try scratch.writeConfig(configText)
        carried = LineBox()
        let person = scratch.taskPool()
        try person.addProject(ProjectEntry(name: "wetterstation"))
        try person.addProject(ProjectEntry(name: "garten"))
        try person.addProject(ProjectEntry(name: "fremd"))
        try person.updateDienstPermission(project: "wetterstation") { $0.allow("bauserver", by: "buero-mac") }
        // allows the dienst, but isn't in PROJEKTE
        try person.updateDienstPermission(project: "fremd") { $0.allow("bauserver", by: "buero-mac") }
    }

    override func tearDownWithError() throws {
        scratch = nil
    }

    private func web(name: String = "bauserver", logins: [String: String] = [:], poolProblem: String? = nil,
                     secrets: [String] = []) throws -> DienstWeb {
        let settings = DienstWeb.Settings(name: name, address: site, listenHost: "127.0.0.1", listenPort: 8787,
                                          networks: IPNetwork.parseList(DienstConfig.defaultNetworks).networks, codeURL: codeURL,
                                          rejectedURL: scratch.data.appendingPathComponent(DienstCheck.rejectedFileName))
        let box = carried!
        let site = try scratch.site(name: name, projects: ["wetterstation", "garten"], logins: logins, poolProblem: poolProblem,
                                    secrets: secrets, carry: { box.add($0) })
        return DienstWeb(settings: settings, site: site)
    }

    private func request(_ method: String, _ target: String, cookie: String? = nil, origin: String? = nil,
                         form: [(String, String)]? = nil) -> HTTPRequest {
        var headers: [(name: String, value: String)] = [("Host", "bauserver.example.ts.net")]
        if let origin { headers.append(("Origin", origin)) }
        if let cookie { headers.append(("Cookie", cookie)) }
        var body = Data()
        if let form {
            let allowed = CharacterSet.alphanumerics
            body = Data(form.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
                .joined(separator: "&").utf8)
            headers.append(("Content-Type", "application/x-www-form-urlencoded"))
            headers.append(("Content-Length", String(body.count)))
        }
        return HTTPRequest(method: method, target: target, headers: headers, body: body)
    }

    /// A signed-in session: the cookie and its `csrf`.
    private func signIn(_ web: DienstWeb) throws -> (cookie: String, csrf: String) {
        let answer = web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", code)]), from: "127.0.0.1", now: start)
        let cookie = String(try XCTUnwrap(answer.header("Set-Cookie")).prefix { $0 != ";" })
        let page = get(web, "/", cookie: cookie).text
        let marker = "name=\"csrf\" value=\""
        let range = try XCTUnwrap(page.range(of: marker))
        return (cookie, String(page[range.upperBound...].prefix { $0 != "\"" }))
    }

    private func get(_ web: DienstWeb, _ target: String, cookie: String, now: Date? = nil) -> HTTPResponse {
        web.handle(request("GET", target, cookie: cookie), from: "127.0.0.1", now: now ?? start)
    }

    private func post(_ web: DienstWeb, _ target: String, _ session: (cookie: String, csrf: String), csrf: String? = nil,
                      form: [(String, String)] = []) -> HTTPResponse {
        web.handle(request("POST", target, cookie: session.cookie, origin: site, form: [("csrf", csrf ?? session.csrf)] + form),
                   from: "127.0.0.1", now: start)
    }

    private var pool: TaskPool { scratch.taskPool() }

    @discardableResult
    private func item(_ title: String, project: String = "wetterstation", details: String = "", criteria: [Criterion] = [],
                      notes: [String] = [], isBug: Bool = false) throws -> WorkItem {
        let item = try pool.createItem(project: project, title: title, details: details, stage: .ideas, isBug: isBug, criteria: criteria)
        guard !notes.isEmpty else { return item }
        return try XCTUnwrap(try pool.update(id: item.id, project: project) { item in
            for (index, text) in notes.enumerated() {
                item.notes.append(ItemNote(date: self.start.addingTimeInterval(Double(index - notes.count) * 60),
                                           machine: text.hasPrefix("[dienst:start") ? "bauserver" : "buero-mac", text: text))
            }
        })
    }

    private func journal(project: String = "wetterstation", run: String, item: WorkItem, result: String? = nil,
                         review: String? = nil) throws -> DienstRunJournal {
        let folder = try XCTUnwrap(DienstRunJournal.folder(data: scratch.data, project: project, run: run))
        let journal = DienstRunJournal(folder: folder, entry: DienstRunJournal.Entry(
            lauf: run, projekt: project, vorhaben: item.id, kennung: item.tag, dienst: "bauserver", bauKI: "claude", versuch: 1,
            begonnen: start.addingTimeInterval(-3600), phase: "abschluss", ergebnis: result, pruefung: review, schritte: [], notizen: []))
        XCTAssertTrue(journal.update { _ in })
        return journal
    }

    // MARK: Overview

    func testOverviewShowsWhatRunsWaitsAndWasFinished() throws {
        let web = try web()
        let session = try signIn(web)
        var page = get(web, "/", cookie: session.cookie)
        XCTAssertEqual(page.status, 200)
        XCTAssertTrue(page.text.contains("Gerade ist nichts zu tun."))
        XCTAssertTrue(page.text.contains("<meta http-equiv=\"refresh\" content=\"20\">"))
        XCTAssertTrue(page.text.contains("Neues Vorhaben"))
        XCTAssertFalse(page.text.contains("Läuft gerade"))

        let waiting = try item("Regensensor <script>alert(1)</script>", notes: [DienstMarker.release(dienst: "bauserver")])
        try item("Nicht freigegeben")
        let building = try item("Windmesser", notes: [DienstMarker.release(dienst: "bauserver"),
                                                      DienstMarker.start(dienst: "bauserver", drive: .claude)])
        let run = "20270115-074800-\(building.tag)"
        try pool.writeDienstRun(DienstRunRecord(itemID: building.id, dienst: "bauserver", run: run, phase: .bauen,
                                                since: start.addingTimeInterval(-12 * 60)), project: "wetterstation")
        _ = try journal(run: run, item: building)
        let done = try item("Thermometer")
        _ = try journal(run: "20270114-100000-\(done.tag)", item: done, result: "fertig", review: "bestanden")
        let failed = try item("Barometer")
        _ = try journal(run: "20270114-110000-\(failed.tag)", item: failed, result: "fehler")
        // a finished run of a project that doesn't allow the dienst isn't shown
        let other = try item("Beet", project: "garten")
        _ = try journal(project: "garten", run: "20270114-120000-\(other.tag)", item: other, result: "fertig", review: "bestanden")

        page = get(web, "/", cookie: session.cookie)
        let text = page.text
        XCTAssertFalse(text.contains("Gerade ist nichts zu tun."))
        XCTAssertTrue(text.contains("Läuft gerade"))
        XCTAssertTrue(text.contains("wetterstation · \(building.tag) · Windmesser</a> – baut seit 12 Minuten"), text)
        XCTAssertTrue(text.contains("href=\"/protokoll/wetterstation/\(run)\""))
        XCTAssertTrue(text.contains("Wartet aufs Bauen"))
        XCTAssertTrue(text.contains("Regensensor &lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(text.contains("href=\"/vorhaben/wetterstation/\(waiting.id)\""))
        XCTAssertFalse(text.contains("Nicht freigegeben"))
        XCTAssertTrue(text.contains("Zuletzt fertig"))
        XCTAssertTrue(text.contains("Thermometer</a> – geprüft ✓"))
        XCTAssertTrue(text.contains("Barometer</a> – Fehler"))
        XCTAssertFalse(text.contains("Beet"))
        XCTAssertLessThan(try XCTUnwrap(text.range(of: "Barometer")).lowerBound, try XCTUnwrap(text.range(of: "Thermometer")).lowerBound,
                          "newest first")
        XCTAssertFalse(text.lowercased().contains("<script"))
    }

    func testSentencesOfTheOverview() {
        var record = DienstRunRecord(itemID: "x", dienst: "bauserver", phase: .bauen, since: start)
        XCTAssertEqual(DienstSite.phaseText(record, now: start.addingTimeInterval(30)), "baut seit weniger als einer Minute")
        XCTAssertEqual(DienstSite.phaseText(record, now: start.addingTimeInterval(61)), "baut seit 1 Minute")
        XCTAssertEqual(DienstSite.phaseText(record, now: start.addingTimeInterval(12 * 60 + 5)), "baut seit 12 Minuten")
        record.phaseValue = "pruefen"
        XCTAssertEqual(DienstSite.phaseText(record, now: start), "wird geprüft")
        record.phaseValue = "hochladen"
        XCTAssertEqual(DienstSite.phaseText(record, now: start), "wird hochgeladen")
        record.phaseValue = "neu-in-einer-spaeteren-fassung"
        XCTAssertEqual(DienstSite.phaseText(record, now: start), "läuft")

        func entry(_ result: String?, _ review: String?) -> DienstRunJournal.Entry {
            DienstRunJournal.Entry(lauf: "l", projekt: "p", vorhaben: "v", kennung: "V-1", dienst: "d", bauKI: "claude", versuch: 1,
                                   begonnen: start, phase: "", ergebnis: result, pruefung: review, schritte: [], notizen: [])
        }
        XCTAssertEqual(DienstSite.resultText(entry("fertig", "bestanden")), "geprüft ✓")
        XCTAssertEqual(DienstSite.resultText(entry("fertig", "zurückgegeben")), "zurückgegeben")
        XCTAssertEqual(DienstSite.resultText(entry("fertig", "ungeprüft")), "ungeprüft")
        XCTAssertEqual(DienstSite.resultText(entry("fehler", nil)), "Fehler")
        XCTAssertEqual(DienstSite.resultText(entry("abgebrochen", nil)), "abgebrochen")

        XCTAssertEqual(DienstSite.loginText("ok"), "angemeldet")
        XCTAssertEqual(DienstSite.loginText("fehlt"), "nicht angemeldet – bitte auf dem Server anmelden")
        XCTAssertEqual(DienstSite.loginText("laeuft-ab:2027-01-31"), "Anmeldung läuft am 31.01.2027 ab")
        XCTAssertEqual(DienstSite.runsTodayText(today: 3, limit: 10), "Läufe heute: 3 von 10")
        XCTAssertEqual(DienstSite.runsTodayText(today: 3, limit: 0), "Läufe heute: 3 (keine Grenze)")
    }

    func testAddresses() {
        XCTAssertEqual(DienstWeb.pathSegments("/"), [])
        XCTAssertEqual(DienstWeb.pathSegments("/vorhaben/wetter%20station/abc/"), ["vorhaben", "wetter station", "abc"])
        XCTAssertNil(DienstWeb.pathSegments("/vorhaben/a%2Fb/c"), "no slash inside a part")
        XCTAssertNil(DienstWeb.pathSegments("/vorhaben/%0a/c"))
        XCTAssertNil(DienstWeb.pathSegments("/vorhaben/%zz/c"))
        XCTAssertEqual(DienstWeb.href(["vorhaben", "wetter station", "a\"b<"]), "/vorhaben/wetter%20station/a%22b%3C")
        XCTAssertEqual(DienstWeb.webAddress(" https://example.invalid/pull/7 "), "https://example.invalid/pull/7")
        XCTAssertNil(DienstWeb.webAddress("javascript:alert(1)"))
        XCTAssertNil(DienstWeb.webAddress("https://a b"))
    }

    // MARK: New item

    func testNewItemOffersOnlyAllowedProjectsAndCreatesExactlyOne() throws {
        let web = try web()
        let session = try signIn(web)
        let form = get(web, "/neu", cookie: session.cookie).text
        for label in ["<label for=\"projekt\">Projekt</label>", "<label for=\"titel\">Titel</label>",
                      "<label for=\"beschreibung\">Beschreibung</label>", "<label for=\"art\">Art</label>",
                      "Gleich zum Bauen freigeben", "Anlegen", "<option value=\"fehler\">Fehler</option>"] {
            XCTAssertTrue(form.contains(label), label)
        }
        XCTAssertTrue(form.contains("<option value=\"wetterstation\""))
        XCTAssertFalse(form.contains("garten"), "in PROJEKTE, but the project doesn't allow the dienst")
        XCTAssertFalse(form.contains("fremd"), "allows the dienst, but isn't in PROJEKTE")

        // no title
        var answer = post(web, "/neu", session, form: [("projekt", "wetterstation"), ("titel", "  "), ("beschreibung", "Text")])
        XCTAssertEqual(answer.status, 200)
        XCTAssertTrue(answer.text.contains("Bitte einen Titel eingeben."))
        XCTAssertTrue(answer.text.contains(">Text</textarea>"), "what was typed stays")
        XCTAssertTrue(pool.loadItems(project: "wetterstation").isEmpty)
        // a project that may not be built in
        answer = post(web, "/neu", session, form: [("projekt", "fremd"), ("titel", "Fremd")])
        XCTAssertTrue(answer.text.contains("Bitte ein Projekt wählen, in dem „bauserver“ bauen darf."))
        XCTAssertTrue(pool.loadItems(project: "fremd").isEmpty)

        answer = post(web, "/neu", session, form: [("projekt", "wetterstation"), ("titel", "Regensensor <b>"),
                                                   ("beschreibung", "Zeile 1\r\nZeile 2"), ("art", "fehler"), ("freigeben", "ja")])
        XCTAssertEqual(answer.status, 303)
        let items = pool.loadItems(project: "wetterstation")
        XCTAssertEqual(items.count, 1)
        let created = try XCTUnwrap(items.first)
        XCTAssertEqual(created.title, "Regensensor <b>")
        XCTAssertEqual(created.details, "Zeile 1\nZeile 2")
        XCTAssertTrue(created.isBug)
        XCTAssertEqual(created.stage, .ideas)
        XCTAssertEqual(DienstState.of(created).phase, .freigegeben("bauserver"))
        XCTAssertEqual(answer.header("Location"), "/vorhaben/wetterstation/\(created.id)")
        XCTAssertEqual(carried.all, ["wetterstation"])

        let page = get(web, "/vorhaben/wetterstation/\(created.id)", cookie: session.cookie).text
        XCTAssertTrue(page.contains("\(created.tag) angelegt und zum Bauen freigegeben."))
        XCTAssertTrue(page.contains("Regensensor &lt;b&gt;"))
        XCTAssertFalse(get(web, "/vorhaben/wetterstation/\(created.id)", cookie: session.cookie).text.contains("angelegt"),
                       "the line is shown once")

        // without the box: only created
        answer = post(web, "/neu", session, form: [("projekt", "wetterstation"), ("titel", "Zweites")])
        let second = try XCTUnwrap(pool.loadItems(project: "wetterstation").first { $0.title == "Zweites" })
        XCTAssertEqual(DienstState.of(second).phase, .keine)
        XCTAssertFalse(second.isBug)
        XCTAssertTrue(get(web, answer.header("Location") ?? "", cookie: session.cookie).text.contains("\(second.tag) angelegt."))
    }

    func testWithoutAnAllowedProjectThePagesSaySo() throws {
        try pool.updateDienstPermission(project: "wetterstation") { $0.forbid("bauserver") }
        let web = try web()
        let session = try signIn(web)
        let sentence = "Noch kein Projekt erlaubt das Bauen auf „bauserver“. Das stellst du in Relaybox am Rechner ein."
        XCTAssertTrue(get(web, "/neu", cookie: session.cookie).text.contains(sentence))
        XCTAssertTrue(get(web, "/dienst", cookie: session.cookie).text.contains(sentence))
    }

    // MARK: Item

    func testItemPageReleaseTakeBackAndStop() throws {
        let web = try web()
        let session = try signIn(web)
        let item = try item("Regensensor", details: "Misst <Regen>.", criteria: [Criterion(text: "Zeigt mm", checked: true),
                                                                                  Criterion(text: "Warnt bei Sturm")])
        let path = "/vorhaben/wetterstation/\(item.id)"
        var page = get(web, path, cookie: session.cookie).text
        for text in ["\(item.tag) · Regensensor", "Beschreibung", "Misst &lt;Regen&gt;.", "Abnahmekriterien", "☑ Zeigt mm",
                     "☐ Warnt bei Sturm", "Zum Bauen freigeben"] {
            XCTAssertTrue(page.contains(text), text)
        }
        XCTAssertFalse(page.contains("Freigabe zurücknehmen"))
        XCTAssertEqual(get(web, path + "/freigeben", cookie: session.cookie).status, 405)

        // without csrf nothing happens
        XCTAssertEqual(post(web, path + "/freigeben", session, csrf: "falsch").status, 403)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.notes.count, 0)

        var answer = post(web, path + "/freigeben", session)
        XCTAssertEqual(answer.status, 303)
        XCTAssertEqual(answer.header("Location"), path)
        var stored = try XCTUnwrap(pool.loadItem(id: item.id, project: "wetterstation"))
        XCTAssertEqual(DienstState.of(stored).phase, .freigegeben("bauserver"))
        XCTAssertEqual(stored.notes.last?.machine, "bauserver")
        page = get(web, path, cookie: session.cookie).text
        XCTAssertTrue(page.contains("\(item.tag) ist zum Bauen freigegeben für „bauserver“."), "the sentence of rb and the app")
        XCTAssertTrue(page.contains("Zum Bauen freigegeben für „bauserver“."), page)
        XCTAssertTrue(page.contains("Freigabe zurücknehmen"))
        XCTAssertTrue(page.contains("Verlauf"))
        XCTAssertTrue(page.contains("Zum Bauen freigegeben für bauserver"))
        // twice: refused, no second note
        answer = post(web, path + "/freigeben", session)
        XCTAssertTrue(get(web, path, cookie: session.cookie).text.contains("\(item.tag) ist schon zum Bauen freigegeben für „bauserver“."))
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.notes.count, 1)

        answer = post(web, path + "/zuruecknehmen", session)
        stored = try XCTUnwrap(pool.loadItem(id: item.id, project: "wetterstation"))
        XCTAssertEqual(DienstState.of(stored).phase, .keine)
        XCTAssertTrue(get(web, path, cookie: session.cookie).text.contains("Die Freigabe von \(item.tag) ist zurückgenommen."))

        // nothing is being built: no stop
        answer = post(web, path + "/abbrechen", session)
        XCTAssertTrue(get(web, path, cookie: session.cookie).text.contains("\(item.tag) wird gerade nicht vom Relaybox-Dienst gebaut."))

        // the dienst builds
        _ = try pool.update(id: item.id, project: "wetterstation") {
            $0.notes.append(ItemNote(date: self.start, machine: "bauserver", text: DienstMarker.start(dienst: "bauserver", drive: .claude)))
        }
        page = get(web, path, cookie: session.cookie).text
        XCTAssertTrue(page.contains("Wird von „bauserver“ gebaut."), page)
        XCTAssertTrue(page.contains("href=\"\(path)/abbrechen\">Bauen abbrechen</a>"))
        XCTAssertFalse(page.contains("Zum Bauen freigeben</button>"))
        let confirm = get(web, path + "/abbrechen", cookie: session.cookie)
        XCTAssertEqual(confirm.status, 200)
        XCTAssertTrue(confirm.text.contains("Wirklich abbrechen? Der Zwischenstand wird gesichert."))
        XCTAssertTrue(confirm.text.contains("action=\"\(path)/abbrechen\""))
        answer = post(web, path + "/abbrechen", session)
        stored = try XCTUnwrap(pool.loadItem(id: item.id, project: "wetterstation"))
        XCTAssertTrue(DienstState.of(stored).stopRequested)
        page = get(web, path, cookie: session.cookie).text
        XCTAssertTrue(page.contains("Abbruch von \(item.tag) ist angefordert – „bauserver“ sichert den Zwischenstand."))
        XCTAssertTrue(page.contains("Wird von „bauserver“ gebaut – Abbruch angefordert."), page)
        XCTAssertFalse(page.contains("Bauen abbrechen</a>"))
        let notes = stored.notes.count
        _ = post(web, path + "/abbrechen", session)
        XCTAssertEqual(pool.loadItem(id: item.id, project: "wetterstation")?.notes.count, notes)
        XCTAssertEqual(carried.all, ["wetterstation", "wetterstation", "wetterstation"], "carried after each change")
    }

    /// The page takes back and stops only for its own dienst – through the core function of rb and the app.
    func testAnotherDienstsReleaseIsNotTakenBackHere() throws {
        let web = try web()
        let session = try signIn(web)
        let foreign = try item("Fremd freigegeben", notes: [DienstMarker.release(dienst: "nachtbau")])
        let path = "/vorhaben/wetterstation/\(foreign.id)"
        var page = get(web, path, cookie: session.cookie).text
        XCTAssertTrue(page.contains("Zum Bauen freigegeben für „nachtbau“."), page)
        XCTAssertFalse(page.contains("Freigabe zurücknehmen</button>"))
        _ = post(web, path + "/zuruecknehmen", session)
        page = get(web, path, cookie: session.cookie).text
        XCTAssertTrue(page.contains("\(foreign.tag) ist für „nachtbau“ zum Bauen freigegeben, nicht für „bauserver“."), page)
        XCTAssertEqual(DienstState.of(try XCTUnwrap(pool.loadItem(id: foreign.id, project: "wetterstation"))).phase,
                       .freigegeben("nachtbau"))
    }

    func testProposalLinkAndLogLinkOnTheItem() throws {
        let web = try web()
        let session = try signIn(web)
        let built = try item("Fertig", notes: [DienstMarker.release(dienst: "bauserver"),
                                               DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-1",
                                                                     proposal: "https://example.invalid/pull/7")])
        _ = try journal(run: "20270114-100000-\(built.tag)", item: built, result: "fertig", review: "bestanden")
        var page = get(web, "/vorhaben/wetterstation/\(built.id)", cookie: session.cookie).text
        XCTAssertTrue(page.contains("<a href=\"https://example.invalid/pull/7\" rel=\"noreferrer\">Vorschlag zum Übernehmen ansehen</a>"))
        XCTAssertTrue(page.contains("href=\"/protokoll/wetterstation/20270114-100000-\(built.tag)\">Protokoll</a>"))
        XCTAssertTrue(page.contains("Fertig gebaut von „bauserver“."), page)
        XCTAssertTrue(page.contains("Zum Bauen freigeben"), "built items may be released again")

        let odd = try item("Seltsam", notes: [DienstMarker.finished(dienst: "bauserver", branch: "b", proposal: "javascript:alert(1)")])
        page = get(web, "/vorhaben/wetterstation/\(odd.id)", cookie: session.cookie).text
        XCTAssertFalse(page.contains("Vorschlag zum Übernehmen ansehen"))
        XCTAssertFalse(page.contains("href=\"javascript"))
    }

    func testForeignProjectsAndUnknownItemsAreNotFound() throws {
        let web = try web()
        let session = try signIn(web)
        let inGarden = try item("Beet", project: "garten")
        let foreign = try item("Fremd", project: "fremd")
        let mine = try item("Meins")
        for path in ["/vorhaben/garten/\(inGarden.id)", "/vorhaben/fremd/\(foreign.id)", "/vorhaben/wetterstation/gibt-es-nicht",
                     "/vorhaben/wetterstation/..", "/vorhaben/../\(mine.id)", "/vorhaben/wetterstation/\(mine.id)/loeschen",
                     "/vorhaben/wetterstation/\(mine.id)/x/y", "/protokoll/wetterstation/gibt-es-nicht", "/protokoll/garten/x"] {
            XCTAssertEqual(get(web, path, cookie: session.cookie).status, 404, path)
        }
        XCTAssertEqual(post(web, "/vorhaben/garten/\(inGarden.id)/freigeben", session).status, 404)
        XCTAssertEqual(pool.loadItem(id: inGarden.id, project: "garten")?.notes.count, 0)
        XCTAssertEqual(post(web, "/vorhaben/wetterstation/\(mine.id)", session).status, 405)
        XCTAssertEqual(get(web, "/vorhaben/wetterstation/\(mine.id)", cookie: session.cookie).status, 200)
        // a run of a project that may not be built in
        _ = try journal(project: "garten", run: "20270114-100000-\(inGarden.tag)", item: inGarden, result: "fertig")
        XCTAssertEqual(get(web, "/protokoll/garten/20270114-100000-\(inGarden.tag)", cookie: session.cookie).status, 404)
    }

    // MARK: Log

    func testLogPageShowsTheLastLinesBlackened() throws {
        let secret = "geheim-1234567890"
        let web = try web(secrets: [secret])
        let session = try signIn(web)
        let item = try item("Regensensor")
        let run = "20270115-070000-\(item.tag)"
        let journal = try journal(run: run, item: item, result: "fertig", review: "zurückgegeben")
        var lines = (1...250).map { "Zeile \($0)" }
        lines[240] = "Schlüssel \(secret) und Code \(code) und \u{1B}[31mrot\u{1B}[0m <b>fett</b>"
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: journal.logURL("bauen"))
        try Data("erste Prüfung\n".utf8).write(to: journal.logURL("pruefen"))
        try Data("zweite Prüfung\n".utf8).write(to: journal.logURL("pruefen-2"))

        let path = "/protokoll/wetterstation/\(run)"
        var page = get(web, path, cookie: session.cookie)
        XCTAssertEqual(page.status, 200)
        var text = page.text
        XCTAssertTrue(text.contains("Protokoll \(item.tag) · Regensensor"))
        XCTAssertTrue(text.contains("<strong aria-current=\"page\">Bauen</strong>"))
        XCTAssertTrue(text.contains("<a href=\"\(path)?teil=pruefen\">Prüfen</a>"))
        XCTAssertTrue(text.contains("<a href=\"\(path)?teil=ausliefern\">Ausliefern</a>"))
        XCTAssertTrue(text.contains("Zeile 51\n"))
        XCTAssertFalse(text.contains("Zeile 50\n"), "only the last 200 lines")
        XCTAssertTrue(text.contains("Zeile 250"))
        XCTAssertFalse(text.contains(secret))
        XCTAssertFalse(text.contains(code))
        XCTAssertTrue(text.contains("Schlüssel [geschwärzt] und Code [geschwärzt] und rot &lt;b&gt;fett&lt;/b&gt;"))
        XCTAssertFalse(text.contains("\u{1B}"))

        text = get(web, path + "?teil=pruefen", cookie: session.cookie).text
        XCTAssertTrue(text.contains("zweite Prüfung"))
        XCTAssertFalse(text.contains("erste Prüfung"))
        XCTAssertTrue(text.contains("Runde 2"))
        XCTAssertTrue(text.contains("<strong aria-current=\"page\">Prüfen</strong>"))
        page = get(web, path + "?teil=ausliefern", cookie: session.cookie)
        XCTAssertTrue(page.text.contains("Noch kein Protokoll."))
        XCTAssertEqual(web.handle(request("POST", path, cookie: session.cookie, origin: site, form: [("csrf", session.csrf)]),
                                  from: "127.0.0.1", now: start).status, 405)
    }

    func testTailReadsOnlyTheEndOfALargeLog() throws {
        let url = scratch.root.appendingPathComponent("gross.log")
        try FileManager.default.createDirectory(at: scratch.root, withIntermediateDirectories: true)
        let text = (1...5000).map { "Zeile \($0) " + String(repeating: "x", count: 100) }.joined(separator: "\n")
        try Data(text.utf8).write(to: url)
        let tail = try XCTUnwrap(DienstSite.tail(of: url, lines: 3, maxBytes: 1000, secrets: []))
        XCTAssertEqual(tail.components(separatedBy: "\n").count, 3)
        XCTAssertTrue(tail.hasPrefix("Zeile 4998 "))
        XCTAssertNil(DienstSite.tail(of: scratch.root.appendingPathComponent("fehlt.log"), secrets: []))
    }

    // MARK: Dienst

    func testDienstPage() throws {
        try pool.updateDienstPermission(project: "wetterstation") {
            $0.buildDrive = "claude"
            $0.reviewDrive = "codex"
            $0.setModel("opus", role: .bauen, drive: .claude)
        }
        let web = try web(logins: ["claude": "ok", "codex": "fehlt", "agy": "laeuft-ab:2027-02-01"])
        try PrivateFiles.create(scratch.data.appendingPathComponent(DienstCheck.rejectedFileName), with: Data("172.18.0.1\n".utf8))
        let session = try signIn(web)
        let page = get(web, "/dienst", cookie: session.cookie)
        XCTAssertEqual(page.status, 200)
        let text = page.text
        for expected in ["Dienst „bauserver“", "Anmeldungen", "Claude Code: angemeldet",
                         "ChatGPT (Codex): nicht angemeldet – bitte auf dem Server anmelden",
                         "Anmeldung läuft am 01.02.2027 ab", "Pool-Ordner: erreichbar", "Fassung: \(RelayboxVersion.current)",
                         "Hier darf gebaut werden", "wetterstation", "Bauen: Claude Code · Modell opus", "Prüfen: ChatGPT (Codex)",
                         "Läufe heute: 0 von 10", "<h2>Tagesgrenze</h2>",
                         "<label for=\"laeufe\">Höchstens so viele Läufe je Tag (0 = keine Grenze)</label>",
                         "type=\"number\" min=\"0\" max=\"999999\" step=\"1\" inputmode=\"numeric\" value=\"10\"",
                         "Standard ist 10. Gilt ab dem nächsten Vorhaben.", "Zuletzt abgewiesene Adresse: 172.18.0.1"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("garten"))
        for hidden in ["NETZE", "AUSLIEFERN", "KOSTEN", "ZEIT_"] { XCTAssertFalse(text.contains(hidden), hidden) }

        let unreachable = try self.web(poolProblem: "weg")
        let other = try signIn(unreachable)
        XCTAssertTrue(get(unreachable, "/dienst", cookie: other.cookie).text.contains("Der Pool-Ordner ist gerade nicht erreichbar."))
    }

    func testDailyLimitOnThePage() throws {
        let web = try web()
        let session = try signIn(web)
        let before = try Data(contentsOf: scratch.configURL)

        XCTAssertEqual(get(web, "/dienst/laeufe", cookie: session.cookie).status, 405)
        // no session: to the sign-in page; no or a wrong csrf: 403 – the file stays as it is
        let anonymous = web.handle(request("POST", "/dienst/laeufe", origin: site, form: [("laeufe", "25")]), from: "127.0.0.1", now: start)
        XCTAssertEqual(anonymous.status, 303)
        XCTAssertEqual(anonymous.header("Location"), "/anmelden")
        XCTAssertEqual(web.handle(request("POST", "/dienst/laeufe", cookie: session.cookie, origin: site, form: [("laeufe", "25")]),
                                  from: "127.0.0.1", now: start).status, 403)
        XCTAssertEqual(post(web, "/dienst/laeufe", session, csrf: "falsch", form: [("laeufe", "25")]).status, 403)
        XCTAssertEqual(try Data(contentsOf: scratch.configURL), before)

        for bad in ["-1", "abc", "", "1000000", "1.5"] {
            let answer = post(web, "/dienst/laeufe", session, form: [("laeufe", bad)])
            XCTAssertEqual(answer.status, 303, bad)
            XCTAssertEqual(answer.header("Location"), "/dienst")
            XCTAssertTrue(get(web, "/dienst", cookie: session.cookie).text.contains("Bitte eine ganze Zahl ab 0 eingeben (0 = keine Grenze)."), bad)
            XCTAssertEqual(try Data(contentsOf: scratch.configURL), before, bad)
        }

        var answer = post(web, "/dienst/laeufe", session, form: [("laeufe", "25")])
        XCTAssertEqual(answer.status, 303)
        XCTAssertEqual(answer.header("Location"), "/dienst")
        XCTAssertEqual(String(decoding: try Data(contentsOf: scratch.configURL), as: UTF8.self),
                       configText.replacingOccurrences(of: "LAEUFE_PRO_TAG=\"10\"", with: "LAEUFE_PRO_TAG=\"25\""))
        var page = get(web, "/dienst", cookie: session.cookie).text
        XCTAssertTrue(page.contains("Gespeichert: höchstens 25 Läufe je Tag."))
        XCTAssertTrue(page.contains("Läufe heute: 0 von 25"))
        XCTAssertTrue(page.contains("value=\"25\""))
        XCTAssertFalse(get(web, "/dienst", cookie: session.cookie).text.contains("Gespeichert:"), "the line is shown once")

        answer = post(web, "/dienst/laeufe", session, form: [("laeufe", "0")])
        page = get(web, "/dienst", cookie: session.cookie).text
        XCTAssertTrue(page.contains("Gespeichert: keine Tagesgrenze – der Dienst baut jedes freigegebene Vorhaben."))
        XCTAssertTrue(page.contains("Läufe heute: 0 (keine Grenze)"))
        XCTAssertTrue(page.contains("value=\"0\""))
        XCTAssertTrue(String(decoding: try Data(contentsOf: scratch.configURL), as: UTF8.self).contains("LAEUFE_PRO_TAG=\"0\"   # Grenze"))

        // what rb-dienst laeufe reads
        XCTAssertEqual(scratch.run("laeufe"), 0)
        XCTAssertTrue(scratch.output.contains("Läufe je Tag: keine Grenze"), scratch.output)
    }

    // MARK: No script anywhere

    func testNoScriptInAnyAnswer() throws {
        let evil = "<script>alert(1)</script>"
        let web = try web(logins: ["claude": evil])
        let session = try signIn(web)
        let item = try item(evil, details: evil, criteria: [Criterion(text: evil)],
                            notes: [DienstMarker.release(dienst: "bauserver"), evil])
        let run = "20270115-070000-\(item.tag)"
        let journal = try journal(run: run, item: item, result: "fertig")
        try Data(evil.utf8).write(to: journal.logURL("bauen"))
        _ = post(web, "/neu", session, form: [("projekt", "wetterstation"), ("titel", "")])
        var answers = ["/", "/neu", "/dienst", "/vorhaben/wetterstation/\(item.id)", "/vorhaben/wetterstation/\(item.id)/abbrechen",
                       "/protokoll/wetterstation/\(run)", "/gibt-es-nicht", "/anmelden"].map { get(web, $0, cookie: session.cookie) }
        answers.append(post(web, "/neu", session, form: [("projekt", evil), ("titel", evil), ("beschreibung", evil)]))
        answers.append(post(web, "/neu", session, form: [("projekt", "wetterstation"), ("titel", ""), ("beschreibung", evil)]))
        for answer in answers {
            XCTAssertFalse(answer.text.lowercased().contains("<script"), answer.text)
        }
        XCTAssertTrue(answers[3].text.contains("&lt;script&gt;"))
    }
}
