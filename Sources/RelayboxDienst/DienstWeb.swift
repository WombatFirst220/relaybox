import Foundation
import RelayboxCore

/// The web page of the dienst (RF-61): who may ask at all and with which session – routes as a pure function
/// (`handle`), no socket (that is `HTTPServer`). The protection, in this order:
///
/// 1. The server listens on a loopback address only, unless `LAUSCHT_UEBERALL="ja"` (`DienstWebSetup`).
/// 2. The sender must lie in `ERLAUBTE_NETZE` (IPv4 and IPv6), else 403; `X-Forwarded-For` is never looked at. Each
///    turned-away address is logged once („Abgewiesen: … ist nicht in ERLAUBTE_NETZE“) and the last one is kept in
///    `DATEN/abgewiesen` for `rb-dienst pruefen` and the page „Dienst“.
/// 3. `Host` must name `ADRESSE`, `localhost` or the listening address (with its port), else 421.
/// 4. Access code → session: 32 random bytes as the cookie `rbd` (`HttpOnly; SameSite=Strict; Path=/`, `Secure` with
///    an `https://` address), only in memory, 12 hours. The code is compared in constant time; after 5 wrong tries
///    nobody may try for 30 seconds, then 60, … up to 15 minutes (for everyone, not per address). When the file
///    `zugangscode` changes (`rb-dienst zugangscode neu`), every session ends at once.
/// 5. CSRF: every form carries the session's `csrf` field, and `Origin` (or, without it, `Referer`) must name the page
///    itself; state changes only by `POST`.
/// 6. Headers on every answer (`HTTPResponse.securityHeaders`). The referrer policy is `same-origin`, not
///    `no-referrer`: with `no-referrer` a browser sends `Origin: null` with every form – the check of point 5 could
///    not tell the page from anyone else. `same-origin` still sends no address to other sites.
/// 7. No JavaScript, no files from elsewhere; every text from the pool, the repository or a request is masked
///    (`HTML.escape`).
///
/// Never logged: the access code and the body of `POST /anmelden` – the access log has time, method, the path without
/// its query, status and sender, nothing else.
///
/// The pages behind the session (RF-62: overview, new item, item, log, dienst) are in `DienstWebPages.swift`; what they
/// show comes from `DienstSite`.
public final class DienstWeb: @unchecked Sendable {
    public struct Settings: Sendable {
        /// `NAME` of the dienst.
        public var name: String
        /// `ADRESSE` – the address the page is called under (`https://bauserver.example.ts.net`); nil when not set.
        public var address: String?
        /// The listening address as in `LAUSCHT` (host without brackets) and the port really bound.
        public var listenHost: String
        public var listenPort: Int
        public var networks: [IPNetwork]
        /// `zugangscode` next to `dienst.conf`.
        public var codeURL: URL
        /// `DATEN/abgewiesen` – the last address turned away; nil: not kept.
        public var rejectedURL: URL?

        public init(name: String, address: String?, listenHost: String, listenPort: Int, networks: [IPNetwork], codeURL: URL,
                    rejectedURL: URL?) {
            self.name = name
            self.address = address
            self.listenHost = listenHost
            self.listenPort = listenPort
            self.networks = networks
            self.codeURL = codeURL
            self.rejectedURL = rejectedURL
        }
    }

    public static let cookieName = "rbd"
    public static let sessionLifetime: TimeInterval = 12 * 3600
    /// Wrong tries before the first pause.
    public static let triesBeforePause = 5
    public static let firstPause: TimeInterval = 30
    public static let longestPause: TimeInterval = 15 * 60
    /// More sessions than this: the oldest goes.
    static let maxSessions = 64
    /// Addresses remembered as already logged (then the log says nothing more about new ones – it stays small).
    static let maxRejectedRemembered = 4096

    struct Session {
        var token: [UInt8]
        var csrf: String
        var created: Date
        /// The line the next page shows at the top (after a form was sent and the browser followed the 303) – once.
        var flash: Flash?
    }

    /// A sentence for the top of the next page: success, or an error (red).
    struct Flash: Equatable {
        var text: String
        var isError: Bool
    }

    private var settings: Settings
    /// Where the pages get what they show and what they change (pool, `dienst.conf`, `DATEN`).
    let site: DienstSite
    private let lock = NSLock()
    private let log: @Sendable (String) -> Void
    private let accessLog: @Sendable (String) -> Void
    private var sessions: [Session] = []
    private var codeIdentity: DienstFileIdentity?
    private var code: String?
    private var failures = 0
    private var lockedUntil: Date?
    private var nextPause = DienstWeb.firstPause
    private var rejectedLogged: Set<String> = []
    private var lastRejectedWritten: String?

    /// `log`: lines for the terminal of the dienst (a turned-away address); `accessLog`: one line per answer.
    public init(settings: Settings, site: DienstSite, log: @escaping @Sendable (String) -> Void = { _ in },
                accessLog: @escaping @Sendable (String) -> Void = { _ in }) {
        self.settings = settings
        self.site = site
        self.log = log
        self.accessLog = accessLog
        codeIdentity = DienstFileIdentity.of(settings.codeURL)
        code = DienstAccessCode.read(settings.codeURL)
    }

    /// The port really bound (`LAUSCHT` with port 0 in tests).
    public func setListenPort(_ port: Int) {
        lock.lock()
        settings.listenPort = port
        lock.unlock()
    }

    public var currentSettings: Settings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    // MARK: Answering

    /// The answer to what the server read from `peer`: a request, or why none could be read.
    public func respond(_ parsed: Result<HTTPRequest, HTTPParseError>, from peer: String, now: Date) -> HTTPResponse {
        switch parsed {
        case .success(let request):
            return handle(request, from: peer, now: now)
        case .failure(let problem):
            guard allowedPeer(peer, now: now) else { return Self.forbiddenPeer }
            let response = HTTPResponse.plain(problem.status, "Diese Anfrage kann der Relaybox-Dienst nicht lesen.")
            writeAccess(method: "-", path: "-", status: response.status, peer: peer, now: now)
            return response
        }
    }

    /// Asked by the server right after a connection came in, before anything is read: nil for a sender in
    /// `ERLAUBTE_NETZE`, else the 403 (logged once, kept as the last turned-away address).
    public func admit(_ peer: String, now: Date) -> HTTPResponse? {
        allowedPeer(peer, now: now) ? nil : Self.forbiddenPeer
    }

    /// The answer to `request` from `peer` (an IP address as text) – every check of the protection in its order.
    public func handle(_ request: HTTPRequest, from peer: String, now: Date) -> HTTPResponse {
        guard allowedPeer(peer, now: now) else { return Self.forbiddenPeer }
        let response = answer(request, now: now)
        writeAccess(method: request.method, path: request.path, status: response.status, peer: peer, now: now)
        return response
    }

    static let forbiddenPeer = HTTPResponse.plain(403, "Von dieser Adresse aus ist die Seite nicht erreichbar.")

    private func answer(_ request: HTTPRequest, now: Date) -> HTTPResponse {
        guard hostAllowed(request.header("host")) else {
            return .plain(421, "Diese Adresse gehört nicht zu diesem Relaybox-Dienst.")
        }
        guard request.method == "GET" || request.method == "POST" else { return Self.methodNotAllowed }
        refreshCode()

        if request.path == "/anmelden" {
            if request.method == "GET" {
                if session(of: request, now: now) != nil { return .redirect("/") }
                return .html(loginPage(error: nil))
            }
            guard originAllowed(request) else { return Self.forbiddenForm }
            return login(request, now: now)
        }

        guard let session = session(of: request, now: now) else { return .redirect("/anmelden") }
        if request.method == "POST" {
            guard let sent = request.form["csrf"], Self.constantTimeEqual(Array(sent.utf8), Array(session.csrf.utf8)),
                  originAllowed(request) else {
                return Self.forbiddenForm
            }
        }
        return route(request, session: session, now: now)
    }

    static let methodNotAllowed = HTTPResponse(status: 405, headers: [("Allow", "GET, POST"), ("Content-Type", "text/plain; charset=utf-8")],
                                               body: Data("Nur GET und POST.\n".utf8))
    static let forbiddenForm = HTTPResponse.plain(403, "Das Formular kam nicht von dieser Seite. Bitte die Seite neu laden.")

    // MARK: Signing in

    private func login(_ request: HTTPRequest, now: Date) -> HTTPResponse {
        lock.lock()
        if let until = lockedUntil, now < until {
            lock.unlock()
            let seconds = Int(until.timeIntervalSince(now).rounded(.up))
            var response = HTTPResponse.html(429, loginPage(error: "Zu viele Versuche. Bitte in \(seconds) Sekunden noch einmal."))
            response.headers.append(("Retry-After", String(seconds)))
            return response
        }
        let code = self.code
        lock.unlock()

        let typed = (request.form["zugangscode"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let right = code.map { Self.constantTimeEqual(Array(typed.utf8), Array($0.lowercased().utf8)) } ?? false
        guard right, code != nil else {
            lock.lock()
            failures += 1
            if failures >= Self.triesBeforePause {
                lockedUntil = now.addingTimeInterval(nextPause)
                nextPause = min(nextPause * 2, Self.longestPause)
                failures = 0
            }
            lock.unlock()
            let sentence = code == nil
                ? "Auf dem Server gibt es noch keinen Zugangscode (rb-dienst zugangscode neu)."
                : "Der Zugangscode stimmt nicht."
            return .html(loginPage(error: sentence))
        }
        let session = Session(token: Self.randomBytes(32), csrf: Self.hex(Self.randomBytes(32)), created: now, flash: nil)
        lock.lock()
        failures = 0
        lockedUntil = nil
        nextPause = Self.firstPause
        sessions.append(session)
        if sessions.count > Self.maxSessions { sessions.removeFirst(sessions.count - Self.maxSessions) }
        lock.unlock()
        return HTTPResponse(status: 303, headers: [("Location", "/"), ("Set-Cookie", cookie(for: session))])
    }

    /// The valid session the request's cookie names; nil without one (unknown, older than 12 hours).
    func session(of request: HTTPRequest, now: Date) -> Session? {
        guard let raw = request.cookie(Self.cookieName), let token = Self.unhex(raw), token.count == 32 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        sessions.removeAll { now.timeIntervalSince($0.created) > Self.sessionLifetime || now < $0.created.addingTimeInterval(-60) }
        // every session is compared, in constant time – the answer takes as long whichever one matches
        var found: Session?
        for session in sessions where Self.constantTimeEqual(session.token, token) { found = session }
        return found
    }

    func endSession(_ session: Session) {
        lock.lock()
        sessions.removeAll { $0.token == session.token }
        lock.unlock()
    }

    /// Keeps `flash` for the next page of `session`.
    func setFlash(_ flash: Flash, for session: Session) {
        lock.lock()
        if let index = sessions.firstIndex(where: { $0.token == session.token }) { sessions[index].flash = flash }
        lock.unlock()
    }

    /// The line kept for `session` – and forgets it (it is shown once).
    func takeFlash(for session: Session) -> Flash? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = sessions.firstIndex(where: { $0.token == session.token }) else { return nil }
        let flash = sessions[index].flash
        sessions[index].flash = nil
        return flash
    }

    /// The access code in force (blackened in the logs the page shows).
    var currentCode: String? {
        lock.lock()
        defer { lock.unlock() }
        return code
    }

    /// When `zugangscode` changed since it was last read, every session ends and the new code counts.
    private func refreshCode() {
        let identity = DienstFileIdentity.of(currentSettings.codeURL)
        lock.lock()
        defer { lock.unlock() }
        guard identity != codeIdentity else { return }
        codeIdentity = identity
        code = DienstAccessCode.read(settings.codeURL)
        sessions.removeAll()
    }

    /// The number of sessions in memory (tests).
    var sessionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessions.count
    }

    private var secure: Bool { (currentSettings.address ?? "").lowercased().hasPrefix("https://") }

    func cookie(for session: Session) -> String {
        "\(Self.cookieName)=\(Self.hex(session.token)); HttpOnly; SameSite=Strict; Path=/" + (secure ? "; Secure" : "")
    }

    var expiredCookie: String {
        "\(Self.cookieName)=; Max-Age=0; HttpOnly; SameSite=Strict; Path=/" + (secure ? "; Secure" : "")
    }

    // MARK: Sender, host, origin

    /// True when `peer` lies in `ERLAUBTE_NETZE`; a turned-away address is logged once and kept as the last one.
    private func allowedPeer(_ peer: String, now: Date) -> Bool {
        let settings = currentSettings
        if let address = IPAddress(peer), settings.networks.contains(where: { $0.contains(address) }) { return true }
        let shown = IPAddress(peer)?.description ?? String(TerminalText.line(peer).prefix(64))
        lock.lock()
        let first = !rejectedLogged.contains(shown) && rejectedLogged.count < Self.maxRejectedRemembered
        if first { rejectedLogged.insert(shown) }
        let write = lastRejectedWritten != shown
        if write { lastRejectedWritten = shown }
        lock.unlock()
        if first { log("Abgewiesen: \(shown) ist nicht in ERLAUBTE_NETZE") }
        if write, let url = settings.rejectedURL {
            try? PrivateFiles.replaceOrCreate(url, with: Data((shown + "\n").utf8))
        }
        return false
    }

    /// Host and port a page of this dienst may be called under: `ADRESSE`, `localhost` and the listening address.
    struct Origin: Equatable {
        var scheme: String
        var host: String
        var port: Int
    }

    func allowedOrigins() -> [Origin] {
        let settings = currentSettings
        var out: [Origin] = []
        if let address = settings.address, let origin = Self.origin(address) { out.append(origin) }
        let port = settings.listenPort
        out.append(Origin(scheme: "http", host: "localhost", port: port))
        let listen = IPAddress(settings.listenHost)?.description ?? settings.listenHost.lowercased()
        out.append(Origin(scheme: "http", host: listen, port: port))
        return out
    }

    /// `Host` names one of the allowed origins (the scheme doesn't count here: behind `tailscale serve` the dienst
    /// itself is called over plain HTTP).
    func hostAllowed(_ host: String?) -> Bool {
        guard let host, let parsed = Self.hostAndPort(host) else { return false }
        return allowedOrigins().contains { origin in
            guard origin.host == parsed.host else { return false }
            if let port = parsed.port { return port == origin.port }
            return origin.port == 80 || origin.port == 443
        }
    }

    /// `Origin` – or, without it, the start of `Referer` – names one of the allowed origins (scheme, host, port).
    func originAllowed(_ request: HTTPRequest) -> Bool {
        let raw: String
        if let origin = request.header("origin") {
            raw = origin
        } else if let referer = request.header("referer") {
            raw = referer
        } else {
            return false
        }
        guard raw != "null", let origin = Self.origin(raw) else { return false }
        return allowedOrigins().contains(origin)
    }

    /// `https://host:port/…` → scheme, host (IP addresses in their written form), port (the scheme's default without
    /// one); nil for anything else.
    static func origin(_ text: String) -> Origin? {
        let lower = text.trimmingCharacters(in: .whitespaces).lowercased()
        let scheme: String
        let rest: Substring
        if lower.hasPrefix("https://") {
            scheme = "https"
            rest = lower.dropFirst(8)
        } else if lower.hasPrefix("http://") {
            scheme = "http"
            rest = lower.dropFirst(7)
        } else {
            return nil
        }
        let authority = String(rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        guard !authority.contains("@"), let parsed = hostAndPort(authority) else { return nil }
        return Origin(scheme: scheme, host: parsed.host, port: parsed.port ?? (scheme == "https" ? 443 : 80))
    }

    /// `host`, `host:port`, `[::1]:port` → host in lower case (an IP address in its written form) and the port.
    static func hostAndPort(_ text: String) -> (host: String, port: Int?)? {
        var host = text.trimmingCharacters(in: .whitespaces).lowercased()
        var port: Int?
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return nil }
            let after = host[host.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":"), let number = Int(after.dropFirst()), (1...65535).contains(number) else { return nil }
                port = number
            }
            host = String(host[host.index(after: host.startIndex)..<close])
        } else if let colon = host.lastIndex(of: ":") {
            guard host.firstIndex(of: ":") == colon else { return nil }
            guard let number = Int(host[host.index(after: colon)...]), (1...65535).contains(number) else { return nil }
            port = number
            host = String(host[..<colon])
        }
        guard !host.isEmpty, host.unicodeScalars.allSatisfy({
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-" || $0 == ":"
        }) else { return nil }
        if let address = IPAddress(host) { host = address.description }
        return (host, port)
    }

    // MARK: Pages

    /// One page: one column, readable on a phone, light and dark, no script. `refresh`: the page loads itself again
    /// after so many seconds (`<meta http-equiv="refresh">`).
    func page(title: String, body: String, refresh: Int? = nil) -> String {
        """
        <!doctype html>
        <html lang="de">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(refresh.map { "<meta http-equiv=\"refresh\" content=\"\($0)\">\n" } ?? "")<title>\(HTML.escape(title))</title>
        <style>
        :root { color-scheme: light dark; }
        body { font-family: -apple-system, system-ui, sans-serif; max-width: 40rem; margin: 0 auto; padding: 1rem; line-height: 1.4; }
        input, button, select, textarea, a.knopf { font-size: 1.1rem; padding: 0.6rem; width: 100%; box-sizing: border-box; margin: 0.3rem 0; }
        input[type=checkbox] { width: auto; margin-right: 0.5rem; }
        textarea { font-family: inherit; }
        button, a.knopf { cursor: pointer; }
        a.knopf { display: block; text-align: center; text-decoration: none; border: 1px solid; border-radius: 0.3rem; }
        label { display: block; margin-top: 0.6rem; }
        label.haken { display: flex; align-items: center; }
        nav { margin-bottom: 1rem; }
        ul { padding-left: 1.2rem; }
        li { margin: 0.4rem 0; }
        pre { white-space: pre-wrap; word-break: break-word; font-size: 0.85rem; }
        .text { white-space: pre-wrap; }
        .klein { font-size: 0.9rem; opacity: 0.8; }
        .fehler { color: #b00020; }
        .ok { color: #1b6e20; }
        @media (prefers-color-scheme: dark) { .fehler { color: #ff6b6b; } .ok { color: #7bd88f; } }
        </style>
        </head>
        <body>
        \(body)
        </body>
        </html>
        """
    }

    func loginPage(error: String?) -> String {
        page(title: "Relaybox-Dienst – Anmelden", body: """
            <h1>Relaybox-Dienst</h1>
            \(error.map { "<p class=\"fehler\">\(HTML.escape($0))</p>" } ?? "")
            <form method="post" action="/anmelden">
            <label for="zugangscode">Zugangscode</label>
            <input id="zugangscode" name="zugangscode" type="password" autocomplete="current-password" autocapitalize="none" required>
            <button type="submit">Anmelden</button>
            </form>
            """)
    }

    func logoutForm(_ session: Session) -> String {
        """
        <form method="post" action="/abmelden">
        <input type="hidden" name="csrf" value="\(HTML.escape(session.csrf))">
        <button type="submit">Abmelden</button>
        </form>
        """
    }

    // MARK: The access log

    private func writeAccess(method: String, path: String, status: Int, peer: String, now: Date) {
        var shownPath = TerminalText.line(path)
        if shownPath.count > 200 { shownPath = String(shownPath.prefix(199)) + "…" }
        let shownPeer = IPAddress(peer)?.description ?? String(TerminalText.line(peer).prefix(64))
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        accessLog("\(formatter.string(from: now)) \(TerminalText.line(method)) \(shownPath) \(status) \(shownPeer)")
    }

    // MARK: Helpers

    /// Equal bytes – the time depends only on the lengths, never on where the first difference is.
    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        var difference = UInt8(a.count == b.count ? 0 : 1)
        let n = max(a.count, b.count)
        for i in 0..<n {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            difference |= x ^ y
        }
        return difference == 0
    }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }

    static func hex(_ bytes: [UInt8]) -> String {
        let digits = Array("0123456789abcdef")
        var out = ""
        out.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            out.append(digits[Int(byte >> 4)])
            out.append(digits[Int(byte & 0x0f)])
        }
        return out
    }

    static func unhex(_ text: String) -> [UInt8]? {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count % 2 == 0, scalars.count <= 128 else { return nil }
        var out: [UInt8] = []
        var i = 0
        while i < scalars.count {
            guard let high = hexValue(scalars[i]), let low = hexValue(scalars[i + 1]) else { return nil }
            out.append(high << 4 | low)
            i += 2
        }
        return out
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar {
        case "0"..."9": UInt8(scalar.value - 48)
        case "a"..."f": UInt8(scalar.value - 87)
        case "A"..."F": UInt8(scalar.value - 55)
        default: nil
        }
    }
}

extension PrivateFiles {
    /// Replaces `url` (keeping its rights) or creates it with 0600.
    static func replaceOrCreate(_ url: URL, with data: Data) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try replace(url, with: data)
        } else {
            try create(url, with: data)
        }
    }
}
