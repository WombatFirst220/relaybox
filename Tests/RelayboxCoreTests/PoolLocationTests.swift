import Foundation
import XCTest
@testable import RelayboxCore

/// Where the pool lies: service and kind of drive from what can be observed (`PoolFile.location`), the words for it
/// (`PoolPresenceNotice.locationLine`, `mountLabel`) and the suggestions for a pool folder (`detectSyncFolders`).
final class PoolLocationTests: XCTestCase {
    override func tearDown() {
        PoolMigration.beforeDetectHook = nil
        super.tearDown()
    }

    /// Queries that know nothing – each test sets what it needs.
    private func queries(resolve: @escaping @Sendable (URL) -> URL = { $0 },
                         attribute: @escaping @Sendable (String, String) -> String? = { _, _ in nil },
                         fileSystemType: @escaping @Sendable (String) -> String? = { _ in nil },
                         mountInfo: @escaping @Sendable () -> String? = { nil },
                         syncProviderName: @escaping @Sendable (String) -> String? = { _ in nil },
                         windowsDrive: @escaping @Sendable (String) -> (remote: Bool, fileSystem: String?)? = { _ in nil })
        -> PoolFile.LocationQueries {
        PoolFile.LocationQueries(resolve: resolve, attribute: attribute, fileSystemType: fileSystemType,
                                 mountInfo: mountInfo, syncProviderName: syncProviderName, windowsDrive: windowsDrive)
    }

    private let mountInfo = """
        22 1 8:1 / / rw,relatime shared:1 - ext4 /dev/sda1 rw
        30 22 8:2 / /home rw,relatime shared:2 - ext4 /dev/sda2 rw
        40 22 0:50 / /mnt/wolke rw,nosuid,nodev,relatime shared:3 - fuse.rclone wolke: rw,user_id=1000
        41 40 0:51 / /mnt/wolke/innen rw,relatime shared:4 - nfs4 bauserver:/pool rw
        42 22 0:52 / /mnt/mit\\040leer rw,relatime - cifs //bauserver/pool rw
        43 22 8:17 / /mnt/wolke2 rw,relatime - ext4 /dev/sdb1 rw
        44 22 0:60 / /run/tmp rw - tmpfs tmpfs rw
        """

    // MARK: kind of drive

    func testMountKindFromMountInfo() {
        XCTAssertEqual(PoolFile.mountKind(mountInfo: mountInfo, path: "/mnt/wolke/Relaybox-Pool"), "fuse.rclone")
        XCTAssertNil(PoolFile.mountKind(mountInfo: mountInfo, path: "/home/anna/Relaybox-Pool"))
        XCTAssertEqual(PoolFile.mountKind(mountInfo: mountInfo, path: "/mnt/wolke/innen/Pool"), "nfs4", "the longest wins")
        XCTAssertEqual(PoolFile.mountKind(mountInfo: mountInfo, path: "/mnt/mit leer/Pool"), "cifs", "\\040 is a space")
        XCTAssertNil(PoolFile.mountKind(mountInfo: mountInfo, path: "/mnt/wolke2/Pool"), "whole path parts only")
        XCTAssertNil(PoolFile.mountKind(mountInfo: mountInfo, path: "/run/tmp/Pool"))
        XCTAssertNil(PoolFile.mountKind(mountInfo: "", path: "/mnt/wolke"))
    }

    func testMountKindsOnMacOSAndWindows() {
        XCTAssertNil(PoolFile.macOSMountKind("apfs"))
        XCTAssertNil(PoolFile.macOSMountKind("hfs"))
        XCTAssertNil(PoolFile.macOSMountKind("exfat"))
        XCTAssertEqual(PoolFile.macOSMountKind("smbfs"), "smbfs")
        XCTAssertEqual(PoolFile.macOSMountKind("macfuse"), "macfuse")
        XCTAssertEqual(PoolFile.windowsMountKind(remote: true, fileSystem: "NTFS"), "DRIVE_REMOTE")
        XCTAssertNil(PoolFile.windowsMountKind(remote: false, fileSystem: "NTFS"))
        XCTAssertNil(PoolFile.windowsMountKind(remote: false, fileSystem: "FAT32"))
        XCTAssertEqual(PoolFile.windowsMountKind(remote: false, fileSystem: "FAT32X"), "FAT32X")
    }

    func testMountLabelSaysTheKindInWords() {
        let cases: [(String, String)] = [
            ("smbfs", "Netzlaufwerk (SMB)"), ("cifs", "Netzlaufwerk (SMB)"),
            ("nfs", "Netzlaufwerk (NFS)"), ("nfs4", "Netzlaufwerk (NFS)"),
            ("webdav", "Netzlaufwerk (WebDAV)"), ("davfs", "Netzlaufwerk (WebDAV)"),
            ("afpfs", "Netzlaufwerk (AFP)"), ("DRIVE_REMOTE", "Netzlaufwerk"),
            ("fuse.rclone", "verbundener Cloud-Speicher (rclone)"), ("fuse.sshfs", "verbundener Cloud-Speicher (sshfs)"),
            ("macfuse", "verbundenes Laufwerk"), ("osxfuse", "verbundenes Laufwerk"), ("fuse", "verbundenes Laufwerk"),
            ("9p", "verbundenes Laufwerk"),
        ]
        for (raw, words) in cases {
            for system in [HostSystem.macOS, .linux, .windows] {
                let label = PoolPresenceNotice.mountLabel(raw, system: system)
                XCTAssertEqual(label, words, raw)
                XCTAssertFalse(label.contains("eingehängt"))
                if !raw.hasPrefix("fuse.") { XCTAssertFalse(label.contains(raw), "never the raw name: \(raw)") }
            }
        }
    }

    // MARK: service

    func testServiceFromProviderName() {
        XCTAssertEqual(PoolFile.service(fromProviderName: "OneDrive - Persönlich"), .oneDrive)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Dropbox"), .dropbox)
        XCTAssertEqual(PoolFile.service(fromProviderName: "iCloudDrive"), .iCloud)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Google Drive"), .googleDrive)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Box"), .box)
        XCTAssertEqual(PoolFile.service(fromProviderName: "Nextcloud"), .nextcloud)
        XCTAssertEqual(PoolFile.service(fromProviderName: "ownCloud"), .ownCloud)
        XCTAssertEqual(PoolFile.service(fromProviderName: "kDrive"), .kDrive)
        XCTAssertEqual(PoolFile.service(fromProviderName: "ProtonDrive"), .other(name: "ProtonDrive"))
    }

    func testLocationFromAFileProviderPathAfterResolvingLinks() {
        let link = URL(fileURLWithPath: "/Users/anna/OneDrive/Relaybox-Pool")
        let location = PoolFile.location(of: link, system: .macOS, queries: queries(resolve: { _ in
            URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/OneDrive-Privat/Relaybox-Pool")
        }))
        XCTAssertEqual(location, PoolLocation(service: .oneDrive))
        XCTAssertEqual(PoolPresenceNotice.locationLine(location, system: .macOS),
                       "Sync-Dienst: OneDrive – kann Dateien bei Bedarf laden. "
                       + "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.")
    }

    func testLocationFromTheKDriveAttributeOfThePoolFolder() {
        let root = URL(fileURLWithPath: "/Users/anna/kDrive/Relaybox-Pool")
        let kept = PoolFile.location(of: root, system: .macOS, queries: queries(attribute: { name, _ in
            name == PoolFile.kDrivePinAttribute ? "P" : nil
        }))
        XCTAssertEqual(kept, PoolLocation(service: .kDrive, onDemand: false))
        XCTAssertEqual(PoolPresenceNotice.locationLine(kept, system: .macOS),
                       "Sync-Dienst: kDrive Lite Sync – der Pool-Ordner bleibt auf diesem Rechner.")
        let status = PoolFile.location(of: root, system: .macOS, queries: queries(attribute: { name, _ in
            name == PoolFile.kDriveStatusAttribute ? "F" : nil
        }))
        XCTAssertEqual(status.service, .kDrive)
        XCTAssertNil(status.onDemand)
    }

    func testLocationOnANetworkDriveAndOnALocalOne() {
        let root = URL(fileURLWithPath: "/Volumes/pool/Relaybox-Pool")
        let smb = PoolFile.location(of: root, system: .macOS, queries: queries(fileSystemType: { _ in "smbfs" }))
        XCTAssertEqual(smb, PoolLocation(mount: "smbfs"))
        XCTAssertEqual(PoolPresenceNotice.locationLine(smb, system: .macOS),
                       "Laufwerk: Netzlaufwerk (SMB) – antwortet es nicht, meldet rb das nach 5 Sekunden.")
        XCTAssertEqual(PoolPresenceNotice.mountDetailLine(smb), "Laufwerk: Netzlaufwerk (SMB) · Dateisystem smbfs")
        let local = PoolFile.location(of: root, system: .macOS, queries: queries(fileSystemType: { _ in "apfs" }))
        XCTAssertEqual(local, PoolLocation())
        XCTAssertNil(PoolPresenceNotice.locationLine(local, system: .macOS))
        XCTAssertNil(PoolPresenceNotice.mountDetailLine(local))
        XCTAssertNil(PoolPresenceNotice.settingsLine(local, system: .macOS))
        // Linux: rclone
        let rclone = PoolFile.location(of: URL(fileURLWithPath: "/mnt/wolke/Pool"), system: .linux,
                                       queries: queries(mountInfo: { [mountInfo] in mountInfo }))
        XCTAssertEqual(PoolPresenceNotice.locationLine(rclone, system: .linux),
                       "Laufwerk: verbundener Cloud-Speicher (rclone) – antwortet es nicht, meldet rb das nach 5 Sekunden.")
        XCTAssertEqual(PoolPresenceNotice.mountDetailLine(rclone),
                       "Laufwerk: verbundener Cloud-Speicher (rclone) · Dateisystem fuse.rclone")
        // Windows: network drive and sync provider
        let windows = PoolFile.location(of: URL(fileURLWithPath: "/X/Pool"), system: .windows, queries: queries(
            syncProviderName: { _ in "OneDrive - Persönlich" }, windowsDrive: { _ in (true, "NTFS") }))
        XCTAssertEqual(windows, PoolLocation(service: .oneDrive, mount: "DRIVE_REMOTE"))
    }

    func testAFolderNamedLikeAServiceSaysNothing() {
        let location = PoolFile.location(of: URL(fileURLWithPath: "/home/anna/Dropbox/Relaybox-Pool"), system: .linux,
                                         queries: queries(mountInfo: { [mountInfo] in mountInfo }))
        XCTAssertNil(location.service)
        XCTAssertNil(PoolPresenceNotice.locationLine(location, system: .linux))
        let mac = PoolFile.location(of: URL(fileURLWithPath: "/Users/anna/Dropbox/Relaybox-Pool"), system: .macOS,
                                    queries: queries(fileSystemType: { _ in "apfs" }))
        XCTAssertNil(mac.service)
    }

    func testAPlaceholderSeenInThePoolNamesTheServiceAndMeansOnDemand() {
        var availability = TaskPool.PoolAvailability()
        availability.notLocalCount = 3
        availability.service = .oneDrive
        let location = PoolFile.location(of: URL(fileURLWithPath: "/tmp/pool"), availability: availability, system: .linux,
                                         queries: queries())
        XCTAssertEqual(location, PoolLocation(service: .oneDrive, onDemand: true))
        XCTAssertEqual(PoolPresenceNotice.locationLine(location, system: .linux),
                       "Sync-Dienst: OneDrive – lädt Dateien bei Bedarf. " + PoolPresenceNotice.generalHowTo)
        XCTAssertEqual(PoolPresenceNotice.settingsLine(location, system: .macOS),
                       "Dieser Ordner gehört zu OneDrive. Damit Relaybox alle Vorhaben sieht: "
                       + "Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.")
    }

    func testLocationThatHangsGivesNothingInTime() {
        let start = Date()
        let location = PoolFile.location(of: URL(fileURLWithPath: "/mnt/tot/Pool"), limit: 0.3, system: .macOS,
                                         queries: queries(resolve: { url in
                                             Thread.sleep(forTimeInterval: 5)
                                             return url
                                         }))
        XCTAssertEqual(location, PoolLocation())
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testLocationAnswersAlsoWhenTheRunIsStalled() throws {
        PoolFile.resetReaderForTests()
        defer {
            PoolFile.presenceOverride = nil
            PoolFile.resetReaderForTests()
        }
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "haengt" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        XCTAssertThrowsError(try PoolFile.presence(of: URL(fileURLWithPath: "/tmp/haengt"), limit: 0.2))
        XCTAssertTrue(PoolFile.stalled)
        let location = PoolFile.location(of: URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/Dropbox/Pool"),
                                         system: .macOS, queries: queries())
        XCTAssertEqual(location.service, .dropbox)
        XCTAssertEqual(PoolPresenceNotice.stalled(file: "projects.conf", location: location, system: .macOS)[1],
                       "Der Pool liegt in Dropbox. Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“.")
    }

    func testRealLocationOfATempFolderNamesNoService() {
        let location = PoolFile.location(of: URL(fileURLWithPath: NSTemporaryDirectory()))
        XCTAssertNil(location.service)
    }

    // MARK: suggestions for a pool folder

    func testSuggestionsKnowBoxAndGiveUpWhenTheyHang() throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library/CloudStorage/Box-Box"),
                                                withIntermediateDirectories: true)
        let found = PoolMigration.detectSyncFolders(home: home.path, environment: [:])
        XCTAssertEqual(found.map(\.service), ["Box"])
        PoolMigration.beforeDetectHook = { Thread.sleep(forTimeInterval: 5) }
        let start = Date()
        XCTAssertEqual(PoolMigration.detectSyncFolders(home: home.path, environment: [:], limit: 0.3), [])
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testHangingLocationQuestionsLeaveAtMostAFewThreadsBehind() {
        let release = DispatchSemaphore(value: 0)
        let before = PoolFile.withinLimitThreads
        let start = Date()
        for _ in 0..<12 {
            let location = PoolFile.location(of: URL(fileURLWithPath: "/mnt/tot/Pool"), limit: 0.05, system: .macOS,
                                             queries: queries(resolve: { url in
                                                 release.wait()
                                                 return url
                                             }))
            XCTAssertEqual(location, PoolLocation())
            XCTAssertLessThanOrEqual(PoolFile.withinLimitThreads, PoolFile.withinLimitThreadCap)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "once the cap is reached, the answer is nil at once")
        let mine = max(0, PoolFile.withinLimitThreads - before)
        XCTAssertGreaterThan(mine, 0)
        for _ in 0..<12 { release.signal() }
        let deadline = Date().addingTimeInterval(3)
        while PoolFile.withinLimitThreads > before, Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertLessThanOrEqual(PoolFile.withinLimitThreads, before, "the threads end once the question is answered")
    }
}
