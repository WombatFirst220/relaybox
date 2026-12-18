import Foundation

/// Moves folders to the trash – never deletes them. macOS: the Finder trash; Linux: the freedesktop.org trash of
/// the home folder (`$XDG_DATA_HOME/Trash`, usually `~/.local/share/Trash`), which file managers can restore from.
/// A folder on another drive goes to that drive's trash (`<Einhängepunkt>/.Trash-<uid>`) – still a move, never a copy.
/// Windows: the recycle bin of the drive, through the shell (`moveToWindowsRecycleBin`) – only on a fixed drive that has
/// one; otherwise, and when the folder is too large for it, the folder stays where it is (never deleted for good).
public enum Trash {
    public enum Outcome: Equatable, Sendable {
        /// Now in the trash (the new location, when known).
        case trashed(String?)
        /// Left where it was, with the reason – trying again may help.
        case left(String)
        /// Left where it was, with the reason – trying again won't help (no trash can exist on that drive).
        case leftForGood(String)
        /// Gone, but not into the trash: Windows deleted it for good (only after its own question before deleting for
        /// good was answered with „Ja“) – with the sentence that says so. Never reported as `.trashed`.
        case deletedForGood(String)
    }

    /// How the drive of a path is found: the device number (`nil` when unknown). Real by default; tests simulate
    /// other drives with it.
    public typealias DeviceLookup = @Sendable (String) -> Int?

    public static func moveToTrash(_ url: URL) -> Outcome {
        #if os(Windows)
        return moveToWindowsRecycleBin(url.path, using: .system)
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

    // MARK: - Windows recycle bin

    /// Why a folder stays where it is under Windows – shown after „Der Ordner … blieb liegen: “. The drive has no recycle
    /// bin (a network drive, a USB stick, a drive whose bin is switched off).
    public static let noRecycleBin = "auf diesem Laufwerk gibt es keinen Papierkorb"
    /// The recycle bin of the drive is too small for the folder (Windows would delete it for good instead).
    public static let tooLargeForRecycleBin = "der Ordner ist für den Papierkorb zu groß"
    /// The folder is gone, but the recycle bin holds nothing more than before (`.deletedForGood`).
    public static let deletedForGoodByWindows = "Windows hat den Ordner endgültig gelöscht statt in den Papierkorb gelegt "
        + "– er war wohl zu groß dafür, und die Frage von Windows wurde mit „Ja“ beantwortet"

    /// What the recycle bin of a drive holds (`SHQueryRecycleBinW`): entries and bytes.
    public struct RecycleBinContents: Equatable, Sendable {
        public var items: Int64
        public var bytes: Int64
        public init(items: Int64, bytes: Int64) {
            self.items = items
            self.bytes = bytes
        }
    }

    /// What the shell said to a delete (`SHFileOperationW`): its return code (0 = no error) and whether an operation was
    /// aborted (`fAnyOperationsAborted` – here: the warning that the folder would be deleted for good was answered with
    /// „Nein“).
    public struct ShellDeleteResult: Equatable, Sendable {
        public var code: Int32
        public var aborted: Bool
        public init(code: Int32, aborted: Bool) {
            self.code = code
            self.aborted = aborted
        }
    }

    /// The questions to Windows that `moveToWindowsRecycleBin` asks – real under Windows (`.system`), simulated in the
    /// tests on every system. Paths come in Windows form (`C:\Users\a\p`).
    public struct WindowsRecycleBin: Sendable {
        /// The root of the drive the path lies on (`GetVolumePathNameW`; also a drive mounted into a folder); nil when
        /// unknown – then `PathRules.windowsVolumeRoot` decides.
        public var volumeRoot: @Sendable (String) -> String?
        /// The kind of the drive at that root (`GetDriveTypeW`; 3 = `DRIVE_FIXED`).
        public var driveType: @Sendable (String) -> UInt32
        /// The drive at that root has a recycle bin (`SHQueryRecycleBinW` succeeds).
        public var hasRecycleBin: @Sendable (String) -> Bool
        /// Moves the path into the recycle bin (`SHFileOperationW`, `FO_DELETE`, `shellDeleteFlags`).
        public var delete: @Sendable (String) -> ShellDeleteResult
        /// The path (still) exists.
        public var exists: @Sendable (String) -> Bool
        /// What the recycle bin of the drive at that root holds (`SHQueryRecycleBinW`); nil when unknown.
        public var contents: @Sendable (String) -> RecycleBinContents?

        public init(volumeRoot: @escaping @Sendable (String) -> String?, driveType: @escaping @Sendable (String) -> UInt32,
                    hasRecycleBin: @escaping @Sendable (String) -> Bool,
                    delete: @escaping @Sendable (String) -> ShellDeleteResult, exists: @escaping @Sendable (String) -> Bool,
                    contents: @escaping @Sendable (String) -> RecycleBinContents? = { _ in nil }) {
            self.volumeRoot = volumeRoot
            self.driveType = driveType
            self.hasRecycleBin = hasRecycleBin
            self.delete = delete
            self.exists = exists
            self.contents = contents
        }

        /// `DRIVE_FIXED` – a hard disk or SSD of this machine (also a `subst` drive on one).
        public static let fixedDrive: UInt32 = 3
    }

    /// The flags of the shell delete, written out (no dependence on how the SDK's macros are imported): `FOF_SILENT`
    /// (0x0004, no progress window), `FOF_NOCONFIRMATION` (0x0010, no „Wirklich in den Papierkorb?“), `FOF_ALLOWUNDO`
    /// (0x0040, into the recycle bin, not deleted), `FOF_NOERRORUI` (0x0400: an error – a file held open by another
    /// program – comes back as a return code instead of a Wiederholen/Abbrechen window nobody closes during `rb sync`),
    /// `FOF_WANTNUKEWARNING` (0x4000: if the folder can't go to the recycle bin after all – too large –, Windows asks
    /// before deleting it for good, despite `FOF_NOCONFIRMATION`).
    public static let shellDeleteFlags: UInt16 = 0x0004 | 0x0010 | 0x0040 | 0x0400 | 0x4000
    /// `FO_DELETE`.
    public static let shellDeleteFunction: UInt32 = 3

    /// The list of names the shell expects in `pFrom`: the full path in UTF-16, ended by two zeros (one ends the name,
    /// one the list) – a single zero makes the shell read on into foreign memory.
    public static func shellPathList(_ path: String) -> [UInt16] {
        Array(PathRules.windowsNativePath(path).utf16) + [0, 0]
    }

    /// Windows: puts `path` into the recycle bin of its drive – or leaves it where it is, never deletes it silently.
    /// 1. Only a fixed drive whose recycle bin answers (`SHQueryRecycleBinW`) – a network drive, a USB stick or a drive
    ///    without bin would delete for good: `.leftForGood(noRecycleBin)`.
    /// 2. `SHFileOperationW` with `FO_DELETE` and `shellDeleteFlags`.
    /// 3. Afterwards: is the folder gone? Gone, but the bin holds neither more entries nor more bytes than before (both
    ///    known) – Windows deleted it for good after its question was answered with „Ja“: `.deletedForGood`, never
    ///    `.trashed`. Still there after an aborted operation – the folder was too large for the bin and the warning
    ///    before deleting it for good was declined: `.leftForGood(tooLargeForRecycleBin)`; still there otherwise: `.left`
    ///    with the code (another program may hold a file in it open – trying again may help).
    /// Where in the bin the folder lands isn't known (`.trashed(nil)`). A bin that throws out old entries to make room
    /// still grows by the new one in entries or bytes – except in rare cases, which then read as `.deletedForGood`
    /// (said too cautiously, never the other way round).
    /// [Spike RF-35, 18.12.2026: (b) `FileManager.trashItem` gibt es unter Windows nicht; (g) `SHFileOperationW` legt
    /// einen Ordner auf `C:` in den Papierkorb (ein Eintrag mehr), auf einem `subst`- und einem Netzlaufwerk ist er
    /// danach ebenso weg, aber dort antwortet kein Papierkorb (`SHQueryRecycleBinW` 0x80070003) – darum Schritt 1. Ob
    /// die Warnung vor dem endgültigen Löschen trotz `FOF_SILENT` und `FOF_NOERRORUI` als Fenster erscheint und ob ein
    /// offen gehaltener Ordner ohne Fenster mit einem Fehlercode zurückkommt, zeigt erst RF-47.]
    public static func moveToWindowsRecycleBin(_ path: String, using bin: WindowsRecycleBin) -> Outcome {
        let native = PathRules.windowsNativePath(path)
        guard bin.exists(native) else { return .left("\(native) gibt es nicht") }
        guard let root = bin.volumeRoot(native) ?? PathRules.windowsVolumeRoot(native),
              bin.driveType(root) == WindowsRecycleBin.fixedDrive, bin.hasRecycleBin(root) else {
            return .leftForGood(noRecycleBin)
        }
        let before = bin.contents(root)
        let result = bin.delete(native)
        if !bin.exists(native) {
            if let before, let after = bin.contents(root), after.items <= before.items, after.bytes <= before.bytes {
                return .deletedForGood(deletedForGoodByWindows)
            }
            return .trashed(nil)
        }
        if result.aborted { return .leftForGood(tooLargeForRecycleBin) }
        let code = "0x" + String(UInt32(bitPattern: result.code), radix: 16)
        return .left("Windows konnte den Ordner nicht in den Papierkorb legen (Fehler \(code)) – vielleicht hält ein "
                     + "anderes Programm eine Datei darin offen")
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
            try PoolFile.writeAtomically(Data(info.utf8), to: infoURL)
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
