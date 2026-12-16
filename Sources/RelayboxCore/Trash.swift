import Foundation

/// Moves folders to the trash – never deletes them. macOS: the Finder trash; Linux: the freedesktop.org trash of
/// the home folder (`$XDG_DATA_HOME/Trash`, usually `~/.local/share/Trash`), which file managers can restore from.
public enum Trash {
    public enum Outcome: Equatable, Sendable {
        /// Now in the trash (the new location, when known).
        case trashed(String?)
        /// Left where it was, with the reason.
        case left(String)
    }

    public static func moveToTrash(_ url: URL) -> Outcome {
        #if os(macOS)
        do {
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            return .trashed(result?.path)
        } catch {
            return .left(error.localizedDescription)
        }
        #else
        return moveToFreedesktopTrash(url, trashHome: defaultTrashHome())
        #endif
    }

    /// `$XDG_DATA_HOME/Trash`, or `~/.local/share/Trash`.
    public static func defaultTrashHome() -> URL {
        let env = ProcessInfo.processInfo.environment["XDG_DATA_HOME"] ?? ""
        let base = env.hasPrefix("/") ? URL(fileURLWithPath: env) : URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/share")
        return base.appendingPathComponent("Trash")
    }

    /// The freedesktop.org trash: the item goes to `files/<name>`, a `info/<name>.trashinfo` remembers where it came
    /// from. Only on the same drive as the trash (a move, never a copy-and-delete); otherwise the item stays put.
    public static func moveToFreedesktopTrash(_ url: URL, trashHome: URL, now: Date = Date()) -> Outcome {
        let fm = FileManager.default
        let source = url.standardizedFileURL
        guard fm.fileExists(atPath: source.path) else { return .left("\(source.path) gibt es nicht") }
        let filesDir = trashHome.appendingPathComponent("files")
        let infoDir = trashHome.appendingPathComponent("info")
        do {
            try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: infoDir, withIntermediateDirectories: true)
        } catch {
            return .left("Papierkorb \(trashHome.path) nicht anlegbar: \(error.localizedDescription)")
        }
        if let a = device(of: source.path), let b = device(of: filesDir.path), a != b {
            return .left("der Ordner liegt auf einem anderen Laufwerk als der Papierkorb (\(trashHome.path))")
        }

        let base = source.lastPathComponent
        var name = base
        var n = 2
        while fm.fileExists(atPath: filesDir.appendingPathComponent(name).path)
                || fm.fileExists(atPath: infoDir.appendingPathComponent(name + ".trashinfo").path) {
            name = "\(base) \(n)"
            n += 1
        }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let encoded = source.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? source.path
        let info = "[Trash Info]\nPath=\(encoded)\nDeletionDate=\(df.string(from: now))\n"
        let infoURL = infoDir.appendingPathComponent(name + ".trashinfo")
        let target = filesDir.appendingPathComponent(name)
        do {
            try info.write(to: infoURL, atomically: true, encoding: .utf8)
        } catch {
            return .left("Papierkorb-Eintrag nicht schreibbar: \(error.localizedDescription)")
        }
        do {
            try fm.moveItem(at: source, to: target)
        } catch {
            try? fm.removeItem(at: infoURL)
            return .left(error.localizedDescription)
        }
        return .trashed(target.path)
    }

    private static func device(of path: String) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attrs[.systemNumber] as? NSNumber)?.intValue ?? (attrs[.systemNumber] as? Int)
    }
}
