import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The web page's server and protection (RF-61): parser, networks, routes without a socket (adjustable clock), and one
/// test with a real socket on 127.0.0.1 and a free port.
final class DienstWebTests: XCTestCase {
    private var scratch: DienstScratch!
    private var codeURL: URL!
    private let code = "abcdefghjk0123456789"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var logLines: LineBox!
    private var accessLines: LineBox!

    override func setUpWithError() throws {
        scratch = try DienstScratch()
        codeURL = DienstConfig.accessCodeURL(next: scratch.configURL)
        try PrivateFiles.create(codeURL, with: Data((code + "\n").utf8))
        try FileManager.default.createDirectory(at: scratch.data, withIntermediateDirectories: true)
        logLines = LineBox()
        accessLines = LineBox()
    }

    override func tearDownWithError() throws {
        scratch = nil
    }

    private func web(address: String? = "https://bauserver.example.ts.net", networks: [String] = DienstConfig.defaultNetworks,
                     port: Int = 8787) -> DienstWeb {
        let settings = DienstWeb.Settings(name: "bauserver", address: address, listenHost: "127.0.0.1", listenPort: port,
                                          networks: IPNetwork.parseList(networks).networks, codeURL: codeURL,
                                          rejectedURL: scratch.data.appendingPathComponent(DienstCheck.rejectedFileName))
        let log = logLines!
        let access = accessLines!
        return DienstWeb(settings: settings, site: try! scratch.site(), log: { log.add($0) }, accessLog: { access.add($0) })
    }

    private let site = "https://bauserver.example.ts.net"

    private func request(_ method: String, _ target: String, host: String? = "bauserver.example.ts.net",
                         origin: String? = nil, referer: String? = nil, cookie: String? = nil,
                         form: [(String, String)]? = nil) -> HTTPRequest {
        var headers: [(name: String, value: String)] = []
        if let host { headers.append(("Host", host)) }
        if let origin { headers.append(("Origin", origin)) }
        if let referer { headers.append(("Referer", referer)) }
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

    /// Signs in with the right code; the cookie (`rbd=…`).
    private func signIn(_ web: DienstWeb, at now: Date? = nil) throws -> String {
        let answer = web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", code)]), from: "127.0.0.1",
                                now: now ?? start)
        XCTAssertEqual(answer.status, 303, answer.text)
        XCTAssertEqual(answer.header("Location"), "/")
        let cookie = try XCTUnwrap(answer.header("Set-Cookie"))
        return String(cookie.prefix { $0 != ";" })
    }

    /// The `csrf` of the session behind `cookie`, from the form of the start page.
    private func csrf(_ web: DienstWeb, cookie: String) throws -> String {
        let page = web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1", now: start).text
        let marker = "name=\"csrf\" value=\""
        let range = try XCTUnwrap(page.range(of: marker))
        return String(page[range.upperBound...].prefix { $0 != "\"" })
    }

    // MARK: Parser

    private func parse(_ text: String) -> Result<HTTPRequest, HTTPParseError> {
        HTTPRequest.parse(Data(text.utf8))
    }

    func testParsesARequest() throws {
        let request = try parse("GET /vorhaben/x?y=1 HTTP/1.1\r\nHost: a.example\r\nCookie: x=1; rbd=ab\r\nX-Leer:\r\n\r\n").get()
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/vorhaben/x")
        XCTAssertEqual(request.query, "y=1")
        XCTAssertEqual(request.header("HOST"), "a.example")
        XCTAssertEqual(request.cookie("rbd"), "ab")
        XCTAssertEqual(request.header("x-leer"), "")
        XCTAssertEqual(request.body, Data())

        let post = try parse("POST /anmelden HTTP/1.1\r\nHost: a\r\nContent-Length: 13\r\n\r\nzugangscode=x+y%21rest").get()
        XCTAssertEqual(post.body, Data("zugangscode=x".utf8), "bytes after the body are no part of it")
        XCTAssertEqual(post.form, ["zugangscode": "x"])
        XCTAssertEqual(HTTPForm.parse(Data("a=x+y%21&b=%C3%A4&a=zwei&=leer&c".utf8)), ["a": "x y!", "b": "ä", "c": ""])
    }

    func testIncompleteUntilTheHeaderAndTheBodyAreThere() {
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nHost: a\r\n"), .failure(.incomplete))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 10\r\n\r\n12345"), .failure(.incomplete))
    }

    func testRefusesWhatCouldBeReadTwoWays() {
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nHost: a\r\n\r\n"), .failure(.lengthRequired))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n"),
                       .failure(.badRequest("Transfer-Encoding")))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nHost: a\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\nx").map(\.method),
                       .failure(.badRequest("Transfer-Encoding")))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 1\r\n\r\nx"),
                       .failure(.badRequest("Content-Length mehrfach")))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nxy"),
                       .failure(.badRequest("Content-Length mehrfach")))
        for bad in ["1, 1", "-1", "+1", "1.0", "", "0x1"] {
            XCTAssertEqual(parse("POST / HTTP/1.1\r\nContent-Length: \(bad)\r\n\r\nx"), .failure(.badRequest("Content-Length")), bad)
        }
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nHost: a\r\n folded\r\n\r\n"), .failure(.badRequest("Kopfzeile")))
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nHost : a\r\n\r\n"), .failure(.badRequest("Kopfzeile")))
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nkein Doppelpunkt\r\n\r\n"), .failure(.badRequest("Kopfzeile")))
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nHost: a\nX: b\r\n\r\n"), .failure(.badRequest("Zeilenende")))
        XCTAssertEqual(parse("GET  / HTTP/1.1\r\n\r\n"), .failure(.badRequest("Anfragezeile")))
        XCTAssertEqual(parse("GET / HTTP/2\r\n\r\n"), .failure(.badRequest("Version")))
        XCTAssertEqual(parse("GET http://a/ HTTP/1.1\r\n\r\n"), .failure(.badRequest("Ziel")))
        XCTAssertEqual(parse("get / HTTP/1.1\r\n\r\n"), .failure(.badRequest("Methode")))
        XCTAssertEqual(HTTPRequest.parse(Data("GET /ä HTTP/1.1\r\n\r\n".utf8)), .failure(.badRequest("Zeichen im Kopf")))
    }

    func testSizeLimits() {
        let big = String(repeating: "a", count: HTTPRequest.maxHeaderBytes)
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nX: \(big)"), .failure(.headerTooLarge), "no end of the header in 16 KB")
        XCTAssertEqual(parse("GET / HTTP/1.1\r\nX: \(big)\r\n\r\n"), .failure(.headerTooLarge))
        XCTAssertEqual(parse("POST / HTTP/1.1\r\nContent-Length: \(HTTPRequest.maxBodyBytes + 1)\r\n\r\n"), .failure(.bodyTooLarge))
        let body = String(repeating: "b", count: HTTPRequest.maxBodyBytes)
        XCTAssertEqual(try parse("POST / HTTP/1.1\r\nContent-Length: \(body.count)\r\n\r\n\(body)").get().body.count,
                       HTTPRequest.maxBodyBytes)
        XCTAssertEqual(HTTPParseError.headerTooLarge.status, 431)
        XCTAssertEqual(HTTPParseError.lengthRequired.status, 411)
        XCTAssertEqual(HTTPParseError.bodyTooLarge.status, 413)
        XCTAssertEqual(HTTPParseError.badRequest("x").status, 400)
    }

    func testAnswersCarryTheSecurityHeadersAndNoLineEndsInValues() {
        let bytes = String(decoding: HTTPResponse(status: 303, headers: [("Location", "/a\r\nSet-Cookie: x=1")]).bytes, as: UTF8.self)
        XCTAssertTrue(bytes.hasPrefix("HTTP/1.1 303 See Other\r\n"))
        XCTAssertTrue(bytes.contains("Location: /aSet-Cookie: x=1\r\n"), "no header smuggled into the answer")
        for header in ["Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'",
                       "X-Content-Type-Options: nosniff", "Referrer-Policy: same-origin", "Cache-Control: no-store",
                       "Content-Length: 0", "Connection: close"] {
            XCTAssertTrue(bytes.contains(header + "\r\n"), header)
        }
    }

    func testHTMLEscape() {
        XCTAssertEqual(HTML.escape("<script>alert('x')</script> & \"y\"\u{07}"),
                       "&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; &quot;y&quot;")
    }

    // MARK: Networks

    func testAddressesAndNetworks() throws {
        XCTAssertEqual(IPAddress("192.0.2.1")?.bytes, [192, 0, 2, 1])
        XCTAssertEqual(IPAddress("::ffff:192.0.2.1"), IPAddress("192.0.2.1"), "mapped IPv4 is IPv4")
        XCTAssertEqual(IPAddress("[::1]")?.description, "::1")
        XCTAssertEqual(IPAddress("fd7a:115c:a1e0:0:0:0:0:1")?.description, "fd7a:115c:a1e0::1")
        XCTAssertEqual(IPAddress("2001:db8:0:0:1:0:0:1")?.description, "2001:db8::1:0:0:1")
        XCTAssertEqual(IPAddress("fe80::1%eth0")?.description, "fe80::1")
        XCTAssertEqual(IPAddress("1:2:3:4:5:6:7:8")?.description, "1:2:3:4:5:6:7:8")
        for bad in ["", "1.2.3", "1.2.3.256", "01.2.3.4", "1::2::3", "1:2:3:4:5:6:7:8:9", "g::1", "12345::", "localhost"] {
            XCTAssertNil(IPAddress(bad), bad)
        }
        XCTAssertTrue(IPAddress("127.0.0.1")!.isLoopback)
        XCTAssertTrue(IPAddress("::1")!.isLoopback)
        XCTAssertFalse(IPAddress("0.0.0.0")!.isLoopback)

        let tailnet = try XCTUnwrap(IPNetwork("100.64.0.0/10"))
        XCTAssertTrue(tailnet.contains(IPAddress("100.64.0.1")!))
        XCTAssertTrue(tailnet.contains(IPAddress("100.127.255.254")!))
        XCTAssertFalse(tailnet.contains(IPAddress("100.128.0.1")!))
        XCTAssertFalse(tailnet.contains(IPAddress("::ffff:10.0.0.1")!))
        let v6 = try XCTUnwrap(IPNetwork("fd7a:115c:a1e0::/48"))
        XCTAssertTrue(v6.contains(IPAddress("fd7a:115c:a1e0:ab12::1")!))
        XCTAssertFalse(v6.contains(IPAddress("fd7a:115c:a1e1::1")!))
        XCTAssertFalse(v6.contains(IPAddress("100.64.0.1")!), "IPv4 never lies in an IPv6 network")
        XCTAssertTrue(IPNetwork("::1")!.contains(IPAddress("::1")!))
        XCTAssertFalse(IPNetwork("::1")!.contains(IPAddress("::2")!))
        XCTAssertTrue(IPNetwork("0.0.0.0/0")!.contains(IPAddress("203.0.113.9")!))
        XCTAssertTrue(IPNetwork("172.16.0.0/12")!.contains(IPAddress("172.18.0.1")!))
        let list = IPNetwork.parseList(["127.0.0.0/8", "10.0.0.0/33", "kein netz", "::1"])
        XCTAssertEqual(list.networks.map(\.description), ["127.0.0.0/8", "::1/128"])
        XCTAssertEqual(list.invalid, ["10.0.0.0/33", "kein netz"])
    }

    func testListenAddress() {
        func listen(_ extra: String) -> Result<DienstWebSetup.Listen, DienstWebSetup.Problem> {
            DienstWebSetup.listen(DienstConfig.parse(extra))
        }
        XCTAssertEqual(listen(""), .success(.init(host: "127.0.0.1", port: 8787)), "the default")
        XCTAssertEqual(listen("LAUSCHT=\"[::1]:9000\""), .success(.init(host: "::1", port: 9000)))
        XCTAssertEqual(listen("LAUSCHT=\"localhost:9000\""), .success(.init(host: "127.0.0.1", port: 9000)))
        XCTAssertEqual(listen("LAUSCHT=\"0.0.0.0:8787\""), .failure(.notLocal("0.0.0.0:8787")))
        XCTAssertEqual(listen("LAUSCHT=\"0.0.0.0:8787\"\nLAUSCHT_UEBERALL=\"ja\""), .success(.init(host: "0.0.0.0", port: 8787)))
        XCTAssertEqual(listen("LAUSCHT=\"100.64.0.5:8787\""), .failure(.notLocal("100.64.0.5:8787")))
        XCTAssertEqual(listen("LAUSCHT=\"bauserver:8787\""), .failure(.unreadable("bauserver:8787")))
        XCTAssertEqual(listen("LAUSCHT=\"127.0.0.1\""), .failure(.unreadable("127.0.0.1")))
        XCTAssertEqual(listen("LAUSCHT=\"127.0.0.1:99999\""), .failure(.unreadable("127.0.0.1:99999")))
        XCTAssertEqual(DienstWebSetup.Listen(host: "::1", port: 1).display, "[::1]:1")
        XCTAssertTrue(DienstWebSetup.Problem.notLocal("0.0.0.0:8787").sentence.contains("LAUSCHT_UEBERALL=\"ja\""))
    }

    // MARK: Routes without a socket

    func testWithoutSessionEverythingGoesToTheSignInPage() {
        let web = web()
        for (method, path) in [("GET", "/"), ("GET", "/dienst"), ("POST", "/abmelden")] {
            let answer = web.handle(request(method, path, origin: site, form: method == "POST" ? [] : nil), from: "127.0.0.1", now: start)
            XCTAssertEqual(answer.status, 303, path)
            XCTAssertEqual(answer.header("Location"), "/anmelden", path)
        }
        let page = web.handle(request("GET", "/anmelden"), from: "100.64.0.7", now: start)
        XCTAssertEqual(page.status, 200)
        for text in ["<html lang=\"de\">", "Relaybox-Dienst", "<label for=\"zugangscode\">Zugangscode</label>", "Anmelden",
                     "name=\"viewport\""] {
            XCTAssertTrue(page.text.contains(text), text)
        }
    }

    func testHostNetworkAndMethodAreCheckedFirst() {
        let web = web()
        XCTAssertEqual(web.handle(request("GET", "/", host: "andere.example"), from: "127.0.0.1", now: start).status, 421)
        XCTAssertEqual(web.handle(request("GET", "/", host: nil), from: "127.0.0.1", now: start).status, 421)
        var twoHosts = request("GET", "/")
        twoHosts.headers.append(("host", "bauserver.example.ts.net"))
        XCTAssertEqual(web.handle(twoHosts, from: "127.0.0.1", now: start).status, 421)
        for host in ["bauserver.example.ts.net", "BAUSERVER.example.ts.net:443", "localhost:8787", "127.0.0.1:8787"] {
            XCTAssertEqual(web.handle(request("GET", "/anmelden", host: host), from: "127.0.0.1", now: start).status, 200, host)
        }
        for host in ["localhost", "127.0.0.1:8788", "bauserver.example.ts.net:80", "bauserver.example.ts.net:8787"] {
            XCTAssertEqual(web.handle(request("GET", "/anmelden", host: host), from: "127.0.0.1", now: start).status, 421, host)
        }
        XCTAssertEqual(web.handle(request("GET", "/"), from: "203.0.113.9", now: start).status, 403)
        XCTAssertEqual(web.handle(request("GET", "/"), from: "::ffff:100.64.1.2", now: start).status, 303, "mapped IPv4 in the tailnet")
        XCTAssertEqual(web.handle(request("GET", "/"), from: "fd7a:115c:a1e0::9", now: start).status, 303)
        let put = web.handle(request("PUT", "/"), from: "127.0.0.1", now: start)
        XCTAssertEqual(put.status, 405)
        XCTAssertEqual(put.header("Allow"), "GET, POST")
        var forwarded = request("GET", "/")
        forwarded.headers.append(("x-forwarded-for", "127.0.0.1"))
        XCTAssertEqual(web.handle(forwarded, from: "203.0.113.9", now: start).status, 403, "X-Forwarded-For counts for nothing")
    }

    func testSignInGivesASessionCookieAndTheStartPage() throws {
        let web = web()
        let answer = web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", code.uppercased())]),
                                from: "127.0.0.1", now: start)
        XCTAssertEqual(answer.status, 303)
        let setCookie = try XCTUnwrap(answer.header("Set-Cookie"))
        XCTAssertTrue(setCookie.hasPrefix("rbd="))
        XCTAssertTrue(setCookie.hasSuffix("; HttpOnly; SameSite=Strict; Path=/; Secure"), setCookie)
        let token = String(setCookie.dropFirst(4).prefix { $0 != ";" })
        XCTAssertEqual(token.count, 64, "32 random bytes")
        let cookie = "rbd=\(token)"

        let home = web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1", now: start)
        XCTAssertEqual(home.status, 200)
        XCTAssertTrue(home.text.contains("Relaybox-Dienst „bauserver“"))
        XCTAssertTrue(home.text.contains("Abmelden"))
        XCTAssertEqual(web.handle(request("GET", "/anmelden", cookie: cookie), from: "127.0.0.1", now: start).header("Location"), "/")
        XCTAssertEqual(web.handle(request("GET", "/gibt-es-nicht", cookie: cookie), from: "127.0.0.1", now: start).status, 404)
        XCTAssertEqual(web.handle(request("GET", "/abmelden", cookie: cookie), from: "127.0.0.1", now: start).status, 405)

        // 12 hours later the session is gone
        XCTAssertEqual(web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1",
                                  now: start.addingTimeInterval(12 * 3600 + 1)).header("Location"), "/anmelden")

        // without https no Secure
        let plain = self.web(address: "http://bauserver.example:8787")
        let plainCookie = plain.handle(request("POST", "/anmelden", host: "bauserver.example:8787", origin: "http://bauserver.example:8787",
                                               form: [("zugangscode", code)]), from: "127.0.0.1", now: start).header("Set-Cookie")
        XCTAssertEqual(plainCookie?.hasSuffix("; HttpOnly; SameSite=Strict; Path=/"), true, plainCookie ?? "")
    }

    func testSignInNeedsTheOriginOfThePage() {
        let web = web()
        func status(origin: String?, referer: String? = nil) -> Int {
            web.handle(request("POST", "/anmelden", origin: origin, referer: referer, form: [("zugangscode", code)]),
                       from: "127.0.0.1", now: start).status
        }
        XCTAssertEqual(status(origin: nil), 403)
        XCTAssertEqual(status(origin: "null"), 403)
        XCTAssertEqual(status(origin: "https://boese.example"), 403)
        XCTAssertEqual(status(origin: "http://bauserver.example.ts.net"), 403, "another scheme is another origin")
        XCTAssertEqual(status(origin: "https://bauserver.example.ts.net.boese.example"), 403)
        XCTAssertEqual(status(origin: nil, referer: "https://boese.example/anmelden"), 403)
        XCTAssertEqual(status(origin: nil, referer: "https://bauserver.example.ts.net/anmelden"), 303, "Referer without Origin")
        XCTAssertEqual(status(origin: "http://localhost:8787"), 303)
        XCTAssertEqual(status(origin: "https://bauserver.example.ts.net:443"), 303)
    }

    func testStateChangesNeedTheSessionsCsrfAndTheOrigin() throws {
        let web = web()
        let cookie = try signIn(web)
        let token = try csrf(web, cookie: cookie)
        XCTAssertEqual(token.count, 64)
        func logout(_ csrf: String?, origin: String? = "https://bauserver.example.ts.net") -> HTTPResponse {
            web.handle(request("POST", "/abmelden", origin: origin, cookie: cookie, form: csrf.map { [("csrf", $0)] } ?? []),
                       from: "127.0.0.1", now: start)
        }
        XCTAssertEqual(logout(nil).status, 403)
        XCTAssertEqual(logout(String(repeating: "0", count: 64)).status, 403)
        XCTAssertEqual(logout(token, origin: "https://boese.example").status, 403)
        XCTAssertEqual(logout(token, origin: nil).status, 403)
        XCTAssertEqual(web.sessionCount, 1, "nothing changed")

        let out = logout(token)
        XCTAssertEqual(out.status, 303)
        XCTAssertEqual(out.header("Location"), "/anmelden")
        XCTAssertTrue(out.header("Set-Cookie")?.hasPrefix("rbd=; Max-Age=0") == true)
        XCTAssertEqual(web.sessionCount, 0)
        XCTAssertEqual(web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1", now: start).header("Location"), "/anmelden")
    }

    func testANewAccessCodeEndsEverySession() throws {
        let web = web()
        let cookie = try signIn(web)
        XCTAssertEqual(web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1", now: start).status, 200)
        try DienstAccessCode.renew(at: codeURL)
        let after = web.handle(request("GET", "/", cookie: cookie), from: "127.0.0.1", now: start)
        XCTAssertEqual(after.status, 303)
        XCTAssertEqual(after.header("Location"), "/anmelden")
        XCTAssertEqual(web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", code)]), from: "127.0.0.1",
                                  now: start).status, 200, "the old code no longer counts")
    }

    func testTooManyWrongCodesPauseEveryoneLongerAndLonger() throws {
        let web = web()
        var now = start
        func attempt(_ typed: String, from peer: String = "127.0.0.1") -> HTTPResponse {
            web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", typed)]), from: peer, now: now)
        }
        for _ in 0..<4 {
            let wrong = attempt("falsch")
            XCTAssertEqual(wrong.status, 200)
            XCTAssertTrue(wrong.text.contains("Der Zugangscode stimmt nicht."))
        }
        XCTAssertTrue(attempt("falsch", from: "100.64.0.9").text.contains("Der Zugangscode stimmt nicht."), "the fifth, from elsewhere")
        let paused = attempt(code)
        XCTAssertEqual(paused.status, 429, "even the right code waits")
        XCTAssertTrue(paused.text.contains("Zu viele Versuche. Bitte in 30 Sekunden noch einmal."), paused.text)
        XCTAssertEqual(paused.header("Retry-After"), "30")
        now = now.addingTimeInterval(20)
        XCTAssertTrue(attempt(code, from: "100.64.0.9").text.contains("Bitte in 10 Sekunden"), "for everyone, not per address")

        now = now.addingTimeInterval(11)
        for _ in 0..<5 { _ = attempt("falsch") }
        XCTAssertTrue(attempt(code).text.contains("Bitte in 60 Sekunden"), "the pause doubles")
        for pause in [120, 240, 480, 900, 900] {
            now = now.addingTimeInterval(1000)
            for _ in 0..<5 { _ = attempt("falsch") }
            XCTAssertTrue(attempt(code).text.contains("Bitte in \(pause) Sekunden"), "\(pause)")
        }
        now = now.addingTimeInterval(1000)
        XCTAssertEqual(attempt(code).status, 303)
        for _ in 0..<5 { _ = attempt("falsch") }
        XCTAssertTrue(attempt(code).text.contains("Bitte in 30 Sekunden"), "after signing in it starts at 30 seconds again")
    }

    func testNeitherTheCodeNorTheBodyOfTheSignInIsLogged() throws {
        let web = web()
        _ = try signIn(web)
        _ = web.handle(request("POST", "/anmelden", origin: site, form: [("zugangscode", "falscher-code-123")]), from: "127.0.0.1", now: start)
        _ = web.handle(request("GET", "/anmelden?zugangscode=\(code)"), from: "127.0.0.1", now: start)
        let everything = (logLines.all + accessLines.all).joined(separator: "\n")
        XCTAssertFalse(everything.contains(code), everything)
        XCTAssertFalse(everything.contains("falscher-code-123"), everything)
        XCTAssertFalse(everything.contains("zugangscode"), everything)
        XCTAssertEqual(accessLines.all.count, 3)
        let line = try XCTUnwrap(accessLines.all.first)
        XCTAssertTrue(line.hasSuffix(" POST /anmelden 303 127.0.0.1"), line)
        XCTAssertTrue(accessLines.all[2].hasSuffix(" GET /anmelden 200 127.0.0.1"), "the path without its query")
    }

    func testATurnedAwayAddressIsLoggedOnceAndShownByPruefen() throws {
        let web = web()
        for _ in 0..<3 { XCTAssertEqual(web.handle(request("GET", "/"), from: "172.18.0.1", now: start).status, 403) }
        XCTAssertEqual(web.respond(.failure(.lengthRequired), from: "172.18.0.1", now: start).status, 403, "turned away before anything else")
        XCTAssertEqual(logLines.all, ["Abgewiesen: 172.18.0.1 ist nicht in ERLAUBTE_NETZE"])
        XCTAssertEqual(accessLines.all, [], "no line per request of a turned-away sender")
        XCTAssertEqual(try String(contentsOf: scratch.data.appendingPathComponent("abgewiesen"), encoding: .utf8), "172.18.0.1\n")

        try scratch.writeConfig(scratch.basicConfig())
        scratch.run("pruefen")
        XCTAssertEqual(scratch.output.components(separatedBy: "Zuletzt abgewiesen: 172.18.0.1 (nicht in ERLAUBTE_NETZE)").count, 2,
                       scratch.output)

        _ = web.handle(request("GET", "/"), from: "203.0.113.9", now: start)
        _ = web.handle(request("GET", "/"), from: "172.18.0.1", now: start)
        XCTAssertEqual(logLines.all.count, 2)
        XCTAssertEqual(try String(contentsOf: scratch.data.appendingPathComponent("abgewiesen"), encoding: .utf8), "172.18.0.1\n",
                       "the last one")
    }

    func testParseErrorsAreAnsweredWithTheirStatus() {
        let web = web()
        XCTAssertEqual(web.respond(.failure(.lengthRequired), from: "127.0.0.1", now: start).status, 411)
        XCTAssertEqual(web.respond(.failure(.badRequest("Transfer-Encoding")), from: "127.0.0.1", now: start).status, 400)
        XCTAssertEqual(web.respond(.failure(.bodyTooLarge), from: "127.0.0.1", now: start).status, 413)
        XCTAssertEqual(web.respond(.failure(.headerTooLarge), from: "127.0.0.1", now: start).status, 431)
    }

    func testNoScriptAndEverythingMasked() throws {
        let settings = DienstWeb.Settings(name: "<script>x</script>", address: nil, listenHost: "127.0.0.1", listenPort: 8787,
                                          networks: IPNetwork.parseList(["127.0.0.0/8"]).networks, codeURL: codeURL, rejectedURL: nil)
        let web = DienstWeb(settings: settings, site: try scratch.site(name: "<script>x</script>"))
        let answer = web.handle(request("POST", "/anmelden", host: "localhost:8787", origin: "http://localhost:8787",
                                        form: [("zugangscode", code)]), from: "127.0.0.1", now: start)
        let cookie = String(try XCTUnwrap(answer.header("Set-Cookie")).prefix { $0 != ";" })
        let pages = [web.handle(request("GET", "/", host: "localhost:8787", cookie: cookie), from: "127.0.0.1", now: start),
                     web.handle(request("GET", "/anmelden", host: "localhost:8787"), from: "127.0.0.1", now: start),
                     web.handle(request("GET", "/x", host: "localhost:8787", cookie: cookie), from: "127.0.0.1", now: start)]
        for page in pages {
            XCTAssertFalse(String(decoding: page.bytes, as: UTF8.self).lowercased().contains("<script"), page.text)
        }
        XCTAssertTrue(pages[0].text.contains("&lt;script&gt;x&lt;/script&gt;"))
    }

    // MARK: A real socket

    func testARealSocketOnLoopback() throws {
        let web = web(address: nil, port: 0)
        let server = try HTTPServer.start(host: "127.0.0.1", port: 0) { parsed, peer in
            web.respond(parsed, from: peer, now: Date())
        }
        defer { server.stop() }
        XCTAssertGreaterThan(server.port, 0)
        web.setListenPort(server.port)
        let host = "127.0.0.1:\(server.port)"

        let first = try Self.exchange(port: server.port, "GET / HTTP/1.1\r\nHost: \(host)\r\n\r\n")
        XCTAssertTrue(first.hasPrefix("HTTP/1.1 303 See Other\r\n"), first)
        XCTAssertTrue(first.contains("\r\nLocation: /anmelden\r\n"), first)
        XCTAssertTrue(first.contains("\r\nConnection: close\r\n"), first)
        XCTAssertTrue(first.contains("\r\nX-Content-Type-Options: nosniff\r\n"), first)

        let chunked = try Self.exchange(port: server.port,
                                        "POST /anmelden HTTP/1.1\r\nHost: \(host)\r\nTransfer-Encoding: chunked\r\n\r\n1\r\nx\r\n0\r\n\r\n")
        XCTAssertTrue(chunked.hasPrefix("HTTP/1.1 400 "), chunked)
        let noLength = try Self.exchange(port: server.port, "POST /anmelden HTTP/1.1\r\nHost: \(host)\r\n\r\n")
        XCTAssertTrue(noLength.hasPrefix("HTTP/1.1 411 "), noLength)
        let wrongHost = try Self.exchange(port: server.port, "GET / HTTP/1.1\r\nHost: andere.example\r\n\r\n")
        XCTAssertTrue(wrongHost.hasPrefix("HTTP/1.1 421 "), wrongHost)

        // the sign-in in two pieces, as a slow phone sends it
        let body = "zugangscode=\(code)"
        let signIn = try Self.exchange(port: server.port, pieces: [
            "POST /anmelden HTTP/1.1\r\nHost: \(host)\r\nOrigin: http://\(host)\r\nContent-Length: \(body.count)\r\n\r\n",
            body])
        XCTAssertTrue(signIn.hasPrefix("HTTP/1.1 303 "), signIn)
        XCTAssertTrue(signIn.contains("\r\nSet-Cookie: rbd="), signIn)
    }

    /// A sender outside ERLAUBTE_NETZE is turned away right after the connection came in – before it has sent anything –
    /// so slow senders of elsewhere can't hold the 16 slots (Stapel-D-Nachprüfung).
    func testASenderOutsideTheNetworksIsTurnedAwayBeforeAnythingIsRead() throws {
        let web = web(address: nil, networks: ["100.64.0.0/10"], port: 0)
        let server = try HTTPServer.start(host: "127.0.0.1", port: 0, admit: { peer in web.admit(peer, now: Date()) }) { parsed, peer in
            web.respond(parsed, from: peer, now: Date())
        }
        defer { server.stop() }
        let started = Date()
        var answers: [String] = []
        for _ in 0..<(HTTPServer.maxConnections + 4) {
            answers.append(try Self.exchange(port: server.port, pieces: []))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "nothing waited for a request")
        for answer in answers {
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 403 "), answer)
        }
    }

    func testOnlyLoopbackWithoutTheSwitchAndTheWebPageStartsWithTheDienst() throws {
        try scratch.writeConfig(scratch.basicConfig(extra: "LAUSCHT=\"0.0.0.0:0\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("LAUSCHT=„0.0.0.0:0“ ist nicht nur von diesem Rechner aus erreichbar"), scratch.output)

        try scratch.writeConfig(scratch.basicConfig(extra: "ERLAUBTE_NETZE=\"127.0.0.0/8,kein-netz\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("Die Web-Seite lauscht auf 127.0.0.1:0."), scratch.output)
        XCTAssertTrue(scratch.output.contains("ERLAUBTE_NETZE: „kein-netz“ ist kein Netz"), scratch.output)

        XCTAssertEqual(scratch.run("start"), 0, scratch.errorOutput)
        XCTAssertTrue(scratch.output.contains("Web-Seite: http://127.0.0.1:"), scratch.output)
    }

    /// Two values that must not fail open or silently (Stapel-D-Nachprüfung): an empty ERLAUBTE_NETZE line means no
    /// network, not the defaults; ADRESSE without http(s) is named by pruefen.
    func testAnEmptyNetworkListBlocksAndAnAddressWithoutSchemeIsNamed() throws {
        XCTAssertEqual(DienstConfig.parse("ERLAUBTE_NETZE=\"\"\n").allowedNetworks, [])
        XCTAssertEqual(DienstConfig.parse("ERLAUBTE_NETZE=\" \"\n").allowedNetworks, [])
        XCTAssertEqual(DienstConfig.parse("NAME=\"bauserver\"\n").allowedNetworks, DienstConfig.defaultNetworks, "no line: the defaults")
        try scratch.writeConfig(scratch.basicConfig(extra: "ERLAUBTE_NETZE=\"\""))
        XCTAssertEqual(scratch.run("pruefen"), 1)
        XCTAssertTrue(scratch.output.contains("In ERLAUBTE_NETZE steht kein Netz – die Web-Seite weist jeden ab."), scratch.output)

        try scratch.writeConfig(scratch.basicConfig(extra: "ADRESSE=\"bauserver.example.ts.net\""))
        XCTAssertEqual(scratch.run("pruefen"), 1)
        XCTAssertTrue(scratch.output.contains("ADRESSE=„bauserver.example.ts.net“ ist keine Adresse mit http:// oder https://"),
                      scratch.output)
        try scratch.writeConfig(scratch.basicConfig(extra: "ADRESSE=\"https://bauserver.example.ts.net\""))
        scratch.run("pruefen")
        XCTAssertFalse(scratch.output.contains("ist keine Adresse mit http://"), scratch.output)
    }

    /// Listening on every address without ADRESSE: called under the VPN address every request would get 421.
    func testCheckWarnsWhenListeningEverywhereWithoutAddress() throws {
        try scratch.writeConfig(scratch.basicConfig(extra: "LAUSCHT=\"0.0.0.0:8787\"\nLAUSCHT_UEBERALL=\"ja\""))
        scratch.run("pruefen")
        XCTAssertTrue(scratch.output.contains("Die Web-Seite lauscht auf allen Adressen, aber ADRESSE ist leer"), scratch.output)
        XCTAssertTrue(scratch.output.contains("ADRESSE=\"http://<VPN-Adresse>:8787\""), scratch.output)
        try scratch.writeConfig(scratch.basicConfig(extra: "LAUSCHT=\"0.0.0.0:8787\"\nLAUSCHT_UEBERALL=\"ja\"\nADRESSE=\"http://100.64.0.5:8787\""))
        scratch.run("pruefen")
        XCTAssertFalse(scratch.output.contains("ADRESSE ist leer"), scratch.output)
    }

    // MARK: A small client

    /// Sends `pieces` (one after the other, a moment apart) to 127.0.0.1:`port` and reads the answer to its end.
    static func exchange(port: Int, pieces: [String]) throws -> String {
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw XCTSkip("no socket") }
        defer { close(fd) }
        var addr = sockaddr_in()
        #if canImport(Darwin)
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = in_addr_t(UInt32(0x7f00_0001).bigEndian)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(connected, 0)
        var timeout = timeval(tv_sec: 15, tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        for (index, piece) in pieces.enumerated() {
            if index > 0 { Thread.sleep(forTimeInterval: 0.2) }
            let bytes = Array(piece.utf8)
            _ = bytes.withUnsafeBufferPointer { write(fd, $0.baseAddress!, bytes.count) }
        }
        var out = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(fd, &buffer, buffer.count)
            guard n > 0 else { break }
            out.append(contentsOf: buffer[0..<n])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func exchange(port: Int, _ text: String) throws -> String { try exchange(port: port, pieces: [text]) }
}

final class LineBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
