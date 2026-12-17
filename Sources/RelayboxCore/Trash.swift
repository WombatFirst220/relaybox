import Foundation

/// Moves folders to the trash – never deletes them. macOS: the Finder trash; Linux: the freedesktop.org trash of
/// the home folder (`$XDG_DATA_HOME/Trash`, usually `~/.local/share/Trash`), which file managers can restore from.
/// A folder on another drive goes to that drive's trash (`<Einhängepunkt>/.Trash-<uid>`) – still a move, never a copy.
/// Windows: not yet – the folder stays where it is (`.leftForGood`, `windowsNotYet`; the real recycle bin comes later).
public enum Trash {
    public enum Outcome: Equatable, Sendable {
        /// Now in the trash (the new location, when known).
        case trashed(String?)
        /// Left where it was, with the reason – trying again may help.
        case left(String)
        /// Left where it was, with the reason – trying again won't help (no trash can exist on that drive).
        case leftForGood(String)
    }

    /// How the drive of a path is found: the device number (`nil` when unknown). Real by default; tests simulate
    /// other drives with it.
    public typealias DeviceLookup = @Sendable (String) -> Int?

    /// Why a folder stays where it is under Windows (for now): Relaybox can't put anything into the recycle bin there
    /// yet. Shown after „Der Ordner … blieb liegen: “.
    public static let windowsNotYet = "auf diesem Rechner kann Relaybox noch nichts in den Papierkorb legen"

    public static func moveToTrash(_ url: URL) -> Outcome {
        #if os(Windows)
        return .leftForGood(windowsNotYet)
        #elseif os(macOS)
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
        let base = PathRules.isAbsolute(env) ? URL(fileURLWithPath: env) : URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/share")
        return base.appendingPathComponent("Trash")
    }

    /// The freedesktop.org trash: the item goes to `files/<name>`, a `info/<name>.trashinfo` remembers where it came
    /// from. Always a move, never a copy-and-delete: on the drive of the home trash into `trashHome`, on another drive
    /// into `<Einhängepunkt>/.Trash-<uid>` (`Path=` then relative to the mount point). If no trash can be made on
    /// that drive – or the folder is itself a mount point – the item stays put (`.leftForGood`).
    public static func moveToFreedesktopTrash(
        _ url: URL, trashHome: URL, now: Date = Date(),
        device: DeviceLookup = { realDevice(of: $0) }, uid: UInt32 = HostInfo.userID
    ) -> Outcome {
        let fm = FileManager.default
        let source = url.standardizedFileURL
        guard fm.fileExists(atPath: source.path) else { return .left("\(source.path) gibt es nicht") }

        // Which drive? Compared with the nearest existing folder of the home trash (it may not exist yet).
        let sourceDevice = device(source.path)
        let homeDevice = nearestExisting(trashHome).flatMap { device($0.path) }
        if let a = sourceDevice, let b = homeDevice, a != b {
            return moveToTopdirTrash(source, sourceDevice: a, now: now, device: device, uid: uid)
        }

        let filesDir = trashHome.appendingPathComponent("files")
        let infoDir = trashHome.appendingPathComponent("info")
        do {
            try fm.createDirectory(at: filesDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: infoDir, withIntermediateDirectories: true)
        } catch {
            return .left("Papierkorb \(trashHome.path) nicht anlegbar: \(error.localizedDescription)")
        }
        if let a = sourceDevice, let b = device(filesDir.path), a != b {
            return .left("der Ordner liegt auf einem anderen Laufwerk als der Papierkorb (\(trashHome.path))")
        }
        return move(source, into: trashHome, infoPath: source.path, now: now)
    }

    /// The mount point of the drive `url` lies on: walks up as long as the parent folder is on the same device.
    public static func mountPoint(of url: URL, device: DeviceLookup = { realDevice(of: $0) }) -> URL {
        var current = url.standardizedFileURL
        guard let dev = device(current.path) else { return current }
        while current.path != "/" {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            guard parent.path != current.path, device(parent.path) == dev else { break }
            current = parent
        }
        return current
    }

    /// `<Einhängepunkt>/.Trash-<uid>` (freedesktop.org: “$topdir/.Trash-$uid”, mode 0700). Deliberately only this
    /// variant, not the shared `$topdir/.Trash/$uid`.
    private static func moveToTopdirTrash(_ source: URL, sourceDevice: Int, now: Date, device: DeviceLookup, uid: UInt32) -> Outcome {
        let fm = FileManager.default
        let mount = mountPoint(of: source, device: device)
        let noTrash = "auf dem Laufwerk \(mount.path) lässt sich kein Papierkorb anlegen"
        guard mount.path != source.path else { return .leftForGood(noTrash) }

        let trash = mount.appendingPathComponent(".Trash-\(uid)")
        // An existing entry must be a real folder – never follow a link somewhere else.
        if let type = (try? fm.attributesOfItem(atPath: trash.path))?[.type] as? FileAttributeType,
           type != .typeDirectory {
            return .leftForGood(noTrash)
        }
        do {
            if !fm.fileExists(atPath: trash.path) {
                try fm.createDirectory(at: trash, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            }
            for sub in ["files", "info"] {
                let dir = trash.appendingPathComponent(sub)
                if !fm.fileExists(atPath: dir.path) {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                }
            }
        } catch {
            return .leftForGood(noTrash)
        }
        guard device(trash.appendingPathComponent("files").path) == sourceDevice else { return .leftForGood(noTrash) }

        let relative = String(source.path.dropFirst(mount.path == "/" ? 1 : mount.path.count + 1))
        return move(source, into: trash, infoPath: relative, now: now)
    }

    /// Writes `info/<name>.trashinfo` (with `Path=` percent-encoded) and moves the item to `files/<name>`; a name
    /// already used gets a number (`Name 2`).
    private static func move(_ source: URL, into trash: URL, infoPath: String, now: Date) -> Outcome {
        let fm = FileManager.default
        let filesDir = trash.appendingPathComponent("files")
        let infoDir = trash.appendingPathComponent("info")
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
        let encoded = infoPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? infoPath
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

    private static func nearestExisting(_ url: URL) -> URL? {
        var current = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
        return current
    }

    /// The device number of the drive `path` lies on.
    public static func realDevice(of path: String) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attrs[.systemNumber] as? NSNumber)?.intValue ?? (attrs[.systemNumber] as? Int)
    }
}
