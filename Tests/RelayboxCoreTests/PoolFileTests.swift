import Foundation
import XCTest
@testable import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
#endif

/// Paths a test looked at – shared with `@Sendable` overrides.
final class PathLog: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [String] = []

    func add(_ path: String) {
        lock.lock()
        seen.append(path)
        lock.unlock()
    }

    func count(_ path: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return seen.filter { $0 == path }.count
    }
}

final class PoolFileTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-poolfile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetReaderForTests()
    }

    override func tearDownWithError() throws {
        PoolFile.presenceOverride = nil
        PoolFile.lstatOverride = nil
        PoolFile.ubiquitousOverride = nil
        PoolFile.beforeOpenHook = nil
        PoolFile.descriptorPresenceOverride = nil
        PoolFile.openErrorOverride = nil
        PoolFile.limitOverride = nil
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func write(_ name: String, _ text: String = "x") throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    // MARK: pure rules

    func testKDriveStatusValues() {
        XCTAssertEqual(PoolFile.kDrivePresence(status: "O"), .onlineOnly(.kDrive))
        XCTAssertEqual(PoolFile.kDrivePresence(status: "H30"), .loading(.kDrive))
        XCTAssertEqual(PoolFile.kDrivePresence(status: "H"), .loading(.kDrive))
        XCTAssertNil(PoolFile.kDrivePresence(status: "F"))
        XCTAssertNil(PoolFile.kDrivePresence(status: ""))
        XCTAssertNil(PoolFile.kDrivePresence(status: nil))
    }

    func testSuffixService() {
        XCTAssertEqual(PoolFile.suffixService(fileName: "V-1.json.nextcloud"), .nextcloud)
        XCTAssertEqual(PoolFile.suffixService(fileName: "projects.conf.owncloud"), .ownCloud)
        XCTAssertNil(PoolFile.suffixService(fileName: "V-1.json"))
        XCTAssertNil(PoolFile.suffixService(fileName: ".nextcloud"), "only the ending alone is no placeholder of a file")
    }

    func testFileProviderServiceFromSystemFoldersAnywhereInThePath() {
        let cases: [(String, OnDemandService?)] = [
            ("/Users/anna/Library/CloudStorage/OneDrive-Privat/Pool", .oneDrive),
            ("/Users/anna/Library/CloudStorage/Dropbox/Pool", .dropbox),
            ("/Users/anna/Library/CloudStorage/GoogleDrive-anna@example.org/Meine Ablage/Pool", .googleDrive),
            ("/Users/anna/Library/CloudStorage/Box-Box/Pool", .box),
            ("/Users/anna/Library/CloudStorage/Nextcloud-anna@cloud.example/Pool", .nextcloud),
            ("/Users/anna/Library/CloudStorage/ownCloud-anna/Pool", .ownCloud),
            ("/Users/anna/Library/CloudStorage/kDrive-anna/Pool", .kDrive),
            ("/Users/anna/Library/CloudStorage/ProtonDrive-anna/Pool", .other(name: "ProtonDrive")),
            ("/Volumes/Daten/Library/CloudStorage/OneDrive-Firma/Pool", .oneDrive),
            ("/Users/anna/Library/Mobile Documents/com~apple~CloudDocs/Pool", .iCloud),
            ("/Users/anna/OneDrive/Pool", nil),
            ("/Users/anna/Dropbox/Pool", nil),
            ("/home/ben/Nextcloud/Pool", nil),
        ]
        for (path, expected) in cases {
            XCTAssertEqual(PoolFile.fileProviderService(path: path), expected, path)
        }
    }

    func testDebugVariableWithAndWithoutService() {
        let env1 = [PoolFile.debugOnlineOnlyVariable: "abc:onedrive"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "xabcx.json", environment: env1), .oneDrive)
        XCTAssertNil(PoolFile.debugOnlineOnly(name: "other.json", environment: env1))
        let env2 = [PoolFile.debugOnlineOnlyVariable: "abc"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "abc.json", environment: env2), .kDrive, "kDrive is the default")
        let env3 = [PoolFile.debugOnlineOnlyVariable: "abc:unbekannt"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "abc.json", environment: env3), .other(name: nil))
        let env4 = [PoolFile.debugOnlineOnlyVariable: "a:b"]
        XCTAssertEqual(PoolFile.debugOnlineOnly(name: "xa:by", environment: env4), .kDrive, "an unknown word after the colon is part of the name")
        XCTAssertNil(PoolFile.debugOnlineOnly(name: "abc.json", environment: [:]))
    }

    func testDebugVariableActsOnPresence() throws {
        let url = try write("projects.conf")
        env.set(PoolFile.debugOnlineOnlyVariable, "projects:dropbox")
        XCTAssertEqual(try PoolFile.presence(of: url), .onlineOnly(.dropbox))
        env.set(PoolFile.debugOnlineOnlyVariable, nil)
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
    }

    func testOverrideWins() throws {
        let url = try write("a.json")
        PoolFile.presenceOverride = { $0.lastPathComponent == "a.json" ? .loading(.box) : nil }
        XCTAssertEqual(try PoolFile.presence(of: url), .loading(.box))
    }

    // MARK: files on disk

    func testLocalAndMissingFile() throws {
        let url = try write("organize.json", "{}")
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("fehlt.json")), .missing)
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("ordner/fehlt.json"), root: tmp), .missing)
    }

    func testMissingFileWithNextcloudPlaceholderNextToItIsOnlineOnly() throws {
        for name in ["UMGEZOGEN.json", "projects/demo/features/f1.json", "projects.conf"] {
            _ = try write(name + ".nextcloud", "")
            XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent(name), root: tmp), .onlineOnly(.nextcloud), name)
        }
        _ = try write("archive/x.json.owncloud", "")
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("archive/x.json"), root: tmp), .onlineOnly(.ownCloud))
        // the placeholder file itself
        XCTAssertEqual(try PoolFile.presence(of: tmp.appendingPathComponent("projects.conf.nextcloud")), .onlineOnly(.nextcloud))
    }

    func testDatalessParentFolderMakesEverythingInsideOnlineOnlyWithoutLookingAtTheFile() throws {
        let root = URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/OneDrive-Privat/Pool")
        let file = root.appendingPathComponent("projects/demo/tasks/abc.json")
        let log = PathLog()
        PoolFile.lstatOverride = { path in
            log.add(path)
            if path == root.path || path == root.appendingPathComponent("projects").path
                || path == root.appendingPathComponent("projects/demo").path {
                return .found(dataless: false, directory: true)
            }
            if path == root.appendingPathComponent("projects/demo/tasks").path { return .found(dataless: true, directory: true) }
            return .found(dataless: false, directory: false)
        }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.oneDrive))
        XCTAssertEqual(log.count(file.path), 0, "the file in a dataless folder is never looked up")

        // a memo looks at each folder once per run
        let memo = PoolFile.FolderMemo()
        _ = try PoolFile.presence(of: file, root: root, memo: memo)
        _ = try PoolFile.presence(of: root.appendingPathComponent("projects/demo/tasks/def.json"), root: root, memo: memo)
        XCTAssertEqual(log.count(root.path), 2, "once without memo, once with it")
    }

    func testDatalessFileGetsTheServiceOfItsFolderOrAsksICloud() throws {
        let root = URL(fileURLWithPath: "/Users/anna/Documents/Pool")
        let file = root.appendingPathComponent("projects.conf")
        PoolFile.lstatOverride = { path in
            path == file.path ? .found(dataless: true, directory: false) : .found(dataless: false, directory: true)
        }
        // Windows: dort nennt der Anbieter des Sync-Ordners den Dienst (`windowsSyncService`), nach iCloud wird nie
        // gefragt – ausgenommen; die Windows-Wahl prüfen die Tests mit `WindowsFileQueries`.
        #if !os(Windows)
        PoolFile.ubiquitousOverride = { _ in true }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.iCloud))
        PoolFile.ubiquitousOverride = { _ in false }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.other(name: nil)))
        #endif

        let dropbox = URL(fileURLWithPath: "/Users/anna/Library/CloudStorage/Dropbox/Pool")
        PoolFile.lstatOverride = { path in
            path.hasSuffix(".json") ? .found(dataless: true, directory: false) : .found(dataless: false, directory: true)
        }
        XCTAssertEqual(try PoolFile.presence(of: dropbox.appendingPathComponent("organize.json"), root: dropbox), .onlineOnly(.dropbox))
    }

    func testFailingLookIsNeverLocal() {
        let file = URL(fileURLWithPath: "/Users/anna/Pool/projects.conf")
        PoolFile.lstatOverride = { _ in .failed(EIO) }
        XCTAssertThrowsError(try PoolFile.presence(of: file)) { error in
            guard case TaskPool.PoolError.unreadable("projects.conf", _) = error else { return XCTFail("\(error)") }
        }
        // a folder above that can't be looked at
        PoolFile.lstatOverride = { path in path == "/Users/anna/Pool" ? .failed(EIO) : .found(dataless: false, directory: false) }
        XCTAssertThrowsError(try PoolFile.presence(of: file, root: URL(fileURLWithPath: "/Users/anna/Pool")))
    }

    #if canImport(Darwin)
    private func setAttribute(_ name: String, _ value: String, at url: URL) {
        let bytes = Array(value.utf8)
        XCTAssertEqual(setxattr(url.path, name, bytes, bytes.count, 0, 0), 0)
    }

    func testKDriveAttributeOnARealFile() throws {
        let url = try write("V-1.json")
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .onlineOnly(.kDrive))
        setAttribute(PoolFile.kDriveStatusAttribute, "H12", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .loading(.kDrive))
        setAttribute(PoolFile.kDriveStatusAttribute, "F", at: url)
        XCTAssertEqual(try PoolFile.presence(of: url), .local)
    }

    /// kDrive „nur online“ on a folder (probe RF-74): the folder and every file in it get status `O`, but the folder
    /// lists at once – only opening a file would stop the process. So the folder is looked into and each file counts
    /// (`rb pool laden` then loads the files, not „1 Ordner“ that never changes).
    func testKDriveFolderOnlineOnlyIsLookedIntoFileByFile() throws {
        let root = tmp.appendingPathComponent("Pool")
        let pool = TaskPool(poolPath: root.path, machineName: "m")
        try pool.saveProjects([ProjectEntry(name: "demo")])
        let first = try pool.createItem(project: "demo", title: "Eins")
        _ = try pool.createItem(project: "demo", title: "Zwei")
        let tasks = root.appendingPathComponent("projects/demo/tasks")
        let files = try FileManager.default.contentsOfDirectory(atPath: tasks.path).filter { $0.hasSuffix(".json") }.sorted()
        XCTAssertEqual(files.count, 2)
        // the whole pool set to „nur online“: every folder and every file `O` – one task file loaded again (`F`)
        for folder in [root, root.appendingPathComponent("projects"), root.appendingPathComponent("projects/demo"), tasks] {
            setAttribute(PoolFile.kDriveStatusAttribute, "O", at: folder)
        }
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: root.appendingPathComponent("projects.conf"))
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: tasks.appendingPathComponent("\(first.id).json"))
        let loaded = files.first { $0 != "\(first.id).json" }!
        setAttribute(PoolFile.kDriveStatusAttribute, "F", at: tasks.appendingPathComponent(loaded))

        XCTAssertEqual(try PoolFile.presence(of: root), .local, "a kDrive folder is never „only online“ itself")
        XCTAssertEqual(try PoolFile.presence(of: tasks, root: root), .local)
        XCTAssertEqual(try PoolFile.list(tasks, root: root).map(\.lastPathComponent).sorted(), files)
        XCTAssertEqual(try PoolFile.presence(of: tasks.appendingPathComponent("\(first.id).json"), root: root), .onlineOnly(.kDrive))
        XCTAssertEqual(try PoolFile.presence(of: tasks.appendingPathComponent(loaded), root: root), .local)

        let scan = pool.notLocalEntries()
        XCTAssertFalse(scan.availability.poolNotLocal)
        XCTAssertEqual(scan.availability.notLocalCount, 2, "projects.conf and one task file")
        XCTAssertEqual(scan.availability.notLocalFolders, [])
        XCTAssertEqual(scan.availability.service, .kDrive)
        XCTAssertEqual(scan.entries.map(\.label), ["projects.conf", "projects/demo/tasks/\(first.id).json"])
        XCTAssertTrue(scan.entries.allSatisfy { !$0.isFolder })
        // the same through a link to the pool folder (the app and rb may name the pool by different paths)
        let link = tmp.appendingPathComponent("Pool-Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        let viaLink = TaskPool(poolPath: link.path, machineName: "m").notLocalEntries()
        XCTAssertEqual(viaLink.availability, scan.availability)
        XCTAssertEqual(viaLink.entries.map(\.label), scan.entries.map(\.label))
        // the loaded item is read, the other one isn't opened
        let items = pool.scanItems(project: "demo")
        XCTAssertEqual(items.items.map(\.title), ["Zwei"])
        XCTAssertEqual(items.notLocal, ["\(first.id).json"])
    }

    func testKeptLocalFromKDrivePinState() throws {
        let folder = tmp.appendingPathComponent("Pool")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(PoolFile.keptLocal(folder: folder))
        setAttribute(PoolFile.kDrivePinAttribute, "P", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), true)
        setAttribute(PoolFile.kDrivePinAttribute, "U", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), false)
        setAttribute(PoolFile.kDrivePinAttribute, "E", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), false)
        // RF-74 (kDrive, real run): switched to „nur online“, the folder keeps `P` but its own state is `O`
        setAttribute(PoolFile.kDrivePinAttribute, "P", at: folder)
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), false, "a P left over is no „set to stay, still loading“")
        setAttribute(PoolFile.kDriveStatusAttribute, "H40", at: folder)
        XCTAssertEqual(PoolFile.keptLocal(folder: folder), true, "pinned and loading")
    }
    #endif

    // MARK: reading and listing (RF-2)

    /// Windows (RF-36a): what a failed open means – „not there“ only for the two clear answers, never for a lock.
    func testWindowsOpenFailures() {
        XCTAssertNil(PoolFile.windowsOpenFailure(2, isFolder: false))
        XCTAssertNil(PoolFile.windowsOpenFailure(3, isFolder: false))
        XCTAssertEqual(PoolFile.windowsOpenFailure(5, isFolder: false), "keine Leserechte")
        XCTAssertEqual(PoolFile.windowsOpenFailure(5, isFolder: true), "keine gewöhnliche Datei")
        XCTAssertEqual(PoolFile.windowsOpenFailure(32, isFolder: false),
                       "ein anderes Programm hält die Datei gerade gesperrt, etwa ein Sync-Programm oder Virenscanner")
        XCTAssertEqual(PoolFile.windowsOpenFailure(33, isFolder: false), PoolFile.windowsOpenFailure(32, isFolder: false))
        XCTAssertEqual(PoolFile.windowsOpenFailure(87, isFolder: false), "Windows meldet Fehler 87")
    }

    func testReadLocalMissingAndZeroBytes() throws {
        let url = try write("organize.json", "{\"a\":1}")
        XCTAssertEqual(try PoolFile.read(url), Data("{\"a\":1}".utf8))
        XCTAssertNil(try PoolFile.readIfPresent(tmp.appendingPathComponent("fehlt.json")))
        XCTAssertThrowsError(try PoolFile.read(tmp.appendingPathComponent("fehlt.json"))) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileReadNoSuchFile)
        }
        XCTAssertEqual(try PoolFile.read(try write("leer.json", "")), Data(), "empty is the parser's business")
        let zeros = tmp.appendingPathComponent("nullen.json")
        try Data(repeating: 0, count: 64).write(to: zeros)
        XCTAssertThrowsError(try PoolFile.read(zeros)) { error in
            guard case TaskPool.PoolError.unreadable("nullen.json", PoolFile.notFullyLoadedReason) = error else { return XCTFail("\(error)") }
        }
    }

    func testOnlineOnlyFileIsNeverOpened() throws {
        let url = try write("V-1.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        PoolFile.presenceOverride = { $0.lastPathComponent == "V-1.json" ? .onlineOnly(.dropbox) : nil }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("V-1.json", .dropbox) = error else { return XCTFail("\(error)") }
        }
        PoolFile.presenceOverride = nil
        guard TestEnvironment.rightsWork else { return }  // root reads files without rights; Windows has no such rights
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.unreadable("V-1.json", "keine Leserechte") = error else { return XCTFail("\(error)") }
        }
    }

    func testStateThatChangesBetweenLookAndOpenIsCaughtAtTheOpenFile() throws {
        let url = try write("projects.conf", "")
        PoolFile.descriptorPresenceOverride = { _ in .onlineOnly(.oneDrive) }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .oneDrive) = error else { return XCTFail("\(error)") }
        }
    }

    #if canImport(Darwin)
    func testKDriveAttributeSetAfterTheFirstLookIsCaughtAtTheOpenFile() throws {
        let url = try write("projects.conf", "Demo\t-\n")
        PoolFile.beforeOpenHook = { opened in
            let bytes = Array("O".utf8)
            _ = setxattr(opened.path, PoolFile.kDriveStatusAttribute, bytes, bytes.count, 0, 0)
        }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("projects.conf", .kDrive) = error else { return XCTFail("\(error)") }
        }
    }

    func testKDriveOnlineOnlyFileIsNotOpened() throws {
        // (macOS needs read rights for the attribute itself, so „mode 000“ is shown with the override above; here the
        // hook before opening proves it)
        let url = try write("V-2.json")
        setAttribute(PoolFile.kDriveStatusAttribute, "O", at: url)
        let log = PathLog()
        PoolFile.beforeOpenHook = { log.add($0.path) }
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.notLocal("V-2.json", .kDrive) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(log.count(url.path), 0, "never got as far as opening")
        setAttribute(PoolFile.kDriveStatusAttribute, "F", at: url)
        XCTAssertEqual(try PoolFile.read(url), Data("x".utf8))
        XCTAssertEqual(log.count(url.path), 1)
    }
    #endif

    // Windows: es gibt dort kein mkfifo (keine benannten Pipes im Dateisystem) – ausgenommen.
    #if !os(Windows)
    func testFIFOReturnsInsteadOfHanging() throws {
        let url = tmp.appendingPathComponent("rohr.json")
        XCTAssertEqual(mkfifo(url.path, 0o644), 0)
        let start = Date()
        XCTAssertThrowsError(try PoolFile.read(url)) { error in
            guard case TaskPool.PoolError.unreadable("rohr.json", _) = error else { return XCTFail("\(error)") }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }
    #endif

    func testOnlineOnlyFolderIsNotListed() throws {
        let dir = tmp.appendingPathComponent("tasks")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        PoolFile.presenceOverride = { $0.lastPathComponent == "tasks" ? .onlineOnly(.googleDrive) : nil }
        XCTAssertThrowsError(try PoolFile.list(dir, root: tmp)) { error in
            guard case TaskPool.PoolError.notLocal("tasks", .googleDrive) = error else { return XCTFail("\(error)") }
        }
        PoolFile.presenceOverride = nil
        XCTAssertEqual(try PoolFile.list(tmp.appendingPathComponent("fehlt"), root: tmp), [])
        guard TestEnvironment.rightsWork else { return }  // root lists folders without rights; Windows has no such rights
        XCTAssertThrowsError(try PoolFile.list(dir, root: tmp), "listed: no rights") { error in
            guard case TaskPool.PoolError.unreadable("tasks", _) = error else { return XCTFail("\(error)") }
        }
    }

    func testFirstNotLocalBelowAFolder() throws {
        _ = try write("a/b/c.json")
        _ = try write("a/d.json")
        XCTAssertNil(try PoolFile.firstNotLocal(below: tmp))
        PoolFile.presenceOverride = { $0.lastPathComponent == "c.json" ? .loading(.box) : nil }
        let hit = try XCTUnwrap(try PoolFile.firstNotLocal(below: tmp))
        XCTAssertEqual(hit.path, "a/b/c.json")
        XCTAssertEqual(hit.service, .box)
        PoolFile.presenceOverride = { $0.lastPathComponent == "b" ? .onlineOnly(.iCloud) : nil }
        XCTAssertEqual(try PoolFile.firstNotLocal(below: tmp)?.path, "a/b")
    }

    func testNotLocalSummaryCountsEverythingAndNamesTheMostFrequentService() throws {
        _ = try write("a/b/c.json")
        _ = try write("a/d.json")
        _ = try write("a/e.json")
        _ = try write("f/g.json")
        XCTAssertNil(try PoolFile.notLocalSummary(below: tmp))
        PoolFile.presenceOverride = { url in
            switch url.lastPathComponent {
            case "c.json": .onlineOnly(.box)
            case "d.json", "e.json": .onlineOnly(.iCloud)
            case "f": .onlineOnly(.iCloud)
            default: nil
            }
        }
        let summary = try XCTUnwrap(try PoolFile.notLocalSummary(below: tmp))
        XCTAssertEqual(summary.count, 4, "three files and one folder")
        XCTAssertEqual(summary.service, .iCloud)
        XCTAssertEqual(summary.first, "a/b/c.json")
    }

    // MARK: time limit (one reader thread)

    private func assertTimedOut(_ name: String, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard case TaskPool.PoolError.timedOut(name) = error else { return XCTFail("\(error)", file: file, line: line) }
        }
    }

    private func seconds(_ body: () -> Void) -> TimeInterval {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }

    func testReadRunsIntoTheLimitAndTheRestOfTheRunGivesUpAtOnce() throws {
        let first = try write("eins.json", "1")
        let second = try write("zwei.json", "2")
        env.set(PoolFile.readPauseVariable, "2")
        PoolFile.resetReaderForTests()  // a new reader reads the pause
        XCTAssertLessThan(seconds { assertTimedOut("eins.json") { _ = try PoolFile.read(first, limit: 0.2) } }, 1)
        XCTAssertTrue(PoolFile.stalled)
        XCTAssertLessThan(seconds { assertTimedOut("zwei.json") { _ = try PoolFile.read(second) } }, 0.1, "not even opened")
        assertTimedOut("tmp") { _ = try PoolFile.list(tmp.deletingLastPathComponent().appendingPathComponent("tmp")) }
        env.set(PoolFile.readPauseVariable, nil)
        PoolFile.resetStall()
        XCTAssertFalse(PoolFile.stalled)
        XCTAssertEqual(try PoolFile.read(second), Data("2".utf8), "read again after resetStall")
    }

    func testAttachmentMayTakeLongerAndNeverStallsTheRun() throws {
        let picture = try write("bild.png", "png")
        env.set(PoolFile.readPauseVariable, "2")
        PoolFile.resetReaderForTests()
        XCTAssertEqual(try PoolFile.read(picture, root: nil, limit: PoolFile.attachmentLimit, stalls: false), Data("png".utf8))
        XCTAssertFalse(PoolFile.stalled)
        // an attachment limit that runs out: timed out, but the run goes on with a new reader
        PoolFile.resetReaderForTests()
        assertTimedOut("bild.png") { _ = try PoolFile.read(picture, root: nil, limit: 0.2, stalls: false) }
        XCTAssertFalse(PoolFile.stalled)
        env.set(PoolFile.readPauseVariable, nil)
        XCTAssertEqual(try PoolFile.read(try write("notiz.json", "n")), Data("n".utf8))
    }

    func testAttachmentThroughThePoolUsesTheLongLimit() throws {
        let pool = TaskPool(poolPath: tmp.path, machineName: "m")
        var item = try pool.createItem(project: "demo", title: "Mit Bild")
        let picture = tmp.appendingPathComponent("projects/demo/attachments/\(item.id)/bild.png")
        try FileManager.default.createDirectory(at: picture.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("png".utf8).write(to: picture)
        item.attachments = ["bild.png"]
        PoolFile.limitOverride = 0.2
        env.set(PoolFile.readPauseVariable, "1")
        PoolFile.resetReaderForTests()
        XCTAssertEqual(try pool.readAttachment(filename: "bild.png", of: item), Data("png".utf8))
        XCTAssertFalse(PoolFile.stalled)
    }

    func testBlockingLookRunsIntoTheLimitToo() throws {
        let url = try write("haengt.json")
        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "haengt.json" { Thread.sleep(forTimeInterval: 2) }
            return nil
        }
        XCTAssertLessThan(seconds { assertTimedOut("haengt.json") { _ = try PoolFile.read(url, limit: 0.2) } }, 1)
        XCTAssertTrue(PoolFile.stalled)
        XCTAssertLessThan(seconds { assertTimedOut("haengt.json") { _ = try PoolFile.presence(of: url) } }, 0.1)
    }

    func testJobWaitingBehindASlowOneIsTakenOutAndNeverRuns() throws {
        let slow = try write("langsam.json", "l")
        let queued = try write("wartet.json", "w")
        let third = try write("danach.json", "d")
        let looked = PathLog()
        PoolFile.presenceOverride = { url in
            looked.add(url.lastPathComponent)
            if url.lastPathComponent == "langsam.json" { Thread.sleep(forTimeInterval: 1) }
            return nil
        }
        let slowDone = DispatchSemaphore(value: 0)
        let slowResult = ResultBox<Data>()
        Thread.detachNewThread {
            slowResult.result = Result { try PoolFile.read(slow, limit: 5) }
            slowDone.signal()
        }
        while looked.count("langsam.json") == 0 { Thread.sleep(forTimeInterval: 0.01) }  // it runs
        let waited = seconds { assertTimedOut("wartet.json") { _ = try PoolFile.read(queued, limit: 0.2) } }
        XCTAssertLessThan(waited, 0.9, "taken out after its limit in the queue, not after the slow one")
        XCTAssertFalse(PoolFile.stalled, "nothing blocked – the queue was only full")
        XCTAssertEqual(slowDone.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(try slowResult.result?.get(), Data("l".utf8))
        XCTAssertEqual(try PoolFile.read(third, limit: 0.5), Data("d".utf8))
        XCTAssertEqual(looked.count("wartet.json"), 0, "the job that was taken out never ran")
    }

    func testBundledLooksGiveTheSameAnswersAndStopAtAHangingOne() throws {
        var urls: [URL] = []
        for n in 1...40 { urls.append(try write("tasks/V-\(n).json")) }
        try Data().write(to: tmp.appendingPathComponent("tasks/V-41.json.nextcloud"))
        urls.append(tmp.appendingPathComponent("tasks/V-41.json"))  // only the placeholder is there
        urls.append(tmp.appendingPathComponent("tasks/fehlt.json"))
        let onReader = PathLog()
        let mine = Set(urls)
        PoolFile.presenceOverride = { url in
            // only this test's files: a look of an earlier test may still come in late on the reader thread
            if PoolReader.isCurrentThread, mine.contains(url) { onReader.add("reader") }
            return url.lastPathComponent == "V-7.json" ? .loading(.box) : nil
        }
        let single = try urls.map { try PoolFile.presence(of: $0, root: tmp) }
        for slice in [0, 0.2] {
            let bundled = try PoolFile.presences(of: urls, root: tmp, memo: nil, slice: slice)
            XCTAssertEqual(bundled, single.map { Optional($0) }, "slice \(slice)")
        }
        XCTAssertEqual(single[6], .loading(.box))
        XCTAssertEqual(single[40], .onlineOnly(.nextcloud))
        XCTAssertEqual(single[41], .missing)
        XCTAssertEqual(onReader.count("reader"), 3 * urls.count, "every look on the reader thread")

        PoolFile.presenceOverride = { url in
            if url.lastPathComponent == "V-20.json" { Thread.sleep(forTimeInterval: 2) }
            return nil
        }
        XCTAssertLessThan(seconds { assertTimedOut("V-1.json") { _ = try PoolFile.presences(of: urls, root: tmp, memo: nil, limit: 0.3) } }, 1.5)
        XCTAssertTrue(PoolFile.stalled)
    }

    func testAccessFromTheMainThreadIsReportedWhenSomebodyAsks() throws {
        let url = try write("V-1.json")
        let reported = PathLog()
        PoolFile.onMainThread = { reported.add($0) }
        defer { PoolFile.onMainThread = nil }
        let onMain = Thread.isMainThread
        _ = try PoolFile.presence(of: url)
        XCTAssertEqual(reported.count("V-1.json"), onMain ? 1 : 0)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            _ = try? PoolFile.read(url)
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(reported.count("V-1.json"), onMain ? 1 : 0, "off the main thread nothing is reported")
        PoolFile.onMainThread = nil
        _ = try PoolFile.presence(of: url)
        XCTAssertEqual(reported.count("V-1.json"), onMain ? 1 : 0, "nobody asks: nothing is reported")
    }

    func testListAndPresenceGoThroughTheReaderToo() throws {
        let dir = tmp.appendingPathComponent("tasks")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let onReader = PathLog()
        PoolFile.presenceOverride = { url in
            if PoolReader.isCurrentThread { onReader.add(url.lastPathComponent) }
            return nil
        }
        XCTAssertEqual(try PoolFile.list(dir, root: tmp), [])
        XCTAssertEqual(try PoolFile.presence(of: dir), .local)
        XCTAssertEqual(onReader.count("tasks"), 2)
        XCTAssertFalse(PoolReader.isCurrentThread)
    }

    #if canImport(Darwin)
    func testRefusedLoadingOfADatalessEntryMeansOnlyOnline() throws {
        let file = try write("Library/CloudStorage/OneDrive-Privat/Pool/V.json")
        let root = file.deletingLastPathComponent()
        PoolFile.ubiquitousOverride = { _ in false }
        // lstat of the file: the system refused to load a folder on the way
        PoolFile.lstatOverride = { $0 == file.path ? .failed(EDEADLK) : nil }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.oneDrive))
        XCTAssertThrowsError(try PoolFile.read(file, root: root)) { error in
            guard case TaskPool.PoolError.notLocal("V.json", .oneDrive) = error else { return XCTFail("\(error)") }
        }
        // lstat of the pool folder itself
        PoolFile.lstatOverride = { $0 == root.path ? .failed(EDEADLK) : nil }
        XCTAssertEqual(try PoolFile.presence(of: file, root: root), .onlineOnly(.oneDrive))
        // open
        PoolFile.lstatOverride = nil
        PoolFile.openErrorOverride = { $0.lastPathComponent == "V.json" ? EDEADLK : nil }
        XCTAssertThrowsError(try PoolFile.read(file, root: root)) { error in
            guard case TaskPool.PoolError.notLocal("V.json", .oneDrive) = error else { return XCTFail("\(error)") }
        }
        // outside the system's folders the service is unknown
        let plain = try write("V2.json")
        PoolFile.openErrorOverride = { $0.lastPathComponent == "V2.json" ? EDEADLK : nil }
        XCTAssertThrowsError(try PoolFile.read(plain)) { error in
            guard case TaskPool.PoolError.notLocal("V2.json", .other(name: nil)) = error else { return XCTFail("\(error)") }
        }
        // another error stays „not readable“
        PoolFile.openErrorOverride = { _ in EIO }
        XCTAssertThrowsError(try PoolFile.read(plain)) { error in
            guard case TaskPool.PoolError.unreadable("V2.json", _) = error else { return XCTFail("\(error)") }
        }
    }

    func testLoadingDatalessFilesIsOffOnlyOnTheReaderThread() throws {
        let here = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        let process = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
        let onReader = try PoolFile.onReader("x", limit: 5) {
            getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        }
        XCTAssertEqual(onReader, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        XCTAssertEqual(here, IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT)
        XCTAssertEqual(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD),
                       IOPOL_MATERIALIZE_DATALESS_FILES_DEFAULT, "the calling thread keeps its own")
        // What the whole process had before is not ours to say: the policy is inherited from the parent, and a CI
        // runner may start the tests with it already off. Guaranteed is only that the reader never changes it.
        XCTAssertEqual(getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS), process,
                       "never for the whole process")
        // a new reader (after a limit ran out) sets it again
        PoolFile.resetReaderForTests()
        XCTAssertEqual(try PoolFile.onReader("x", limit: 5) {
            getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        }, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }
    #endif
}
