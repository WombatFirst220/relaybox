import Foundation
import RelayboxCore

// The HTTP/1.1 messages of the dienst's web page (RF-61) – pure functions, no sockets: the parser takes the bytes read
// so far, the response turns into the bytes to send. Strict on purpose, because a proxy may sit in front of the dienst
// (`tailscale serve`): a request that two parties could read differently (`Transfer-Encoding`, several or conflicting
// `Content-Length`, folded header lines, blanks before the colon) is refused instead of guessed at.

/// A request as the parser read it. Header names in lower case; a header may come more than once (`values`).
public struct HTTPRequest: Equatable, Sendable {
    public var method: String
    /// The request target as sent (`/vorhaben/x?y=1`).
    public var target: String
    /// The target up to `?` (never with the query) – the only part of the target that is ever written to a log.
    public var path: String
    public var query: String?
    public var version: String
    public var headers: [(name: String, value: String)]
    public var body: Data

    /// The largest header block (request line and header lines with their line ends).
    public static let maxHeaderBytes = 16 * 1024
    /// The largest body.
    public static let maxBodyBytes = 256 * 1024

    public init(method: String, target: String, version: String = "HTTP/1.1", headers: [(name: String, value: String)] = [],
                body: Data = Data()) {
        self.method = method
        self.target = target
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        self.path = String(parts.first ?? "")
        self.query = parts.count > 1 ? String(parts[1]) : nil
        self.version = version
        self.headers = headers.map { ($0.name.lowercased(), $0.value) }
        self.body = body
    }

    public static func == (a: HTTPRequest, b: HTTPRequest) -> Bool {
        a.method == b.method && a.target == b.target && a.version == b.version && a.body == b.body
            && a.headers.map(\.name) == b.headers.map(\.name) && a.headers.map(\.value) == b.headers.map(\.value)
    }

    /// Every value of header `name` (any case).
    public func values(_ name: String) -> [String] {
        let wanted = name.lowercased()
        return headers.filter { $0.name == wanted }.map(\.value)
    }

    /// The value of header `name` when it comes exactly once; nil when it is missing or comes more than once.
    public func header(_ name: String) -> String? {
        let all = values(name)
        return all.count == 1 ? all[0] : nil
    }

    /// The value of cookie `name` (`Cookie: a=b; rbd=…`); nil when there is none.
    public func cookie(_ name: String) -> String? {
        for line in values("cookie") {
            for pair in line.split(separator: ";") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == name else { continue }
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// The fields of a form (`application/x-www-form-urlencoded`) in the body; empty for any other body.
    public var form: [String: String] { HTTPForm.parse(body) }

    // MARK: Parsing

    /// Reads one request from the start of `data`. `.incomplete` while the header block or the body isn't there yet
    /// (read more); every other failure says what to answer. Bytes after the body are ignored (every connection is
    /// closed after one answer).
    public static func parse(_ data: Data) -> Result<HTTPRequest, HTTPParseError> {
        let bytes = [UInt8](data)
        guard let end = headerEnd(bytes) else {
            return bytes.count >= maxHeaderBytes ? .failure(.headerTooLarge) : .failure(.incomplete)
        }
        guard end + 4 <= maxHeaderBytes else { return .failure(.headerTooLarge) }
        // only visible ASCII, blanks and tabs in the header block (line ends checked below)
        let headBytes = Array(bytes[0..<end])
        guard headBytes.allSatisfy({ $0 == 9 || $0 == 13 || $0 == 10 || (32...126).contains($0) }),
              let head = String(bytes: headBytes, encoding: .ascii) else {
            return .failure(.badRequest("Zeichen im Kopf"))
        }
        let lines = head.components(separatedBy: "\r\n")
        guard !lines.contains(where: { $0.contains("\r") || $0.contains("\n") }) else {
            return .failure(.badRequest("Zeilenende"))
        }
        // the request line: METHOD SP target SP HTTP/1.x – exactly that
        let requestLine = lines[0].split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard requestLine.count == 3 else { return .failure(.badRequest("Anfragezeile")) }
        let method = requestLine[0]
        let target = requestLine[1]
        let version = requestLine[2]
        guard !method.isEmpty, method.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else {
            return .failure(.badRequest("Methode"))
        }
        guard version == "HTTP/1.1" || version == "HTTP/1.0" else { return .failure(.badRequest("Version")) }
        guard target.hasPrefix("/"), !target.contains("\t") else { return .failure(.badRequest("Ziel")) }

        var headers: [(name: String, value: String)] = []
        for line in lines.dropFirst() {
            // folded lines (obs-fold) and blanks before the colon are refused
            guard let first = line.first, first != " ", first != "\t" else { return .failure(.badRequest("Kopfzeile")) }
            guard let colon = line.firstIndex(of: ":") else { return .failure(.badRequest("Kopfzeile")) }
            let name = String(line[..<colon])
            guard !name.isEmpty, name.unicodeScalars.allSatisfy(isTokenCharacter) else {
                return .failure(.badRequest("Kopfzeile"))
            }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            headers.append((name.lowercased(), value))
        }
        let request = HTTPRequest(method: method, target: target, version: version, headers: headers)

        // no body framing that a proxy might read otherwise: no Transfer-Encoding at all, one Content-Length at most
        guard request.values("transfer-encoding").isEmpty else { return .failure(.badRequest("Transfer-Encoding")) }
        let lengths = request.values("content-length")
        var length = 0
        if lengths.count > 1 { return .failure(.badRequest("Content-Length mehrfach")) }
        if let raw = lengths.first {
            guard (1...12).contains(raw.count), raw.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
                  let number = Int(raw) else {
                return .failure(.badRequest("Content-Length"))
            }
            length = number
        } else if method == "POST" {
            return .failure(.lengthRequired)
        }
        guard length <= maxBodyBytes else { return .failure(.bodyTooLarge) }
        let bodyStart = end + 4
        guard bytes.count >= bodyStart + length else { return .failure(.incomplete) }
        var done = request
        done.body = Data(bytes[bodyStart..<(bodyStart + length)])
        return .success(done)
    }

    /// The index of the `\r\n\r\n` that ends the header block.
    static func headerEnd(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        let limit = min(bytes.count, maxHeaderBytes + 4)
        var i = 0
        while i + 3 < limit {
            if bytes[i] == 13, bytes[i + 1] == 10, bytes[i + 2] == 13, bytes[i + 3] == 10 { return i }
            i += 1
        }
        return nil
    }

    /// tchar of RFC 9110.
    static func isTokenCharacter(_ scalar: Unicode.Scalar) -> Bool {
        if ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) { return true }
        return "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar)
    }
}

/// Why a request isn't read – each with its answer.
public enum HTTPParseError: Error, Equatable, Sendable {
    /// Not all there yet (read more).
    case incomplete
    /// 431: the header block is larger than 16 KB.
    case headerTooLarge
    /// 400: a line or a header that isn't read (the word is for tests, never shown).
    case badRequest(String)
    /// 411: `POST` without `Content-Length`.
    case lengthRequired
    /// 413: the body is larger than 256 KB.
    case bodyTooLarge

    public var status: Int {
        switch self {
        case .incomplete, .badRequest: 400
        case .headerTooLarge: 431
        case .lengthRequired: 411
        case .bodyTooLarge: 413
        }
    }
}

/// An answer. `bytes` adds the headers every answer carries (the security headers, `Content-Length`,
/// `Connection: close`).
public struct HTTPResponse: Equatable, Sendable {
    public var status: Int
    public var headers: [(name: String, value: String)]
    public var body: Data

    public init(status: Int, headers: [(name: String, value: String)] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public static func == (a: HTTPResponse, b: HTTPResponse) -> Bool {
        a.status == b.status && a.body == b.body && a.headers.map(\.name) == b.headers.map(\.name)
            && a.headers.map(\.value) == b.headers.map(\.value)
    }

    /// The value of header `name` (exact name as set); nil when missing.
    public func header(_ name: String) -> String? {
        headers.first { $0.name.lowercased() == name.lowercased() }?.value
    }

    public var text: String { String(decoding: body, as: UTF8.self) }

    /// An HTML page.
    public static func html(_ status: Int, _ page: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "text/html; charset=utf-8")], body: Data(page.utf8))
    }

    /// An HTML page with status 200.
    public static func html(_ page: String) -> HTTPResponse { html(200, page) }

    /// A short text (errors before any page: 400, 403, 421 …).
    public static func plain(_ status: Int, _ text: String) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "text/plain; charset=utf-8")], body: Data((text + "\n").utf8))
    }

    /// 303 to `location` (a path of this page).
    public static func redirect(_ location: String) -> HTTPResponse {
        HTTPResponse(status: 303, headers: [("Location", location)])
    }

    /// Headers on every answer of the dienst (RF-61). `Referrer-Policy: same-origin` – see `DienstWeb`.
    public static let securityHeaders: [(name: String, value: String)] = [
        ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'"),
        ("X-Content-Type-Options", "nosniff"),
        ("Referrer-Policy", "same-origin"),
        ("Cache-Control", "no-store"),
    ]

    public static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 303: "See Other"
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 408: "Request Timeout"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 421: "Misdirected Request"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        case 500: "Internal Server Error"
        case 503: "Service Unavailable"
        default: "Status"
        }
    }

    /// The whole answer as sent.
    public var bytes: Data {
        var lines = ["HTTP/1.1 \(status) \(Self.reason(status))"]
        for (name, value) in headers + Self.securityHeaders { lines.append("\(name): \(Self.headerSafe(value))") }
        lines.append("Content-Length: \(body.count)")
        lines.append("Connection: close")
        var out = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        out.append(body)
        return out
    }

    /// A header value never carries a line end (no header can be smuggled into an answer).
    static func headerSafe(_ value: String) -> String {
        String(value.unicodeScalars.filter { $0 != "\r" && $0 != "\n" && $0 != "\0" }.map(Character.init))
    }
}

/// `application/x-www-form-urlencoded`: `a=b&c=d`, `+` is a blank, `%xx` a byte (UTF-8). A field that comes twice keeps
/// its first value; fields that can't be decoded are left out.
public enum HTTPForm {
    public static func parse(_ body: Data) -> [String: String] {
        guard let text = String(data: body, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for pair in text.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = decode(String(parts[0])), !name.isEmpty else { continue }
            let value = parts.count > 1 ? decode(String(parts[1])) : ""
            guard let value, out[name] == nil else { continue }
            out[name] = value
        }
        return out
    }

    static func decode(_ raw: String) -> String? {
        raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
    }
}

/// HTML-masking of every text that comes from the pool, the repository or a request.
public enum HTML {
    public static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default:
                // control characters (but line ends and tabs) are left out
                if scalar.value < 32, scalar != "\n", scalar != "\t" { continue }
                if scalar.value == 127 { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}
