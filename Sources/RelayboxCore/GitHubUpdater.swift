import Foundation

/// Checks GitHub Releases for newer versions of Relaybox — no private update server required.
public enum GitHubUpdater {
    public static let defaultRepo = "WombatFirst220/relaybox"

    public struct ReleaseInfo: Sendable, Equatable {
        public let version: String
        public let title: String
        public let notes: String
        public let pageURL: URL
        public let downloadURL: URL?
    }

    // Die Abfrage selbst gibt es nur auf Apple-Systemen: Unter Linux braucht URLSession
    // FoundationNetworking und damit libcurl – das statisch gebaute `rb` liefe sonst nur
    // auf Rechnern mit installiertem libcurl4.
    #if canImport(Darwin)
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

    public static func checkLatest(currentVersion: String, repo: String = defaultRepo) async -> ReleaseInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Relaybox/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let dto = try? JSONDecoder().decode(GitHubReleaseDTO.self, from: data) else {
            return nil
        }

        let remoteVersion = dto.tag_name.hasPrefix("v") ? String(dto.tag_name.dropFirst()) : dto.tag_name
        guard isNewer(remoteVersion, than: currentVersion),
              let pageURL = URL(string: dto.html_url) else {
            return nil
        }

        let zipAsset = dto.assets?.first { $0.name.hasSuffix(".zip") || $0.name.hasSuffix(".dmg") }
        let dlURL = zipAsset.flatMap { URL(string: $0.browser_download_url) }

        return ReleaseInfo(
            version: remoteVersion,
            title: dto.name ?? "Relaybox \(remoteVersion)",
            notes: dto.body ?? "",
            pageURL: pageURL,
            downloadURL: dlURL
        )
    }
    #endif

    public static func isNewer(_ remote: String, than current: String) -> Bool {
        let r = remote.split(separator: ".").compactMap { Int($0) }
        let c = current.split(separator: ".").compactMap { Int($0) }
        let count = max(r.count, c.count)
        for i in 0..<count {
            let rv = i < r.count ? r[i] : 0
            let cv = i < c.count ? c[i] : 0
            if rv != cv { return rv > cv }
        }
        return false
    }
}
