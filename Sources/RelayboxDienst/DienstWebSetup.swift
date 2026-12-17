import Foundation
import RelayboxCore

/// Where the web page listens and with which settings it starts (RF-61) – read from `dienst.conf`; and the access log
/// (`DATEN/zugriffe.log`).
public enum DienstWebSetup {
    /// The listening address of `LAUSCHT`.
    public struct Listen: Equatable, Sendable {
        /// An IP address (`localhost` becomes `127.0.0.1`).
        public var host: String
        public var port: Int

        /// `127.0.0.1:8787`, `[::1]:8787`.
        public var display: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
    }

    public enum Problem: Error, Equatable, Sendable {
        /// `LAUSCHT` is no address with a port.
        case unreadable(String)
        /// Not only this computer can reach it, and `LAUSCHT_UEBERALL` isn't `ja`.
        case notLocal(String)

        public var sentence: String {
            switch self {
            case .unreadable(let raw):
                "LAUSCHT=„\(String(TerminalText.line(raw).prefix(60)))“ ist keine Adresse mit Port (z. B. 127.0.0.1:8787) – "
                    + "die Web-Seite startet nicht."
            case .notLocal(let raw):
                "LAUSCHT=„\(String(TerminalText.line(raw).prefix(60)))“ ist nicht nur von diesem Rechner aus erreichbar – "
                    + "das erlaubt erst LAUSCHT_UEBERALL=\"ja\". Die Web-Seite startet nicht."
            }
        }
    }

    /// `LAUSCHT` of `config`: an IP address (or `localhost`) with a port (0: any free one); a loopback address only,
    /// unless `LAUSCHT_UEBERALL="ja"`.
    public static func listen(_ config: DienstConfig) -> Result<Listen, Problem> {
        let raw = config.listen
        guard let parsed = parseListen(raw) else { return .failure(.unreadable(raw)) }
        guard let address = IPAddress(parsed.host) else { return .failure(.unreadable(raw)) }
        if !address.isLoopback, !config.listenEverywhere { return .failure(.notLocal(raw)) }
        return .success(Listen(host: address.description, port: parsed.port))
    }

    /// `127.0.0.1:8787`, `[::1]:8787`, `localhost:8787` → host and port (0 – 65535).
    static func parseListen(_ raw: String) -> (host: String, port: Int)? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        var host: String
        var portText: Substring
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]"), text[text.index(after: close)...].hasPrefix(":") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            portText = text[text.index(close, offsetBy: 2)...]
        } else {
            guard let colon = text.lastIndex(of: ":"), text.firstIndex(of: ":") == colon else { return nil }
            host = String(text[..<colon])
            portText = text[text.index(after: colon)...]
        }
        guard (1...5).contains(portText.count), portText.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
              let port = Int(portText), port <= 65535 else { return nil }
        if host.lowercased() == "localhost" { host = "127.0.0.1" }
        return (host, port)
    }

    /// `ADRESSE` set, but no address with http:// or https:// – every request under that name would get 421, every
    /// form 403. Nil when it is fine or not set.
    public static func addressProblem(_ config: DienstConfig) -> String? {
        guard let address = config.address, DienstWeb.origin(address) == nil else { return nil }
        return "ADRESSE=„\(String(TerminalText.line(address).prefix(60)))“ ist keine Adresse mit http:// oder https:// – "
            + "unter diesem Namen weist die Web-Seite jede Anfrage ab. Beheben: z. B. ADRESSE=\"https://bauserver.example.ts.net\""
    }

    static func invalidNetworkSentence(_ entry: String) -> String {
        "ERLAUBTE_NETZE: „\(String(TerminalText.line(entry).prefix(60)))“ ist kein Netz (z. B. 100.64.0.0/10 oder ::1) – "
            + "es wird übergangen."
    }

    /// The settings of the page for a dienst with `config` (`configURL` names `dienst.conf`, `data` is `DATEN`).
    public static func settings(config: DienstConfig, configURL: URL, data: URL, name: String,
                                listen: Listen) -> DienstWeb.Settings {
        DienstWeb.Settings(name: name, address: config.address, listenHost: listen.host, listenPort: listen.port,
                           networks: IPNetwork.parseList(config.allowedNetworks).networks,
                           codeURL: DienstConfig.accessCodeURL(next: configURL),
                           rejectedURL: data.appendingPathComponent(DienstCheck.rejectedFileName))
    }
}

/// The access log of the web page: `DATEN/zugriffe.log`, one line per answer; above 5 MB it becomes `zugriffe.log.1`
/// (the one before goes).
public final class AccessLogFile: @unchecked Sendable {
    public static let fileName = "zugriffe.log"
    public static let maxBytes = 5 * 1024 * 1024
    public let url: URL
    private let lock = NSLock()

    public init(data: URL) {
        url = data.appendingPathComponent(Self.fileName)
    }

    public func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.intValue > Self.maxBytes {
            let old = url.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: url, to: old)
        }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? PrivateFiles.create(url, with: data)
        }
    }
}
