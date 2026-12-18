import Foundation
import Dispatch

/// Says something while a slow step runs: after `after` seconds the first time, then every `every` seconds – until
/// `stop()`. A step that ends sooner says nothing. `emit` runs on a background queue and gets the seconds since start.
public final class SlowNotice: @unchecked Sendable {
    /// `stopped` and `timer` are only touched on this queue (and in `deinit`, when nothing else can).
    private let queue = DispatchQueue(label: "relaybox.slow-notice")
    private var timer: DispatchSourceTimer?
    private var stopped = false

    public init(after: TimeInterval = 2, every: TimeInterval = 10, emit: @escaping @Sendable (_ seconds: Int) -> Void) {
        let begin = DispatchTime.now()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: begin + after, repeating: every)
        t.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - begin.uptimeNanoseconds) / 1_000_000_000
            emit(Int(elapsed.rounded()))
        }
        timer = t
        t.resume()
    }

    /// Ends the notice; may be called more than once. Waits for an `emit` that is running right now, so nothing is
    /// said after `stop()` returns. Must not be called from inside `emit`.
    public func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            timer?.cancel()
            timer = nil
        }
    }

    deinit {
        timer?.cancel()
    }
}

/// The words for a slow read of the pool (a sync folder that still downloads its files), for `rb` and the cockpit.
public enum PoolLoadNotice {
    /// The first line, after two seconds.
    public static let first = "Lese den Pool … Das dauert, wenn der Sync-Ordner langsam antwortet oder Dateien erst herunterlädt."

    /// Every ten seconds after that.
    public static func later(seconds: Int) -> String { "… lese weiter (\(seconds) s)" }

    /// The cockpit's bottom line: one line that keeps the explanation and counts the seconds.
    public static func statusLine(seconds: Int) -> String {
        "Lese den Pool (\(seconds) s) … Das dauert, wenn der Sync-Ordner langsam antwortet oder Dateien erst herunterlädt."
    }
}

/// The system a text is meant for (menu words differ: Finder, Explorer, none on Linux).
public enum HostSystem: Sendable, Equatable, CaseIterable {
    case macOS, linux, windows

    /// The system this program runs on.
    public static var current: HostSystem {
        #if os(macOS)
        .macOS
        #elseif os(Windows)
        .windows
        #else
        .linux
        #endif
    }
}

/// The one place for the sentences about pool files a sync service keeps only online and about a pool that doesn't
/// answer – the same for `rb`, the cockpit and the app: with the name of the service when it can be made out
/// (otherwise in general words), and with that service's own menu words for keeping the folder on this machine.
/// Pure functions; `system` is the running system unless a test names another.
///
/// Lists of lines (`warning`, `stalled`, `listNotLocal`): the first line is the heading (`rb` puts `!` or `✗` in
/// front), every further line a point of its own (`•`) – the markers are not part of the text.
public enum PoolPresenceNotice {
    /// The name of a service in a sentence; „der Sync-Dienst“ when nothing is known about it.
    public static func serviceName(_ service: OnDemandService?, system: HostSystem = .current) -> String {
        switch service {
        case .kDrive: system == .windows ? "kDrive" : "kDrive Lite Sync"
        case .iCloud: "iCloud Drive"
        case .oneDrive: "OneDrive"
        case .dropbox: "Dropbox"
        case .googleDrive: "Google Drive"
        case .box: "Box"
        case .nextcloud: "Nextcloud (virtuelle Dateien)"
        case .ownCloud: "ownCloud (virtuelle Dateien)"
        case .other(let name?) where !name.isEmpty: name
        case .other, nil: "der Sync-Dienst"
        }
    }

    /// Whether anything about the service is known (a name to show).
    static func isNamed(_ service: OnDemandService?) -> Bool {
        switch service {
        case nil: false
        case .other(let name): !(name ?? "").isEmpty
        default: true
        }
    }

    /// „ (OneDrive)“ – nothing when the service is unknown.
    static func inBrackets(_ service: OnDemandService?, system: HostSystem) -> String {
        isNamed(service) ? " (\(serviceName(service, system: system)))" : ""
    }

    /// When nothing is known about the service (a time limit ran out).
    public static let generalHowTo = "Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt."

    /// How the pool folder stays on this machine for good, in the words of the service's own menu. `nil`: nothing is
    /// known about the service; `.other`: a placeholder was seen, the service isn't known by name.
    public static func howToKeepLocal(service: OnDemandService?, system: HostSystem = .current) -> String {
        let finder = "Im Finder: Rechtsklick auf den Pool-Ordner › "
        let explorer = "Im Explorer: Rechtsklick auf den Pool-Ordner › "
        func menu(_ words: String) -> String {
            switch system {
            case .macOS: finder + words + "."
            case .windows: explorer + words + "."
            case .linux: generalHowTo
            }
        }
        switch service {
        case nil:
            return generalHowTo
        case .kDrive:
            return system == .macOS ? finder + "kDrive › „Immer lokal verfügbar machen“." : menu("„Immer lokal verfügbar machen“")
        case .iCloud:
            return system == .macOS ? menu("„Laden und behalten“") : menu("„Immer auf diesem Gerät behalten“")
        case .oneDrive:
            return menu("„Immer auf diesem Gerät behalten“")
        case .dropbox, .box:
            return menu("„Offline verfügbar machen“")
        case .googleDrive:
            return system == .windows
                ? explorer + "„Offlinezugriff“ › „Offline verfügbar“ – oder in Google Drive „Dateien spiegeln“ einstellen."
                : menu("„Offlinezugriff“ › „Offline verfügbar“")
        case .nextcloud, .ownCloud:
            let program = service == .nextcloud ? "Nextcloud" : "ownCloud"
            switch system {
            case .linux:
                return "Im \(program)-Programm die virtuellen Dateien für den Pool-Ordner abschalten – unter Linux lädt "
                    + "\(program) sie sonst nur auf Anforderung im eigenen Programm."
            case .macOS, .windows:
                return (system == .macOS ? finder : explorer) + "„Immer lokal verfügbar machen“ – oder im \(program)-Programm "
                    + "die virtuellen Dateien für diesen Ordner abschalten."
            }
        case .other:
            switch system {
            case .macOS:
                return "Im Finder: Rechtsklick auf den Pool-Ordner und ihn dauerhaft auf diesen Mac laden (bei den meisten "
                    + "Diensten „Immer auf diesem Gerät behalten“ oder „Offline verfügbar machen“)."
            case .windows:
                return explorer + "„Immer auf diesem Gerät behalten“."
            case .linux:
                return generalHowTo
            }
        }
    }

    /// The warning about pool files that lie only online (nothing when everything is local). `keptLocal`: the pool
    /// folder is set to stay on this machine already (`PoolFile.keptLocal`) – then the service is still loading.
    /// `afterwards`: what to do once the folder is set (the cockpit says „Danach [r] drücken.“).
    public static func warning(availability: TaskPool.PoolAvailability, poolPath: String, keptLocal: Bool? = nil,
                               afterwards: String = "Danach den Befehl wiederholen.",
                               system: HostSystem = .current) -> [String] {
        guard !availability.isComplete else { return [] }
        let service = availability.service
        let brackets = inBrackets(service, system: system)
        var heads: [String] = []
        let folders = availability.poolNotLocal ? [] : availability.notLocalFolders
        let files = availability.poolNotLocal ? 0 : max(0, availability.notLocalCount - folders.count)
        if availability.poolNotLocal {
            heads.append("Der Pool-Ordner liegt nur online\(brackets) und ist auf diesem Rechner noch nicht geladen.")
        }
        if files == 1 {
            heads.append("1 Datei im Pool liegt nur online\(brackets) und ist auf diesem Rechner noch nicht geladen.")
        } else if files > 1 {
            heads.append("\(files) Dateien im Pool liegen nur online\(brackets) und sind auf diesem Rechner noch nicht geladen.")
        }
        for folder in folders.prefix(3) {
            heads.append("\(folderPhrase(folder)) liegt nur online\(brackets).")
        }
        let loading = availability.loadingCount
        if loading > 0 {
            heads.append(loading == 1
                ? "1 Datei im Pool wird gerade geladen\(brackets) – gleich nochmal versuchen."
                : "\(loading) Dateien im Pool werden gerade geladen\(brackets) – gleich nochmal versuchen.")
        }
        guard availability.notLocalCount > 0 else { return heads }
        let one = files == 0 && folders.count + (availability.poolNotLocal ? 1 : 0) == 1
        var lines = heads
        lines.append(one
            ? "Relaybox öffnet ihn nicht, sonst bliebe rb stehen, bis der Sync-Dienst ihn geladen hat."
            : "Relaybox öffnet sie nicht, sonst bliebe rb stehen, bis der Sync-Dienst sie geladen hat.")
        lines.append("Ordner: \(ProjectArchive.displayPath(poolPath))")
        lines.append(keptLocal == true
            ? stillLoading(service, system: system)
            : howToKeepLocal(service: service, system: system) + " " + afterwards)
        return lines
    }

    /// `rb pool`: „Verfügbarkeit: alles lokal“ · „Verfügbarkeit: 12 Dateien nur online (OneDrive)“ – without a
    /// recognized service the brackets go.
    public static func availabilityLine(_ availability: TaskPool.PoolAvailability, system: HostSystem = .current) -> String {
        "Verfügbarkeit: " + availabilityWords(availability, system: system)
    }

    /// `availabilityLine` without „Verfügbarkeit: “ (for a column with that title): „alles lokal“ …
    public static func availabilityWords(_ availability: TaskPool.PoolAvailability, system: HostSystem = .current) -> String {
        let brackets = inBrackets(availability.service, system: system)
        if availability.poolNotLocal { return "Pool-Ordner nur online\(brackets)" }
        let count = availability.notLocalCount, loading = availability.loadingCount
        var parts: [String] = []
        if count > 0 {
            let folders = min(availability.notLocalFolders.count, count)
            parts.append(entriesPhrase(files: count - folders, folders: folders) + " nur online")
        }
        if loading > 0 {
            parts.append(count > 0 ? "\(loading) \(loading == 1 ? "wird" : "werden") gerade geladen"
                : (loading == 1 ? "1 Datei wird gerade geladen" : "\(loading) Dateien werden gerade geladen"))
        }
        guard !parts.isEmpty else { return "alles lokal" }
        return parts.joined(separator: ", ") + brackets
    }

    /// The cockpit's yellow status line until the next reload – nil when everything is local:
    /// „12 Dateien im Pool nur online (OneDrive) – Ordner dauerhaft auf diesen Rechner laden, dann [r]“.
    public static func cockpitLine(_ availability: TaskPool.PoolAvailability, keptLocal: Bool? = nil,
                                   system: HostSystem = .current) -> String? {
        guard !availability.isComplete else { return nil }
        let short = short(availability: availability, system: system)
        if availability.notLocalCount == 0 { return short + " – gleich nochmal mit [r] neu laden" }
        if keptLocal == true { return short + " – der Ordner bleibt schon auf diesem Rechner, in ein paar Minuten [r]" }
        return short + " – Ordner dauerhaft auf diesen Rechner laden, dann [r]"
    }

    /// The cockpit's yellow status line when the project list (`projects.conf`) or the settings (`organize.json`) lie
    /// only online: „Projektliste nur online (iCloud Drive) – Ordner dauerhaft auf diesen Rechner laden, dann [r]“.
    public static func cockpitListLine(file: String, service: OnDemandService?, system: HostSystem = .current) -> String {
        (file == "organize.json" ? "Einstellungen" : "Projektliste") + " nur online\(inBrackets(service, system: system))"
            + " – Ordner dauerhaft auf diesen Rechner laden, dann [r]"
    }

    /// The cockpit's red status line when the pool didn't answer at the start or on `r`.
    public static let cockpitNotAnswering = "Der Pool antwortet nicht – [r] versucht es noch einmal"

    /// The cockpit's help (`?`) while files lie only online: the long sentences with the service's instructions.
    public static func cockpitHelp(availability: TaskPool.PoolAvailability, poolPath: String, keptLocal: Bool? = nil,
                                   system: HostSystem = .current) -> [String] {
        warning(availability: availability, poolPath: poolPath, keptLocal: keptLocal, afterwards: "Danach [r] drücken.",
                system: system)
    }

    /// The pool folder is set to stay on this machine already – the service is still loading.
    public static func stillLoading(_ service: OnDemandService?, system: HostSystem = .current) -> String {
        "Der Pool-Ordner ist schon so eingestellt, dass er auf diesem Rechner bleibt – \(serviceName(service, system: system)) "
            + "lädt noch. In ein paar Minuten nochmal versuchen."
    }

    /// „Der Ordner „tasks“ von wetterstation“ for a folder path inside the pool.
    static func folderPhrase(_ relative: String) -> String {
        let parts = relative.split(separator: "/").map(String.init)
        if parts.count >= 3, parts[0] == "projects" { return "Der Ordner „\(parts[parts.count - 1])“ von \(parts[1])" }
        if parts.count == 2, parts[0] == "projects" { return "Der Ordner von \(parts[1])" }
        return "Der Ordner „\(parts.last ?? relative)“"
    }

    /// The short form for the cockpit and the app's notice: „12 Dateien im Pool nur online (OneDrive)“.
    public static func short(availability: TaskPool.PoolAvailability, system: HostSystem = .current) -> String {
        let brackets = inBrackets(availability.service, system: system)
        if availability.poolNotLocal { return "Pool-Ordner nur online\(brackets)" }
        let count = availability.notLocalCount
        guard count > 0 else {
            let loading = availability.loadingCount
            return loading == 1 ? "1 Datei im Pool wird geladen\(brackets)" : "\(loading) Dateien im Pool werden geladen\(brackets)"
        }
        let folders = min(availability.notLocalFolders.count, count)
        return entriesPhrase(files: count - folders, folders: folders) + " im Pool nur online\(brackets)"
    }

    /// The project list (`projects.conf`) or the settings (`organize.json`) lie only online – for `rb`.
    public static func listNotLocal(file: String, service: OnDemandService?, system: HostSystem = .current) -> [String] {
        let brackets = inBrackets(service, system: system)
        let head = file == "organize.json"
            ? "Die Einstellungen im Pool liegen nur online\(brackets) – rb kann sie nicht lesen, ohne stehen zu bleiben."
            : "Die Projektliste im Pool liegt nur online\(brackets) – rb kann sie nicht lesen, ohne stehen zu bleiben."
        return [head, howToKeepLocal(service: service, system: system)]
    }

    /// The project list lies only online – the sentence of `TaskPool.projectsProblem()` (the app).
    public static func projectListNotLocal(service: OnDemandService?, system: HostSystem = .current) -> String {
        "Die Projektliste im Pool liegt nur online\(inBrackets(service, system: system)) und ist auf "
            + "\(system == .macOS ? "diesem Mac" : "diesem Rechner") noch nicht geladen."
    }

    /// The time limit in words („5 Sekunden“).
    static var limitWords: String {
        let seconds = Int(PoolFile.defaultLimit.rounded())
        return seconds == 1 ? "1 Sekunde" : "\(seconds) Sekunden"
    }

    /// „Der Pool antwortet nicht: „projects.conf“ ließ sich in 5 Sekunden nicht lesen.“
    public static func notAnswering(file: String) -> String {
        "Der Pool antwortet nicht: „\(file)“ ließ sich in \(limitWords) nicht lesen."
    }

    /// A time limit ran out (`PoolError.timedOut`): what happened, and – as far as anything is known about where the
    /// pool lies – what helps. `location` comes from `PoolFile.location` (it answers also in a run that is `stalled`);
    /// its `mount` is the raw name of the file system and is said in words (`mountLabel`).
    public static func stalled(file: String, location: PoolLocation?, system: HostSystem = .current) -> [String] {
        let head = notAnswering(file: file) + " Relaybox überspringt die übrigen Dateien dieses Laufs."
        if let service = location?.service, isNamed(service) {
            return [head, "Der Pool liegt in \(serviceName(service, system: system)). \(howToKeepLocal(service: service, system: system))"]
        }
        if let mount = location?.mount, !mount.isEmpty {
            return [head, "Der Pool liegt auf einem verbundenen Laufwerk: \(mountLabel(mount, system: system)). Ist es erreichbar? "
                + "Für Relaybox muss der Pool-Ordner vollständig auf diesem Rechner liegen oder das Laufwerk zügig antworten."]
        }
        return [head, generalHowTo]
    }

    /// The kind of drive in words – never the raw name of the file system, never „eingehängt“ (only Linux people know
    /// the word): `smbfs`/`cifs` → „Netzlaufwerk (SMB)“, `fuse.rclone` → „verbundener Cloud-Speicher (rclone)“,
    /// anything unknown → „verbundenes Laufwerk“.
    public static func mountLabel(_ raw: String, system: HostSystem = .current) -> String {
        let low = raw.lowercased()
        switch low {
        case "smbfs", "cifs", "smb3", "smb2": return "Netzlaufwerk (SMB)"
        case "nfs", "nfs4": return "Netzlaufwerk (NFS)"
        case "webdav", "davfs": return "Netzlaufwerk (WebDAV)"
        case "afpfs": return "Netzlaufwerk (AFP)"
        case PoolFile.windowsRemoteDrive.lowercased(): return "Netzlaufwerk"
        default: break
        }
        if low.hasPrefix("fuse."), raw.count > 5 {
            return "verbundener Cloud-Speicher (\(raw.dropFirst(5)))"
        }
        return "verbundenes Laufwerk"
    }

    /// The line under the pool path in `rb pool` (nil: nothing known – an ordinary local folder):
    /// „Sync-Dienst: OneDrive – lädt Dateien bei Bedarf. <Anleitung>“, „Sync-Dienst: kDrive Lite Sync – der Pool-Ordner
    /// bleibt auf diesem Rechner.“ or „Laufwerk: verbundener Cloud-Speicher (rclone) – antwortet es nicht, meldet rb das
    /// nach 5 Sekunden.“
    public static func locationLine(_ location: PoolLocation, system: HostSystem = .current) -> String? {
        if let service = location.service, isNamed(service) {
            let name = serviceName(service, system: system)
            switch location.onDemand {
            case true?: return "Sync-Dienst: \(name) – lädt Dateien bei Bedarf. \(howToKeepLocal(service: service, system: system))"
            case false?: return "Sync-Dienst: \(name) – der Pool-Ordner bleibt auf diesem Rechner."
            case nil: return "Sync-Dienst: \(name) – kann Dateien bei Bedarf laden. \(howToKeepLocal(service: service, system: system))"
            }
        }
        if let mount = location.mount, !mount.isEmpty {
            return "Laufwerk: \(mountLabel(mount, system: system)) – antwortet es nicht, meldet rb das nach \(limitWords)."
        }
        return nil
    }

    /// `rb pool --details`: the kind of drive with the raw name of the file system – nil for an ordinary local drive.
    public static func mountDetailLine(_ location: PoolLocation, system: HostSystem = .current) -> String? {
        guard let mount = location.mount, !mount.isEmpty else { return nil }
        return "Laufwerk: \(mountLabel(mount, system: system)) · Dateisystem \(mount)"
    }

    /// The app's settings, under the pool path – nil when nothing is known. A service: how the folder stays on this
    /// Mac; a network or cloud drive: what happens when it doesn't answer.
    public static func settingsLine(_ location: PoolLocation, system: HostSystem = .current) -> String? {
        if let service = location.service, isNamed(service) {
            if location.onDemand == false {
                return "Dieser Ordner gehört zu \(serviceName(service, system: system)) und bleibt auf diesem Mac."
            }
            return "Dieser Ordner gehört zu \(serviceName(service, system: system)). Damit Relaybox alle Vorhaben sieht: "
                + howToKeepLocal(service: service, system: system)
        }
        if let mount = location.mount, !mount.isEmpty {
            return "Dieser Ordner liegt auf einem verbundenen Laufwerk: \(mountLabel(mount, system: system)). Antwortet es "
                + "nicht, meldet Relaybox das nach \(limitWords)."
        }
        return nil
    }

    // MARK: The Mac app

    /// The app's yellow notice at the top of the main window while files lie only online (nil: none – also when
    /// files are only being loaded right now): a title and the sentence under it.
    /// „12 Dateien im Pool liegen nur online“ · „OneDrive hat sie auf diesem Mac noch nicht geladen. …“
    public static func appNotice(availability: TaskPool.PoolAvailability, keptLocal: Bool? = nil,
                                 system: HostSystem = .current) -> (title: String, detail: String)? {
        let count = availability.notLocalCount
        guard count > 0 || availability.poolNotLocal else { return nil }
        let service = availability.service
        let place = system == .macOS ? "diesem Mac" : "diesem Rechner"
        // counted as `rb` counts (`availabilityWords`): folders apart from files – „2 Ordner“, never „2 Dateien“
        let folders = min(availability.notLocalFolders.count, count)
        let entries = entriesPhrase(files: count - folders, folders: folders)
        let title = availability.poolNotLocal ? "Der Pool-Ordner liegt nur online"
            : entries + " im Pool " + (count == 1 ? "liegt" : "liegen") + " nur online"
        if keptLocal == true {
            return (title, "Der Pool-Ordner ist schon so eingestellt, dass er auf \(place) bleibt – "
                + "\(serviceName(service, system: system)) lädt noch.")
        }
        let who = isNamed(service) ? serviceName(service, system: system) : "Der Sync-Dienst"
        return (title, "\(who) hat \(availability.poolNotLocal ? "ihn" : "sie") auf \(place) noch nicht geladen. "
            + "Relaybox zeigt \(availability.poolNotLocal ? "die Vorhaben" : "sie") erst, wenn der Pool-Ordner dauerhaft auf \(place) liegt.")
    }

    /// The app's notice when a time limit ran out: „Der Pool antwortet nicht“ and what helps – as far as anything is
    /// known about where the pool lies (the second line of `stalled`, in the app's words).
    public static func appNotAnswering(location: PoolLocation?, system: HostSystem = .current) -> (title: String, detail: String) {
        let place = system == .macOS ? "diesem Mac" : "diesem Rechner"
        let head = "Der Sync-Ordner hat \(limitWords) lang nicht geantwortet."
        if let service = location?.service, isNamed(service) {
            return ("Der Pool antwortet nicht",
                    "\(head) Der Pool liegt in \(serviceName(service, system: system)). \(howToKeepLocal(service: service, system: system))")
        }
        if let mount = location?.mount, !mount.isEmpty {
            return ("Der Pool antwortet nicht", "\(head) Der Pool liegt auf einem verbundenen Laufwerk: "
                + "\(mountLabel(mount, system: system)). Ist es erreichbar?")
        }
        return ("Der Pool antwortet nicht",
                "\(head) Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf \(place) liegt.")
    }

    /// Settings › Pool, right after choosing a folder in which files lie only online.
    public static func chosenFolderNotLocal(service: OnDemandService?, system: HostSystem = .current) -> String {
        "In diesem Ordner liegen Dateien nur online. \(howToKeepLocal(service: service, system: system)) Sonst fehlen Vorhaben."
    }

    /// Settings › Pool: the chosen folder didn't answer in time (nothing was changed).
    public static let chosenFolderNotAnswering = "Dieser Ordner antwortet nicht – ist das Laufwerk erreichbar?"

    /// An attachment the sync service keeps only online (the app doesn't open it).
    public static let attachmentNotLocal = "Der Anhang liegt nur online."

    /// An attachment that hasn't arrived on this machine yet.
    public static let attachmentMissing = "Die Datei ist auf diesem Mac noch nicht angekommen."

    /// An attachment that couldn't be looked at (the pool didn't answer, no rights …) – never „not arrived“.
    public static func attachmentProblem(_ error: Error, file: String) -> String {
        switch error as? TaskPool.PoolError {
        case .timedOut?:
            return notAnswering(file: file)
        case .notLocal?:
            return attachmentNotLocal
        case .unreadable(_, let reason)?:
            return "Der Anhang lässt sich gerade nicht ansehen (\(reason))."
        default:
            return "Der Anhang lässt sich gerade nicht ansehen."
        }
    }

    /// Moving the pool is refused while files lie only online.
    public static func moveRefused(count: Int, service: OnDemandService?, system: HostSystem = .current) -> String {
        "Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – \(countPhrase(count, service, system))."
    }

    /// Taking over an older pool is refused while files in it lie only online.
    public static func importRefused(count: Int, service: OnDemandService?, system: HostSystem = .current) -> String {
        "Übernehmen geht erst, wenn der ganze alte Pool auf diesem Rechner liegt – \(countPhrase(count, service, system))."
    }

    private static func countPhrase(_ count: Int, _ service: OnDemandService?, _ system: HostSystem) -> String {
        let brackets = inBrackets(service, system: system)
        return count == 1 ? "1 Datei ist nur online\(brackets)" : "\(count) Dateien sind nur online\(brackets)"
    }

    /// `PoolError.notLocal`: „„V-3.json“ liegt nur online (OneDrive) und ist auf diesem Rechner noch nicht geladen – es
    /// wurde nichts geändert.“
    public static func notLocalError(file: String, service: OnDemandService?, system: HostSystem = .current) -> String {
        "„\(file)“ liegt nur online\(inBrackets(service, system: system)) und ist auf diesem Rechner noch nicht geladen – "
            + "es wurde nichts geändert."
    }

    /// `rb show V-3` & Co. when no item fits: plain „nicht gefunden“ only when every item file could be read – else
    /// why it may be among those that couldn't (and, for files that lie only online, how to keep the folder local).
    public static func itemNotFound(ref: String, unread: TaskPool.UnreadItems, system: HostSystem = .current) -> [String] {
        guard !unread.isEmpty else { return ["Vorhaben „\(ref)“ nicht gefunden."] }
        let brackets = inBrackets(unread.service, system: system)
        var reasons: [String] = []
        if unread.notLocalFolders > 0 { reasons.append("ein Ordner mit Vorhaben liegt nur online\(brackets)") }
        if unread.unreadableFolders > 0 { reasons.append("ein Ordner mit Vorhaben ist nicht lesbar") }
        if unread.notLocal > 0 {
            reasons.append(unread.notLocal == 1 ? "1 Vorhaben liegt nur online\(brackets)"
                : "\(unread.notLocal) Vorhaben liegen nur online\(brackets)")
        }
        if unread.unreadable > 0 {
            reasons.append(unread.unreadable == 1 ? "1 Vorhaben ist nicht lesbar" : "\(unread.unreadable) Vorhaben sind nicht lesbar")
        }
        var lines = ["„\(ref)“ ließ sich nicht finden – \(reasons.joined(separator: ", ")); es kann darunter sein."]
        if unread.notLocal + unread.notLocalFolders > 0 { lines.append(howToKeepLocal(service: unread.service, system: system)) }
        return lines
    }

    /// `PoolError.timedOut`.
    public static func timedOutError(file: String) -> String {
        "„\(file)“ ließ sich in \(limitWords) nicht lesen – es wurde nichts geändert."
    }

    // MARK: `rb pool laden`

    /// One line of what `rb pool laden` says: `ok` (✓), `info` (•) or `error` (✗, exit 1).
    public struct FetchLine: Equatable, Sendable {
        public enum Kind: Sendable { case ok, info, error }
        public var kind: Kind
        public var text: String
        public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    }

    /// Nothing lies only online.
    public static let fetchNothing = "Im Pool liegt alles lokal."

    /// Before the first child: „12 Dateien liegen nur online (kDrive Lite Sync) – rb lässt sie einmal laden …“
    /// `count`: every entry to load, `folders` of them folders.
    public static func fetchStart(count: Int, folders: Int = 0, service: OnDemandService?,
                                  system: HostSystem = .current) -> String {
        let folders = min(max(0, folders), count)
        let one = count == 1
        return entriesPhrase(files: count - folders, folders: folders) + (one ? " liegt" : " liegen")
            + " nur online\(inBrackets(service, system: system))"
            + " – rb lässt \(one && folders == 1 ? "ihn" : "sie") einmal laden …"
    }

    /// „3 Dateien“, „1 Ordner“, „2 Dateien und 1 Ordner“.
    static func entriesPhrase(files: Int, folders: Int) -> String {
        var parts: [String] = []
        if files > 0 || folders == 0 { parts.append(files == 1 ? "1 Datei" : "\(files) Dateien") }
        if folders > 0 { parts.append("\(folders) Ordner") }
        return parts.joined(separator: " und ")
    }

    /// While the children run: „3 von 12 geladen …“
    public static func fetchProgress(done: Int, total: Int) -> String {
        "\(done) von \(total) geladen …"
    }

    /// Nothing lies recognizably only online, but the pool doesn't answer: what `rb pool laden` can't do, and the
    /// second line of the time-limit message (`stalled`).
    public static func fetchNotAnswering(location: PoolLocation?, system: HostSystem = .current) -> [String] {
        let help = stalled(file: "", location: location, system: system).dropFirst()
        return ["rb pool laden kann hier nichts anstoßen – der Pool antwortet nicht."] + help
    }

    /// The service at the start of a sentence: „OneDrive“, „Der Sync-Dienst“.
    private static func serviceAtStart(_ service: OnDemandService?, system: HostSystem) -> String {
        isNamed(service) ? serviceName(service, system: system) : "Der Sync-Dienst"
    }

    /// The lines at the end of `rb pool laden` (`service`: the one most entries belong to). Exit 1 when one is `error`.
    public static func fetchSummary(_ report: PoolFile.FetchReport, service: OnDemandService?,
                                    system: HostSystem = .current) -> [FetchLine] {
        var lines: [FetchLine] = []
        let keep = howToKeepLocal(service: service, system: system)
        if let problem = report.problem, let file = report.failedLabel {
            if report.loaded + report.started > 0 {
                lines.append(FetchLine(.info, fetchProgress(done: report.loaded + report.started, total: report.total)))
            }
            switch problem {
            case .timedOut:
                lines.append(FetchLine(.error, "\(serviceAtStart(report.failedService, system: system)) hat „\(file)“ nicht "
                    + "geladen – läuft das Sync-Programm?"))
            case .failed(let reason):
                lines.append(FetchLine(.error, "„\(file)“ ließ sich nicht laden" + (reason.isEmpty ? "." : ": \(reason)")))
            case .noProgram:
                lines.append(FetchLine(.error, "„\(file)“ lässt sich hier nicht von außen laden – es fehlt ein Programm zum Lesen."))
            }
            lines.append(FetchLine(.info, keep))
            return lines
        }
        if report.started > 0 {
            lines.append(FetchLine(.info, "Das Laden ist angestoßen – in ein paar Sekunden nochmal: rb status"))
        }
        if report.loaded > 0 {
            let folders = min(report.folders, report.loaded)
            let files = entriesPhrase(files: report.loaded - folders, folders: folders)
            lines.append(FetchLine(.ok, "\(files) geladen. Damit es so bleibt: \(keep)"))
        } else if report.started > 0 {
            lines.append(FetchLine(.info, "Damit es so bleibt: \(keep)"))
        }
        if report.folders > 0 {
            lines.append(FetchLine(.info, "In den geladenen Ordnern kann noch mehr nur online liegen – dann rb pool laden noch einmal."))
        }
        if report.placeholders > 0 {
            let placeholderService = report.placeholderService ?? .nextcloud
            let program = placeholderService == .ownCloud ? "ownCloud" : "Nextcloud"
            lines.append(FetchLine(.error, "\(program) lädt virtuelle Dateien nur über das \(program)-Programm. "
                + howToKeepLocal(service: placeholderService, system: system)))
        }
        return lines
    }

    /// `PoolError.writeUnclear`: saving started, but the pool didn't answer in time.
    public static func writeUnclearError(file: String) -> String {
        let seconds = Int(PoolFile.writeLimit.rounded())
        return "„\(file)“: Der Pool hat beim Speichern \(seconds) Sekunden lang nicht geantwortet. Ob gespeichert wurde, ist "
            + "offen – bitte nach dem nächsten „Neu einlesen“ nachsehen."
    }
}
