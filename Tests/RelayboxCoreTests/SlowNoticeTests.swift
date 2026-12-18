import Foundation
import XCTest
@testable import RelayboxCore

final class SlowNoticeTests: XCTestCase {
    /// Collects the seconds `emit` got (calls come from a background queue).
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var seconds: [Int] = []
        func add(_ s: Int) { lock.lock(); seconds.append(s); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return seconds }
    }

    func testEmitsRepeatedlyWithGrowingSecondsUntilStopped() {
        let calls = Calls()
        let notice = SlowNotice(after: 0.05, every: 0.05) { calls.add($0) }
        let deadline = Date().addingTimeInterval(0.5)
        while calls.all.count < 2, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        notice.stop()
        let seen = calls.all
        XCTAssertGreaterThanOrEqual(seen.count, 2, "\(seen)")
        // whole seconds: within half a second they can't grow on every call, but they never go back
        XCTAssertEqual(seen, seen.sorted())
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(calls.all.count, seen.count, "kein Aufruf nach stop()")
        notice.stop()  // a second stop changes nothing
    }

    func testSecondsCountFromTheStart() {
        let calls = Calls()
        let notice = SlowNotice(after: 1.2, every: 10) { calls.add($0) }
        let deadline = Date().addingTimeInterval(3)
        while calls.all.isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        notice.stop()
        XCTAssertEqual(calls.all.count, 1)
        XCTAssertTrue((1...2).contains(calls.all.first ?? 0), "\(calls.all)")  // 1.2 s, a busy machine a little later
    }

    func testImmediateStopSaysNothing() {
        let calls = Calls()
        let notice = SlowNotice(after: 0.05, every: 0.05) { calls.add($0) }
        notice.stop()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(calls.all, [])
    }

    func testPoolLoadWords() {
        XCTAssertTrue(PoolLoadNotice.first.hasPrefix("Lese den Pool … "))
        XCTAssertTrue(PoolLoadNotice.first.contains("Sync-Ordner"))
        XCTAssertEqual(PoolLoadNotice.later(seconds: 12), "… lese weiter (12 s)")
        XCTAssertTrue(PoolLoadNotice.statusLine(seconds: 22).hasPrefix("Lese den Pool (22 s) … "))
    }

    // MARK: PoolPresenceNotice

    private static let allServices: [OnDemandService] = [
        .kDrive, .iCloud, .oneDrive, .dropbox, .googleDrive, .box, .nextcloud, .ownCloud,
        .other(name: "ProtonDrive"), .other(name: nil),
    ]
    /// Words that name a service – no sentence for one service may name another.
    private static let serviceWords: [(OnDemandService, String)] = [
        (.kDrive, "kDrive"), (.iCloud, "iCloud"), (.oneDrive, "OneDrive"), (.dropbox, "Dropbox"), (.googleDrive, "Google"),
        (.box, "Box"), (.nextcloud, "Nextcloud"), (.ownCloud, "ownCloud"), (.other(name: "ProtonDrive"), "ProtonDrive"),
    ]

    private func availability(notLocal: Int = 0, loading: Int = 0, service: OnDemandService? = nil, folders: [String] = [],
                              poolNotLocal: Bool = false) -> TaskPool.PoolAvailability {
        var a = TaskPool.PoolAvailability()
        a.notLocalCount = notLocal
        a.loadingCount = loading
        a.service = service
        a.notLocalFolders = folders
        a.poolNotLocal = poolNotLocal
        return a
    }

    func testServiceNames() {
        XCTAssertEqual(PoolPresenceNotice.serviceName(.kDrive, system: .macOS), "kDrive Lite Sync")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.kDrive, system: .windows), "kDrive")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.iCloud), "iCloud Drive")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.googleDrive), "Google Drive")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.nextcloud), "Nextcloud (virtuelle Dateien)")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.ownCloud), "ownCloud (virtuelle Dateien)")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.other(name: "ProtonDrive")), "ProtonDrive")
        XCTAssertEqual(PoolPresenceNotice.serviceName(.other(name: nil)), "der Sync-Dienst")
        XCTAssertEqual(PoolPresenceNotice.serviceName(nil), "der Sync-Dienst")
    }

    func testEveryServiceOnEverySystemHasItsOwnSentence() {
        for service in Self.allServices {
            for system in HostSystem.allCases {
                let text = PoolPresenceNotice.howToKeepLocal(service: service, system: system)
                XCTAssertFalse(text.isEmpty, "\(service) \(system)")
                XCTAssertTrue(text.hasSuffix("."), "\(service) \(system): a whole sentence")
                if system == .macOS { XCTAssertTrue(text.contains("Finder"), "\(service) macOS: \(text)") }
                if system == .windows { XCTAssertTrue(text.contains("Explorer"), "\(service) Windows: \(text)") }
                if system == .linux { XCTAssertFalse(text.contains("Finder") || text.contains("Explorer"), "\(service) Linux: \(text)") }
                for (other, word) in Self.serviceWords where other != service {
                    XCTAssertFalse(text.contains(word), "\(service) \(system) names \(word): \(text)")
                }
            }
        }
    }

    func testMenuWordsPerService() {
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .kDrive, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .kDrive, system: .windows),
                       "Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .iCloud, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › „Laden und behalten“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .iCloud, system: .windows),
                       "Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .oneDrive, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .dropbox, system: .windows),
                       "Im Explorer: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .googleDrive, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › „Offlinezugriff“ › „Offline verfügbar“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .googleDrive, system: .windows),
                       "Im Explorer: Rechtsklick auf den Pool-Ordner › „Offlinezugriff“ › „Offline verfügbar“ – oder in Google Drive „Dateien spiegeln“ einstellen.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .box, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .nextcloud, system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer lokal verfügbar machen“ – oder im Nextcloud-Programm die virtuellen Dateien für diesen Ordner abschalten.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .ownCloud, system: .linux),
                       "Im ownCloud-Programm die virtuellen Dateien für den Pool-Ordner abschalten – unter Linux lädt ownCloud sie sonst nur auf Anforderung im eigenen Programm.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .other(name: nil), system: .macOS),
                       "Im Finder: Rechtsklick auf den Pool-Ordner und ihn dauerhaft auf diesen Mac laden (bei den meisten Diensten „Immer auf diesem Gerät behalten“ oder „Offline verfügbar machen“).")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .other(name: "ProtonDrive"), system: .windows),
                       "Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.")
        XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: .other(name: nil), system: .linux), PoolPresenceNotice.generalHowTo)
        for system in HostSystem.allCases {
            XCTAssertEqual(PoolPresenceNotice.howToKeepLocal(service: nil, system: system),
                           "Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.")
        }
    }

    /// README › „Pool-Ordner immer lokal halten“ shows the menu words of every service as a table (Dienst · macOS ·
    /// Windows) – word for word what `howToKeepLocal` says, so a changed sentence can't leave the README behind.
    func testReadmeTableMatchesTheMenuWords() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: repo.appendingPathComponent("README.md"), encoding: .utf8)
        let rows: [(String, OnDemandService)] = [
            ("kDrive", .kDrive), ("iCloud Drive", .iCloud), ("OneDrive", .oneDrive), ("Dropbox", .dropbox),
            ("Google Drive", .googleDrive), ("Box", .box), ("Nextcloud", .nextcloud), ("ownCloud", .ownCloud),
            ("anderer Dienst mit Platzhaltern", .other(name: nil)),
        ]
        let lines = readme.components(separatedBy: "\n")
        for (label, service) in rows {
            guard let row = lines.first(where: { $0.hasPrefix("| \(label) |") }) else {
                XCTFail("README: keine Tabellenzeile für \(label)"); continue
            }
            let cells = row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            XCTAssertEqual(cells.count, 3, row)
            guard cells.count == 3 else { continue }
            XCTAssertEqual(cells[1], PoolPresenceNotice.howToKeepLocal(service: service, system: .macOS), "\(label) macOS")
            XCTAssertEqual(cells[2], PoolPresenceNotice.howToKeepLocal(service: service, system: .windows), "\(label) Windows")
        }
        XCTAssertTrue(readme.contains(PoolPresenceNotice.howToKeepLocal(service: .nextcloud, system: .linux)), "Nextcloud unter Linux")
        XCTAssertTrue(readme.contains(PoolPresenceNotice.generalHowTo), "anderer Dienst")
    }

    func testWarningForManyFilesOfOneService() {
        let pool = RelayboxPaths.home + "/Library/CloudStorage/OneDrive-Privat/Relaybox-Pool"
        let lines = PoolPresenceNotice.warning(availability: availability(notLocal: 12, service: .oneDrive), poolPath: pool, system: .macOS)
        // the folder is shown the way this system writes paths
        #if os(Windows)
        let folder = "~\\Library\\CloudStorage\\OneDrive-Privat\\Relaybox-Pool"
        #else
        let folder = "~/Library/CloudStorage/OneDrive-Privat/Relaybox-Pool"
        #endif
        XCTAssertEqual(lines, [
            "12 Dateien im Pool liegen nur online (OneDrive) und sind auf diesem Rechner noch nicht geladen.",
            "Relaybox öffnet sie nicht, sonst bliebe rb stehen, bis der Sync-Dienst sie geladen hat.",
            "Ordner: \(folder)",
            "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. Danach den Befehl wiederholen.",
        ])
        XCTAssertEqual(PoolPresenceNotice.short(availability: availability(notLocal: 12, service: .oneDrive)),
                       "12 Dateien im Pool nur online (OneDrive)")
    }

    func testWarningForOneFileLoadingFolderAndUnknownService() {
        let one = PoolPresenceNotice.warning(availability: availability(notLocal: 1, service: .dropbox), poolPath: "/pool", system: .macOS)
        XCTAssertEqual(one.first, "1 Datei im Pool liegt nur online (Dropbox) und ist auf diesem Rechner noch nicht geladen.")
        XCTAssertEqual(PoolPresenceNotice.short(availability: availability(notLocal: 1, service: .dropbox)), "1 Datei im Pool nur online (Dropbox)")

        let loading = PoolPresenceNotice.warning(availability: availability(loading: 3, service: .iCloud), poolPath: "/pool", system: .macOS)
        XCTAssertEqual(loading, ["3 Dateien im Pool werden gerade geladen (iCloud Drive) – gleich nochmal versuchen."])

        let folder = PoolPresenceNotice.warning(
            availability: availability(notLocal: 1, service: .googleDrive, folders: ["projects/wetterstation/tasks"]),
            poolPath: "/pool", system: .macOS)
        XCTAssertEqual(folder.first, "Der Ordner „tasks“ von wetterstation liegt nur online (Google Drive).")
        XCTAssertEqual(folder[1], "Relaybox öffnet ihn nicht, sonst bliebe rb stehen, bis der Sync-Dienst ihn geladen hat.")

        let unknown = PoolPresenceNotice.warning(availability: availability(notLocal: 12, service: .other(name: nil)),
                                                 poolPath: "/pool", system: .linux)
        XCTAssertEqual(unknown.first, "12 Dateien im Pool liegen nur online und sind auf diesem Rechner noch nicht geladen.")
        XCTAssertEqual(unknown.last, PoolPresenceNotice.generalHowTo + " Danach den Befehl wiederholen.")
        XCTAssertEqual(PoolPresenceNotice.short(availability: availability(notLocal: 2, service: nil)), "2 Dateien im Pool nur online")

        let whole = PoolPresenceNotice.warning(availability: availability(notLocal: 1, service: .iCloud, poolNotLocal: true),
                                               poolPath: "/pool", system: .macOS)
        XCTAssertEqual(whole.first, "Der Pool-Ordner liegt nur online (iCloud Drive) und ist auf diesem Rechner noch nicht geladen.")
        XCTAssertEqual(whole.last, "Im Finder: Rechtsklick auf den Pool-Ordner › „Laden und behalten“. Danach den Befehl wiederholen.")

        XCTAssertEqual(PoolPresenceNotice.warning(availability: availability(), poolPath: "/pool"), [])
    }

    func testWarningWhenTheFolderIsSetToStayLocalAlready() {
        let lines = PoolPresenceNotice.warning(availability: availability(notLocal: 4, service: .kDrive), poolPath: "/pool",
                                               keptLocal: true, system: .macOS)
        XCTAssertEqual(lines.last, "Der Pool-Ordner ist schon so eingestellt, dass er auf diesem Rechner bleibt – kDrive Lite Sync lädt noch. In ein paar Minuten nochmal versuchen.")
        XCTAssertFalse(lines.contains { $0.contains("Finder") })
    }

    func testProjectListAndSettingsThatLieOnlyOnline() {
        XCTAssertEqual(PoolPresenceNotice.listNotLocal(file: "projects.conf", service: .oneDrive, system: .windows), [
            "Die Projektliste im Pool liegt nur online (OneDrive) – rb kann sie nicht lesen, ohne stehen zu bleiben.",
            "Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.",
        ])
        XCTAssertEqual(PoolPresenceNotice.listNotLocal(file: "organize.json", service: nil, system: .linux).first,
                       "Die Einstellungen im Pool liegen nur online – rb kann sie nicht lesen, ohne stehen zu bleiben.")
        XCTAssertEqual(PoolPresenceNotice.projectListNotLocal(service: .iCloud, system: .macOS),
                       "Die Projektliste im Pool liegt nur online (iCloud Drive) und ist auf diesem Mac noch nicht geladen.")
        XCTAssertEqual(PoolPresenceNotice.projectListNotLocal(service: .nextcloud, system: .linux),
                       "Die Projektliste im Pool liegt nur online (Nextcloud (virtuelle Dateien)) und ist auf diesem Rechner noch nicht geladen.")
    }

    func testThreeVersionsOfThePoolDoesntAnswer() {
        let head = "Der Pool antwortet nicht: „projects.conf“ ließ sich in 5 Sekunden nicht lesen. Relaybox überspringt die übrigen Dateien dieses Laufs."
        XCTAssertEqual(PoolPresenceNotice.stalled(file: "projects.conf", location: PoolLocation(service: .oneDrive), system: .macOS), [
            head, "Der Pool liegt in OneDrive. Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.",
        ])
        XCTAssertEqual(PoolPresenceNotice.stalled(file: "projects.conf", location: PoolLocation(mount: "cifs"), system: .linux), [
            head, "Der Pool liegt auf einem verbundenen Laufwerk: Netzlaufwerk (SMB). Ist es erreichbar? Für Relaybox muss der Pool-Ordner vollständig auf diesem Rechner liegen oder das Laufwerk zügig antworten.",
        ])
        for location in [nil, PoolLocation(), PoolLocation(service: .other(name: nil))] {
            XCTAssertEqual(PoolPresenceNotice.stalled(file: "projects.conf", location: location), [
                head, "Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.",
            ])
        }
        for text in PoolPresenceNotice.stalled(file: "x", location: PoolLocation(mount: "nfs4")) {
            XCTAssertFalse(text.contains("eingehängt"))
            XCTAssertFalse(text.contains("nfs4"), "the raw name only in `rb pool --details`")
        }
    }

    func testErrorTextsMoveAndImport() {
        XCTAssertEqual(TaskPool.PoolError.notLocal("V-3.json", .oneDrive).localizedDescription,
                       "„V-3.json“ liegt nur online (OneDrive) und ist auf diesem Rechner noch nicht geladen – es wurde nichts geändert.")
        XCTAssertEqual(TaskPool.PoolError.notLocal("V-3.json", .other(name: nil)).localizedDescription,
                       "„V-3.json“ liegt nur online und ist auf diesem Rechner noch nicht geladen – es wurde nichts geändert.")
        XCTAssertEqual(TaskPool.PoolError.timedOut("organize.json").localizedDescription,
                       "„organize.json“ ließ sich in 5 Sekunden nicht lesen – es wurde nichts geändert.")
        XCTAssertEqual(PoolPresenceNotice.moveRefused(count: 12, service: .box),
                       "Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – 12 Dateien sind nur online (Box).")
        XCTAssertEqual(PoolPresenceNotice.moveRefused(count: 1, service: .other(name: nil)),
                       "Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – 1 Datei ist nur online.")
        XCTAssertEqual(PoolPresenceNotice.importRefused(count: 2, service: .iCloud),
                       "Übernehmen geht erst, wenn der ganze alte Pool auf diesem Rechner liegt – 2 Dateien sind nur online (iCloud Drive).")
    }

    func testAvailabilityLineForRbPool() {
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability()), "Verfügbarkeit: alles lokal")
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability(notLocal: 12, service: .oneDrive)),
                       "Verfügbarkeit: 12 Dateien nur online (OneDrive)")
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability(notLocal: 1, service: .other(name: nil))),
                       "Verfügbarkeit: 1 Datei nur online")
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability(loading: 3, service: .iCloud)),
                       "Verfügbarkeit: 3 Dateien werden gerade geladen (iCloud Drive)")
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability(notLocal: 2, loading: 1, service: .dropbox)),
                       "Verfügbarkeit: 2 Dateien nur online, 1 wird gerade geladen (Dropbox)")
        XCTAssertEqual(PoolPresenceNotice.availabilityLine(availability(notLocal: 1, service: .box, poolNotLocal: true)),
                       "Verfügbarkeit: Pool-Ordner nur online (Box)")
    }

    func testCockpitLineAndHelp() {
        XCTAssertNil(PoolPresenceNotice.cockpitLine(availability()))
        XCTAssertEqual(PoolPresenceNotice.cockpitLine(availability(notLocal: 12, service: .oneDrive)),
                       "12 Dateien im Pool nur online (OneDrive) – Ordner dauerhaft auf diesen Rechner laden, dann [r]")
        XCTAssertEqual(PoolPresenceNotice.cockpitLine(availability(notLocal: 2, service: nil)),
                       "2 Dateien im Pool nur online – Ordner dauerhaft auf diesen Rechner laden, dann [r]")
        XCTAssertTrue(PoolPresenceNotice.cockpitLine(availability(loading: 1, service: .iCloud))?.hasSuffix("[r] neu laden") == true)
        XCTAssertTrue(PoolPresenceNotice.cockpitLine(availability(notLocal: 2, service: .kDrive), keptLocal: true)?
            .contains("in ein paar Minuten [r]") == true)
        let help = PoolPresenceNotice.cockpitHelp(availability: availability(notLocal: 12, service: .oneDrive), poolPath: "/pool",
                                                  system: .macOS)
        XCTAssertEqual(help.first, "12 Dateien im Pool liegen nur online (OneDrive) und sind auf diesem Rechner noch nicht geladen.")
        XCTAssertEqual(help.last, "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. Danach [r] drücken.")
        XCTAssertTrue(PoolPresenceNotice.cockpitNotAnswering.contains("[r]"))
        XCTAssertEqual(PoolPresenceNotice.cockpitListLine(file: "projects.conf", service: .iCloud),
                       "Projektliste nur online (iCloud Drive) – Ordner dauerhaft auf diesen Rechner laden, dann [r]")
        XCTAssertEqual(PoolPresenceNotice.cockpitListLine(file: "organize.json", service: .other(name: nil)),
                       "Einstellungen nur online – Ordner dauerhaft auf diesen Rechner laden, dann [r]")
    }

    func testAppNoticeForFilesThatLieOnlyOnline() {
        XCTAssertNil(PoolPresenceNotice.appNotice(availability: availability()))
        XCTAssertNil(PoolPresenceNotice.appNotice(availability: availability(loading: 2, service: .iCloud)), "only while loading: no notice")
        let many = PoolPresenceNotice.appNotice(availability: availability(notLocal: 12, service: .oneDrive), system: .macOS)
        XCTAssertEqual(many?.title, "12 Dateien im Pool liegen nur online")
        XCTAssertEqual(many?.detail, "OneDrive hat sie auf diesem Mac noch nicht geladen. Relaybox zeigt sie erst, wenn der Pool-Ordner dauerhaft auf diesem Mac liegt.")
        let one = PoolPresenceNotice.appNotice(availability: availability(notLocal: 1, service: .other(name: nil)), system: .macOS)
        XCTAssertEqual(one?.title, "1 Datei im Pool liegt nur online")
        XCTAssertEqual(one?.detail, "Der Sync-Dienst hat sie auf diesem Mac noch nicht geladen. Relaybox zeigt sie erst, wenn der Pool-Ordner dauerhaft auf diesem Mac liegt.")
        let kept = PoolPresenceNotice.appNotice(availability: availability(notLocal: 3, service: .kDrive), keptLocal: true, system: .macOS)
        XCTAssertEqual(kept?.detail, "Der Pool-Ordner ist schon so eingestellt, dass er auf diesem Mac bleibt – kDrive Lite Sync lädt noch.")
        // folders counted apart, as `rb` does („2 Ordner nur online“ there, never „2 Dateien“ here)
        let folders = availability(notLocal: 2, service: .iCloud, folders: ["projects/a/tasks", "projects/b/tasks"])
        XCTAssertEqual(PoolPresenceNotice.appNotice(availability: folders, system: .macOS)?.title, "2 Ordner im Pool liegen nur online")
        XCTAssertEqual(PoolPresenceNotice.availabilityWords(folders, system: .macOS), "2 Ordner nur online (iCloud Drive)")
        let oneFolder = availability(notLocal: 1, service: .iCloud, folders: ["inbox"])
        XCTAssertEqual(PoolPresenceNotice.appNotice(availability: oneFolder, system: .macOS)?.title, "1 Ordner im Pool liegt nur online")
        let mixed = availability(notLocal: 4, service: .iCloud, folders: ["projects/a"])
        XCTAssertEqual(PoolPresenceNotice.appNotice(availability: mixed, system: .macOS)?.title, "3 Dateien und 1 Ordner im Pool liegen nur online")
        XCTAssertEqual(PoolPresenceNotice.availabilityWords(mixed, system: .macOS), "3 Dateien und 1 Ordner nur online (iCloud Drive)")
        let whole = PoolPresenceNotice.appNotice(availability: availability(notLocal: 1, service: .iCloud, poolNotLocal: true), system: .macOS)
        XCTAssertEqual(whole?.title, "Der Pool-Ordner liegt nur online")
        XCTAssertTrue(whole?.detail.hasPrefix("iCloud Drive hat ihn auf diesem Mac noch nicht geladen.") == true)
    }

    func testAppNoticeWhenThePoolDoesntAnswer() {
        let none = PoolPresenceNotice.appNotAnswering(location: nil, system: .macOS)
        XCTAssertEqual(none.title, "Der Pool antwortet nicht")
        XCTAssertEqual(none.detail, "Der Sync-Ordner hat 5 Sekunden lang nicht geantwortet. Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Mac liegt.")
        XCTAssertEqual(PoolPresenceNotice.appNotAnswering(location: PoolLocation(service: .dropbox), system: .macOS).detail,
                       "Der Sync-Ordner hat 5 Sekunden lang nicht geantwortet. Der Pool liegt in Dropbox. Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“.")
        let drive = PoolPresenceNotice.appNotAnswering(location: PoolLocation(mount: "smbfs"), system: .macOS).detail
        XCTAssertTrue(drive.hasSuffix("Der Pool liegt auf einem verbundenen Laufwerk: Netzlaufwerk (SMB). Ist es erreichbar?"), drive)
        XCTAssertEqual(PoolPresenceNotice.chosenFolderNotLocal(service: .oneDrive, system: .macOS),
                       "In diesem Ordner liegen Dateien nur online. Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“. Sonst fehlen Vorhaben.")
    }

    func testNewPoolLoadWords() {
        XCTAssertEqual(PoolLoadNotice.first, "Lese den Pool … Das dauert, wenn der Sync-Ordner langsam antwortet oder Dateien erst herunterlädt.")
    }

    func testFoldersThatLieOnlyOnlineAreCalledFolders() {
        var a = TaskPool.PoolAvailability()
        a.notLocalCount = 1
        a.notLocalFolders = ["projects/demo/tasks"]
        a.service = .oneDrive
        XCTAssertEqual(PoolPresenceNotice.availabilityWords(a, system: .macOS), "1 Ordner nur online (OneDrive)")
        XCTAssertEqual(PoolPresenceNotice.short(availability: a, system: .macOS), "1 Ordner im Pool nur online (OneDrive)")
        a.notLocalCount = 4
        XCTAssertEqual(PoolPresenceNotice.availabilityWords(a, system: .macOS), "3 Dateien und 1 Ordner nur online (OneDrive)")
    }
}
