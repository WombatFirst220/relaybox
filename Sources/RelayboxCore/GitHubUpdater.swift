import Foundation

/// Checks GitHub Releases for newer versions of Relaybox — no private update server required. The app asks GitHub's
/// API (`checkLatest`, Apple systems only); `rb update` asks with git (`checkViaGit`, also under Linux).
public enum GitHubUpdater {
    public static let defaultRepo = "WombatFirst220/relaybox"

    public struct ReleaseInfo: Sendable, Equatable {
        public let version: String
        public let title: String
        public let notes: String
        public let pageURL: URL
        public let downloadURL: URL?

        public init(version: String, title: String, notes: String, pageURL: URL, downloadURL: URL?) {
            self.version = version
            self.title = title
            self.notes = notes
            self.pageURL = pageURL
            self.downloadURL = downloadURL
        }
    }

    /// What asking GitHub for the newest release gave.
    public enum CheckResult: Sendable, Equatable {
        /// `currentVersion` is the newest (or newer than what GitHub offers)
        case upToDate
        /// a newer release is there
        case available(ReleaseInfo)
        /// GitHub couldn't be asked, or its answer couldn't be read
        case failed
    }

    private struct GitHubReleaseDTO: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String
        let assets: [Asset]?
    }

    /// Reads GitHub's answer to `releases/latest`: status ≠ 200 or an answer that can't be read → `.failed`; a release
    /// newer than `currentVersion` (`isNewer`) → `.available`; otherwise `.upToDate`.
    public static func evaluate(status: Int, data: Data, currentVersion: String) -> CheckResult {
        guard status == 200, let dto = try? JSONDecoder().decode(GitHubReleaseDTO.self, from: data) else { return .failed }
        let remoteVersion = dto.tag_name.hasPrefix("v") ? String(dto.tag_name.dropFirst()) : dto.tag_name
        guard isNewer(remoteVersion, than: currentVersion) else { return .upToDate }
        guard let pageURL = URL(string: dto.html_url) else { return .failed }
        let zipAsset = macAsset(in: dto.assets ?? [], version: remoteVersion)
        let dlURL = zipAsset.flatMap { URL(string: $0.browser_download_url) }
        return .available(ReleaseInfo(
            version: remoteVersion,
            title: dto.name ?? "Relaybox \(remoteVersion)",
            notes: dto.body ?? "",
            pageURL: pageURL,
            downloadURL: dlURL
        ))
    }

    /// The Mac app among a release's assets: `Relaybox-<Fassung>.zip` (or `.dmg`) if it is there, otherwise the first
    /// ZIP/DMG that is not the Windows package. GitHub lists assets by name, not by upload – the Windows package must
    /// never be offered to the Mac app because it happens to come first.
    private static func macAsset(in assets: [GitHubReleaseDTO.Asset], version: String) -> GitHubReleaseDTO.Asset? {
        let exact = ["Relaybox-\(version).zip", "Relaybox-\(version).dmg"]
        if let hit = assets.first(where: { exact.contains($0.name) }) { return hit }
        return assets.first { a in
            let n = a.name.lowercased()
            return (n.hasSuffix(".zip") || n.hasSuffix(".dmg")) && !n.contains("windows") && !n.contains("linux")
        }
    }

    // Die Abfrage selbst gibt es nur auf Apple-Systemen: Unter Linux braucht URLSession
    // FoundationNetworking und damit libcurl – das statisch gebaute `rb` liefe sonst nur
    // auf Rechnern mit installiertem libcurl4.
    #if canImport(Darwin)
    /// Asks GitHub's API (`<apiBase>/repos/<repo>/releases/latest`, 10 s at most) for the newest release. Network
    /// errors, another status than 200 and an unreadable answer give `.failed`.
    public static func check(currentVersion: String, repo: String = defaultRepo,
                             apiBase: String = "https://api.github.com") async -> CheckResult {
        guard let url = URL(string: "\(apiBase)/repos/\(repo)/releases/latest") else { return .failed }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Relaybox/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return .failed
        }
        return evaluate(status: http.statusCode, data: data, currentVersion: currentVersion)
    }

    /// `check`, reduced to the newer release (nil: up to date, or GitHub couldn't be asked).
    public static func checkLatest(currentVersion: String, repo: String = defaultRepo) async -> ReleaseInfo? {
        if case .available(let info) = await check(currentVersion: currentVersion, repo: repo) { return info }
        return nil
    }
    #endif

    /// The newest release among the tags `git ls-remote --tags --refs` printed (`<id>\trefs/tags/v1.2.0` per line):
    /// only tags of the form `v<Zahlen>[.<Zahlen>…]` without a suffix count, ordered by `isNewer`. nil when none fits.
    public static func latestVersion(fromTagList output: String) -> String? {
        var best: String?
        for line in output.split(whereSeparator: \.isNewline) {
            let cols = line.split(separator: "\t")
            guard cols.count == 2 else { continue }
            let ref = cols[1].trimmingCharacters(in: .whitespaces)
            let prefix = "refs/tags/v"
            guard ref.hasPrefix(prefix) else { continue }
            let version = String(ref.dropFirst(prefix.count))
            let numbers = version.split(separator: ".", omittingEmptySubsequences: false)
            guard numbers.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { continue }
            if best.map({ isNewer(version, than: $0) }) ?? true { best = version }
        }
        return best
    }

    #if !os(iOS)
    /// Asks GitHub with git (no libcurl, also under Linux) for the newest release: `git ls-remote --tags --refs` on the
    /// public repo, with the time limit of other server calls. Success: the newer version, or nil when `currentVersion`
    /// is the newest; failure: why GitHub couldn't be asked. git never asks for a login here (a missing repo would
    /// otherwise make GitHub ask for one).
    public static func checkViaGit(currentVersion: String, repo: String = defaultRepo) -> Result<String?, GitSync.ServerProblem> {
        let args = ["ls-remote", "--tags", "--refs", "https://github.com/\(repo).git", "v*"]
        let r = GitSync.startGit(args, cwd: NSTemporaryDirectory(), timeout: GitSync.networkTimeout(for: args),
                                 environment: ["GIT_TERMINAL_PROMPT": "0"])
        if r.timedOut { return .failure(GitSync.ServerProblem(reason: "keine Antwort")) }
        guard r.ok else { return .failure(GitSync.ServerProblem(reason: GitSync.errorReason(r.stderr, exitCode: r.exitCode))) }
        guard let latest = latestVersion(fromTagList: r.stdout), isNewer(latest, than: currentVersion) else { return .success(nil) }
        return .success(latest)
    }
    #endif

    /// Ist `remote` neuer als `current`? Eine Fassung ist eine Zahlenfolge (`1.2.0`, fehlende Stellen = 0) mit
    /// optionalem Zusatz nach `-` oder `+` (`1.2.0-beta.2`). Bei gleicher Zahlenfolge ist die Fassung ohne Zusatz
    /// neuer; zwei Zusätze werden als Text mit Zahlenvergleich geordnet (`beta.2` < `beta.10` < `rc1`).
    /// Eine Fassung mit Zusatz gilt nur als neuer, wenn die installierte selbst einen Zusatz trägt – so wird eine
    /// Vorabfassung niemandem angeboten, der eine fertige Fassung nutzt.
    public static func isNewer(_ remote: String, than current: String) -> Bool {
        let r = parts(remote)
        let c = parts(current)
        if r.suffix != nil && c.suffix == nil { return false }
        let count = max(r.numbers.count, c.numbers.count)
        for i in 0..<count {
            let rv = i < r.numbers.count ? r.numbers[i] : 0
            let cv = i < c.numbers.count ? c.numbers[i] : 0
            if rv != cv { return rv > cv }
        }
        switch (r.suffix, c.suffix) {
        case (nil, .some): return true
        case let (.some(rs), .some(cs)):
            return rs.compare(cs, options: [.numeric, .caseInsensitive]) == .orderedDescending
        default: return false
        }
    }

    /// Zerlegt „v1.2.0-beta.2“ in `[1, 2, 0]` und „beta.2“: führendes `v` weg, am ersten `-` oder `+` teilen,
    /// vorn je Stelle nur die führenden Ziffern lesen (ohne Ziffern: 0). Ein leerer Zusatz zählt als keiner.
    private static func parts(_ v: String) -> (numbers: [Int], suffix: String?) {
        var s = Substring(v.trimmingCharacters(in: .whitespaces))
        if s.first == "v" || s.first == "V" { s = s.dropFirst() }
        var suffix: String?
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            let rest = s[s.index(after: cut)...]
            suffix = rest.isEmpty ? nil : String(rest)
            s = s[..<cut]
        }
        let numbers = s.split(separator: ".", omittingEmptySubsequences: false).map { part -> Int in
            Int(String(part.prefix(while: { $0.isASCII && $0.isNumber }))) ?? 0
        }
        return (numbers, suffix)
    }
}
